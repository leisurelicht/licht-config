"""Manage Bash PreToolUse entries added by licht-config."""
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
HOME_ID = hashlib.sha256(os.fsencode(Path.home())).hexdigest()[:16]
DIPPY = {"matcher": "Bash", "hooks": [{"type": "command", "command": "dippy"}]}


def unique_object(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("duplicate JSON keys")
    return result


def parse(raw):
    data = json.loads(raw, object_pairs_hook=unique_object) if raw is not None else {}
    if not isinstance(data, dict) or not isinstance(data.get("hooks", {}), dict):
        raise ValueError("expected settings and hooks to be objects")
    groups = data.get("hooks", {}).get("PreToolUse", [])
    if not isinstance(groups, list):
        raise ValueError("expected PreToolUse to be an array")
    for group in groups:
        if not isinstance(group, dict) or not isinstance(group.get("hooks"), list):
            raise ValueError("invalid PreToolUse hook group")
    return data


def uses_tool(groups, tool):
    for group in groups:
        for hook in group["hooks"]:
            if not isinstance(hook, dict):
                raise ValueError("invalid hook")
            command = hook.get("command", "")
            if not isinstance(command, str):
                raise ValueError("invalid hook command")
            if tool not in command:
                continue
            parts = shlex.split(command)
            if any(Path(part).name in (tool, tool + "-hook") for part in parts):
                return True
    return False


def rtk_entry(agent, relative):
    # RTK also rewrites instruction files. Stage its output away from the
    # user's files and the repository-backed AGENTS.md and RTK.md symlinks.
    option = "--codex" if agent == "codex" else "--auto-patch"
    with tempfile.TemporaryDirectory() as home:
        env = dict(os.environ, HOME=home, CODEX_HOME=home + "/.codex",
                   CLAUDE_CONFIG_DIR=home + "/.claude", XDG_CONFIG_HOME=home + "/.config")
        result = subprocess.run(["rtk", "init", "-g", option], cwd=home, env=env,
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True)
        if result.returncode:
            raise ValueError(result.stdout.strip() or f"rtk init failed ({result.returncode})")
        generated = Path(home) / relative
        if generated.is_file():
            groups = parse(generated.read_bytes()).get("hooks", {}).get("PreToolUse", [])
            for group in groups:
                if (group.get("matcher") == "Bash" and uses_tool([group], "rtk")
                        and home not in json.dumps(group)):
                    return group
        raise ValueError(f"rtk init did not generate a portable Bash hook for {agent}")


def write(path, raw):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
        try:
            tmp.write(raw)
            tmp.close()
            os.replace(tmp.name, path)
        finally:
            Path(tmp.name).unlink(missing_ok=True)


def encode(data):
    return (json.dumps(data, ensure_ascii=False, indent=2, allow_nan=False) + "\n").encode()


def preserve_claude_baseline(name, original, entry):
    # When the first hook is removed first, the second hook's snapshot still
    # contains it. Carry forward the original bytes only for an exact match.
    other = "rtk-claude" if name == "dippy" else "dippy"
    snapshot = ROOT / "backups" / other / HOME_ID / "settings.json.before"
    if snapshot.is_symlink():
        raise ValueError("refusing to replace a symlink")
    if not snapshot.exists():
        return
    expected = parse(original)
    groups = expected.setdefault("hooks", {}).setdefault("PreToolUse", [])
    index = next((i for i, group in enumerate(groups) if group == DIPPY), len(groups))
    groups.insert(index, entry)
    if snapshot.read_bytes() == encode(expected):
        write(snapshot, original or b"")


def main(action, module):
    if module not in ("claude", "chatgpt", "dippy") or action not in ("install", "uninstall"):
        raise ValueError("expected install|uninstall and claude|chatgpt|dippy")
    # RTK targets Codex CLI. Preserve its hook path and existing backup identity.
    name = "codex" if module == "chatgpt" else module
    tool = "dippy" if name == "dippy" else "rtk"
    label = "dippy" if name == "dippy" else f"rtk-{name}"
    relative = Path(".codex/hooks.json" if name == "codex" else ".claude/settings.json")
    settings = Path.home() / relative
    directory = ROOT / "backups" / label / HOME_ID
    backup = directory / (relative.name + ".before")
    saved_entry = directory / "entry.json"
    if action == "uninstall" and tool == "rtk" and not backup.exists():
        return
    if settings.is_symlink() or backup.is_symlink() or saved_entry.is_symlink():
        raise ValueError("refusing to replace a symlink")
    raw = settings.read_bytes() if settings.exists() else None
    data = parse(raw)
    groups = data.get("hooks", {}).get("PreToolUse", [])
    if action == "install":
        if uses_tool([g for g in groups if g.get("matcher") in ("Bash", "", "*", None)], tool):
            print(f"{label} PreToolUse hook already present")
            return
        entry = DIPPY if tool == "dippy" else rtk_entry(name, relative)
        groups = data.setdefault("hooks", {}).setdefault("PreToolUse", [])
        # Allow RTK to rewrite the command before Dippy evaluates it.
        index = next((i for i, group in enumerate(groups) if group == DIPPY), len(groups))
        groups.insert(index, entry)
        updated = encode(data)
        # Empty backup means the file was absent. Empty settings fail parsing.
        if tool == "rtk":
            write(saved_entry, encode(entry))
        write(backup, raw or b"")
        write(settings, updated)
        print(f"Added {label} Bash hook")
        return

    if backup.exists():
        original = backup.read_bytes() or None
        before = parse(original)
        entry = DIPPY if tool == "dippy" else json.loads(saved_entry.read_bytes())
        if groups.count(entry) == 1:
            if name in ("claude", "dippy"):
                preserve_claude_baseline(name, original, entry)
            groups.remove(entry)
            if not groups and "PreToolUse" not in before.get("hooks", {}):
                del data["hooks"]["PreToolUse"]
            if not data["hooks"] and "hooks" not in before:
                del data["hooks"]
            if original is None and not data:
                settings.unlink()
            else:
                write(settings, original if data == before else encode(data))
            print(f"Removed managed {label} Bash hook")
        elif uses_tool(groups, tool):
            raise ValueError(f"{label} hook changed or duplicated, review settings before uninstall")
        backup.unlink()
        if tool == "rtk":
            saved_entry.unlink()
    if tool == "dippy" and uses_tool(groups, tool):
        print("Keeping Dippy for an existing user hook")
        return 10


if __name__ == "__main__":
    try:
        sys.exit(main(*sys.argv[1:]))
    except (OSError, ValueError, TypeError) as exc:
        sys.exit(f"Hook error: {exc}")

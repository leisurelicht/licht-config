#!/bin/bash

# The outermost entry point owns the report. Each script tracks its own status.
start_report() {
	install_status=0
	if [[ -z "${LICHT_FAILURES:-}" ]]; then
		LICHT_FAILURES=$(mktemp "${TMPDIR:-/tmp}/licht-failures.XXXXXXXX") || exit 1
		export LICHT_FAILURES
		trap 'show_failures; rm -f "$LICHT_FAILURES"' EXIT
	fi
}

show_failures() {
	if [[ -s "$LICHT_FAILURES" ]]; then
		printf '\nFailed items and reasons:\n' >&2
		awk '!seen[$0]++' "$LICHT_FAILURES" >&2
	fi
}

record_failure() {
	install_status=1
	printf '  - %s: %s\n' "$1" "$2" >>"$LICHT_FAILURES"
	if [[ -t 2 ]] && declare -F log_error >/dev/null; then
		log_error "$1: $2"
	else
		printf '[ERROR] %s: %s\n' "$1" "$2" >&2
	fi
}

# Keep live output and capture the command's status, not tee's.
run_item() {
	local label=$1 output status reason
	shift
	output=$(mktemp "${TMPDIR:-/tmp}/licht-output.XXXXXXXX") || {
		record_failure "$label" "Cannot create temporary log"
		return 1
	}
	"$@" 2>&1 | tee "$output"
	status=${PIPESTATUS[0]}
	if [[ $status -ne 0 ]]; then
		reason=$(awk 'NF {last=$0} /[Ee]rror:|[Ff]atal:/ && !err {err=$0}
			END {print err ? err : last}' "$output")
		record_failure "$label" "${reason:-Command failed} (exit $status)"
	fi
	rm -f "$output"
	return "$status"
}

# A child may fail before it has a chance to identify a specific package.
run_component() {
	local label=$1 before status
	shift
	before=$(wc -c <"$LICHT_FAILURES")
	"$@" || {
		status=$?
		install_status=1
		if [[ $(wc -c <"$LICHT_FAILURES") -eq $before ]]; then
			record_failure "$label" "Command failed (exit $status)"
		fi
		return "$status"
	}
}

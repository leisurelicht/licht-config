#!/bin/bash

# Compatibility entry point for the Claude module.
script_dir=$(cd "$(dirname "$0")" && pwd) || exit 1
exec "$script_dir/install.sh" --apps claude "$@"

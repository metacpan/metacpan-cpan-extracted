#!/bin/bash

set -e

# Hooks run in a non-interactive shell, where mise's shell activation has not happened, and the
# linters are mise-managed. Some contexts that run hooks (GUI git clients, editors) don't even have
# mise's own install dir on PATH, so look for it there too.
mise=$(command -v mise || true)
if [ -z "$mise" ] && [ -x "$HOME/.local/bin/mise" ]; then
    mise="$HOME/.local/bin/mise"
fi
if [ -z "$mise" ]; then
    echo "Cannot find mise, which is needed to run the linters. See https://mise.jdx.dev/." >&2
    exit 1
fi

exec "$mise" exec -- precious lint -s

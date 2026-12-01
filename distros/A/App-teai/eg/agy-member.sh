#!/bin/sh
h=$(mktemp -d "$HOME/.cache/agy-home.XXXXXX") || exit 1
mkdir -p "$h/.gemini/antigravity-cli"
printf '{"permissions":{"allow":["read_file(%s)"]}}\n' "$PWD" > "$h/.gemini/antigravity-cli/settings.json"
set -- --tmpfs "$HOME/.config/teai"
if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR/teai" ]; then
    set -- "$@" --tmpfs "$XDG_RUNTIME_DIR/teai"
fi
bwrap --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp \
    "$@" --bind "$h" "$h" --die-with-parent \
    --setenv HOME "$h" --unsetenv SSH_CONNECTION --setenv AGY_CLI_DISABLE_AUTO_UPDATE true \
    agy --model gemini-4-argon-high --print-timeout 25m --disable-slash-commands
rc=$?
rm -rf "$h"
exit $rc

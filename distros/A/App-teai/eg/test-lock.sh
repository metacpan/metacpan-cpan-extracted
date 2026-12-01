#!/bin/sh
if [ -n "$TEAI_TEST_LOCK" ]; then
    l=$TEAI_TEST_LOCK
elif [ -n "$GLOBAL" ]; then
    l=/tmp/teai-test.lock
else
    d=$(git rev-parse --git-common-dir 2>/dev/null) && d=$(CDPATH= cd -- "$d" && pwd -P) || d=$(pwd -P)
    l=/tmp/teai-test-$(printf %s "$d" | sha1sum | cut -c1-12).lock
fi
exec flock -E 4 ${WAIT:+-w "$WAIT"} "$l" "$@"

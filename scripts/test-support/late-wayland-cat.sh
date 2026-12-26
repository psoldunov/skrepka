#!/bin/sh
set -eu
if [ -e "$SKREPKA_TEST_COPIED" ]; then
    : > "$SKREPKA_TEST_ASKED"
    while [ ! -e "$SKREPKA_TEST_RELEASE" ]; do sleep 0.02; done
fi
: > "$SKREPKA_TEST_COPIED"
exec /bin/cat "$@"

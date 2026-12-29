#!/usr/bin/env bash
# Run every host-side regression test, a few at a time. No device needed.
#
# Usage: ./scripts/run-tests.sh        (JOBS=8 to change the parallelism)
#
# Tests in KNOWN_FAILURES still run and are reported, but do not fail the run.
# A listed test that passes does fail it, so the list cannot go stale.
set -euo pipefail
cd "$(dirname "$0")/.."

export KNOWN_FAILURES="
scripts/tests/localization/test_language_pack.py
tests/review-gps-toggle/test_manual_exploit_prompt_lifecycle.py
"

run_one() {
    local test="$1" runner=bash output known=0
    case "$test" in *.py) runner=python3 ;; esac
    if printf '%s' "$KNOWN_FAILURES" | grep -Fxq "$test"; then known=1; fi
    if output="$("$runner" "$test" 2>&1)"; then
        if [ "$known" = 1 ]; then
            echo "UNEXPECTED PASS  $test (remove it from KNOWN_FAILURES)"
            return 1
        fi
        echo "PASS             $test"
    elif [ "$known" = 1 ]; then
        echo "KNOWN FAILURE    $test"
    else
        printf 'FAIL             %s\n%s\n' "$test" "$output"
        return 1
    fi
}
export -f run_one

find tests scripts/tests -type f \( -name 'test_*.py' -o -name 'test_*.sh' -o -name 'run_native_tests.sh' \) -print0 \
    | sort -z | xargs -0 -n1 -P "${JOBS:-4}" bash -c 'run_one "$1"' _

#!/bin/bash
# Builds and runs the WeatherClass unit tests in the Connect IQ simulator.
#
#   ./tests/run-tests.sh
#
# Needs the simulator to start from scratch (only the first monkeydo after a start runs the
# app), so the script restarts it. The verdict is the RESULTS block: monkeydo reports -t runs
# with exit code 1 whether the tests pass or fail, so the exit code is not used.
set -u

export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk}"
export PATH="$JAVA_HOME/bin:$PATH"
SDK="${CIQ_SDK:-$HOME/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.3.0-2026-10-20-95888f262}"
KEY="${CIQ_KEY:-$HOME/.garmin-keys/vredo_key.der}"
cd "$(dirname "$0")/.." || exit 1

echo "== building the test build (real source/ + tests/) =="
rm -f /tmp/VreDoTests.prg
"$SDK/bin/monkeyc" -t -d fenix847mm -f tests/monkey-test.jungle -o /tmp/VreDoTests.prg \
    -y "$KEY" -w 2>&1 | grep -E "BUILD|ERROR" || true
# A failed build must not fall back to the binary of a previous run.
[ -f /tmp/VreDoTests.prg ] || { echo "build failed"; exit 1; }

echo "== starting the simulator =="
pkill -f "ConnectIQ.app/Contents/MacOS/simulator" 2>/dev/null
sleep 2
(caffeinate -d "$SDK/bin/ConnectIQ.app/Contents/MacOS/simulator" >/tmp/vredo-tests-sim.log 2>&1 &)
sleep 20

echo "== running the tests =="
"$SDK/bin/monkeydo" /tmp/VreDoTests.prg fenix847mm -t 2>&1 | tee /tmp/vredo-tests.log | sed -n '/^RESULTS/,$p'
pkill -f "ConnectIQ.app/Contents/MacOS/simulator" 2>/dev/null

grep -q "PASSED (" /tmp/vredo-tests.log && echo "OK: all tests passed" || { echo "FAILED: see /tmp/vredo-tests.log"; exit 1; }

#!/usr/bin/env bash
# swift-ecpay's gate: swift-format's lint with the repository's .swift-format, the build with every warning an error
# (Package.swift's settings), the unit tests, which reach no host but 127.0.0.1, and last the stage tests, which
# call ECPay's stage hosts as its published test merchants. Each step one line with its seconds, under a wall-clock
# bound; a failing step prints its output and the gate stops there.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
PATH=$HOME/.local/share/swiftly/bin:$PATH
logs=$(mktemp -d)
trap 'rm -rf "$logs"' EXIT
began=$SECONDS

# the Xcode toolchain's swift-format on macOS, swift.org's on Linux
if command -v xcrun >/dev/null; then format=(xcrun swift-format); else format=(swift-format); fi

run() {
  local step=$1 bound=$2
  shift 2
  local start=$SECONDS status=0
  timeout --kill-after=10 "$bound" "$@" >"$logs/$step.log" 2>&1 || status=$?
  if [ "$status" -ne 0 ]; then
    cat "$logs/$step.log"
    [ "$status" -eq 124 ] && echo "gate: $step ran past its bound of $bound"
    # what a stage test that threw StageUnreachable (Tests/EcpayStageTests/StageSupport.swift) prints
    if [ "$step" = stage ] && grep -q "Caught error: ECPay's stage host was unreachable" "$logs/$step.log"; then
      echo "gate: ECPay's stage host was unreachable: the network or ECPay, not a behaviour of this package"
    fi
    echo "gate: failed at $step"
    exit 1
  fi
  echo "$step: ok in $((SECONDS - start))s"
}

# The tests of one target. swift test exits 0 when no test ran.
tests() {
  local output status=0
  output=$(swift test --skip-build --filter "^$1\." 2>&1) || status=$?
  printf '%s\n' "$output"
  [ "$status" -eq 0 ] || return "$status"
  grep -Eq 'Test run with [1-9][0-9]* tests? in .* passed' <<<"$output" || { echo "no test ran"; return 1; }
}

run format 2m "${format[@]}" lint --strict --parallel --recursive Package.swift Sources Tests
run build 15m swift build --build-tests
export -f tests
run unit 10m bash -c 'tests EcpayTests'
tail -n 1 "$logs/unit.log"
run stage 10m bash -c 'tests EcpayStageTests'
tail -n 1 "$logs/stage.log"
echo "gate: ok in $((SECONDS - began))s"

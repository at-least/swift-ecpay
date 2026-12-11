#!/usr/bin/env bash
# swift-ecpay's gate: swift-format's lint with the repository's .swift-format, the build with every warning an error
# (Package.swift's settings), and the tests. Each step one line with its seconds, under a wall-clock bound; a failing
# step prints its output and the gate stops there.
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
    echo "gate: failed at $step"
    exit 1
  fi
  echo "$step: ok in $((SECONDS - start))s"
}

# A proxy nothing listens on, for every host but a loopback one: a test that made a client outside
# Tests/EcpayTests/TestSupport.swift's testClient still could not reach ECPay. swift test exits 0 when no test ran.
tests() {
  local output status=0
  output=$(env -u NO_PROXY -u no_proxy -u https_proxy -u http_proxy \
    HTTPS_PROXY=http://127.0.0.1:1 HTTP_PROXY=http://127.0.0.1:1 swift test --skip-build 2>&1) || status=$?
  printf '%s\n' "$output"
  [ "$status" -eq 0 ] || return "$status"
  grep -Eq 'Test run with [1-9][0-9]* tests? in .* passed' <<<"$output" || { echo "no test ran"; return 1; }
}

run format 2m "${format[@]}" lint --strict --parallel --recursive Package.swift Sources Tests
run build 15m swift build --build-tests
export -f tests
run test 10m bash -c tests
tail -n 1 "$logs/test.log"
echo "gate: ok in $((SECONDS - began))s"

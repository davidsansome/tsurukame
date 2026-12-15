#!/usr/bin/env bash
set -euo pipefail

# Run or record Tsurukame visual snapshot tests across iPhone, iPhone Duo, iPad, and Mac Catalyst.
#
# Usage:
#   ./ios/scripts/snapshot-tests.sh [--record] [--platform all|iphone|duo|ipad|mac] [--derived-data PATH] [--result-dir PATH]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
WORKSPACE="$REPO_ROOT/ios/Tsurukame.xcworkspace"
SCHEME="SnapshotTests"

RECORD=0
PLATFORM="all"
DERIVED_DATA="${DERIVED_DATA:-$REPO_ROOT/.build/SnapshotDerivedData}"
RESULT_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --record)
      RECORD=1
      shift
      ;;
    --platform)
      PLATFORM="$2"
      shift 2
      ;;
    --derived-data)
      DERIVED_DATA="$2"
      shift 2
      ;;
    --result-dir)
      RESULT_DIR="$2"
      shift 2
      ;;
    -h|--help)
      sed -n '3,10p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

CREATED_SIMS=()
cleanup_sims() {
  for udid in "${CREATED_SIMS[@]:-}"; do
    [[ -n "$udid" ]] || continue
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    xcrun simctl delete "$udid" >/dev/null 2>&1 || true
  done
}
trap cleanup_sims EXIT

latest_ios_runtime_for_device() {
  local device_type="$1"
  xcrun simctl list runtimes available -j | python3 -c "
import json, sys
data = json.load(sys.stdin)
device_type = '$device_type'
ios = []
for r in data['runtimes']:
    if not r.get('isAvailable') or not r['identifier'].startswith('com.apple.CoreSimulator.SimRuntime.iOS-'):
        continue
    supported = [d['identifier'] for d in r.get('supportedDeviceTypes', [])]
    if not supported or device_type in supported:
        ios.append(r)
ios.sort(key=lambda r: [int(x) for x in r['version'].split('.')], reverse=True)
if not ios:
    sys.exit(1)
print(ios[0]['identifier'])
"
}

find_device_type() {
  local pattern="$1"
  xcrun simctl list devicetypes -j | python3 -c "
import json, re, sys
data = json.load(sys.stdin)
for d in data['devicetypes']:
    if re.search(r'$pattern', d['identifier']):
        print(d['identifier'])
        sys.exit(0)
sys.exit(1)
"
}

run_sim_platform() {
  local tag="$1"
  local device_pattern="$2"
  local device_type
  device_type="$(find_device_type "$device_pattern")" || return 1
  local runtime
  runtime="$(latest_ios_runtime_for_device "$device_type")" || return 1

  local sim_name="tsurukame-snap-${tag}-$$"
  echo "==> Creating simulator $sim_name ($device_type / $runtime)"
  local udid
  udid="$(xcrun simctl create "$sim_name" "$device_type" "$runtime")" || return 1
  CREATED_SIMS+=("$udid")

  xcrun simctl boot "$udid" || return 1
  xcrun simctl bootstatus "$udid" -b >/dev/null || return 1

  local extra_args=()
  if [[ -n "$RESULT_DIR" ]]; then
    mkdir -p "$RESULT_DIR"
    rm -rf "$RESULT_DIR/${tag}.xcresult"
    extra_args+=(-resultBundlePath "$RESULT_DIR/${tag}.xcresult")
  fi

  echo "==> Building SnapshotTests for $tag"
  xcodebuild build-for-testing \
    -workspace "$WORKSPACE" \
    -scheme "$SCHEME" \
    -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath "$DERIVED_DATA" \
    CODE_SIGNING_ALLOWED=NO || return 1

  echo "==> Running SnapshotTests for $tag (record=$RECORD)"
  set +e
  TEST_RUNNER_SNAPSHOT_RECORD="$RECORD" \
  TEST_RUNNER_SNAPSHOT_DEVICE_TAG="$tag" \
  xcodebuild test-without-building \
    -workspace "$WORKSPACE" \
    -scheme "$SCHEME" \
    -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath "$DERIVED_DATA" \
    -only-testing:SnapshotTests \
    CODE_SIGNING_ALLOWED=NO \
    ${extra_args[@]+"${extra_args[@]}"}
  local status=$?
  set -e

  xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
  xcrun simctl delete "$udid" >/dev/null 2>&1 || true

  if [[ "$RECORD" == "1" ]]; then
    echo "==> Recorded goldens for $tag (xcodebuild exit=$status; expected non-zero in record mode)"
    return 0
  fi
  return "$status"
}

run_mac_platform() {
  local tag="MacCatalyst"
  local extra_args=()
  if [[ -n "$RESULT_DIR" ]]; then
    mkdir -p "$RESULT_DIR"
    rm -rf "$RESULT_DIR/${tag}.xcresult"
    extra_args+=(-resultBundlePath "$RESULT_DIR/${tag}.xcresult")
  fi

  echo "==> Building SnapshotTests for $tag"
  xcodebuild build-for-testing \
    -workspace "$WORKSPACE" \
    -scheme "$SCHEME" \
    -destination "platform=macOS,variant=Mac Catalyst" \
    -derivedDataPath "$DERIVED_DATA" \
    CODE_SIGNING_ALLOWED=NO || return 1

  echo "==> Running SnapshotTests for $tag (record=$RECORD)"
  set +e
  TEST_RUNNER_SNAPSHOT_RECORD="$RECORD" \
  TEST_RUNNER_SNAPSHOT_DEVICE_TAG="$tag" \
  xcodebuild test-without-building \
    -workspace "$WORKSPACE" \
    -scheme "$SCHEME" \
    -destination "platform=macOS,variant=Mac Catalyst" \
    -derivedDataPath "$DERIVED_DATA" \
    -only-testing:SnapshotTests \
    CODE_SIGNING_ALLOWED=NO \
    ${extra_args[@]+"${extra_args[@]}"}
  local status=$?
  set -e

  if [[ "$RECORD" == "1" ]]; then
    echo "==> Recorded goldens for $tag (xcodebuild exit=$status; expected non-zero in record mode)"
    return 0
  fi
  return "$status"
}

case "$PLATFORM" in
  iphone)
    run_sim_platform "iPhone" 'SimDeviceType\.iPhone-18-Pro$'
    ;;
  duo)
    run_sim_platform "iPhoneDuo" 'SimDeviceType\.iPhone-Duo$'
    ;;
  ipad)
    run_sim_platform "iPad" 'SimDeviceType\.iPad-Pro-11-inch-M5'
    ;;
  mac)
    run_mac_platform
    ;;
  all)
    overall=0
    run_sim_platform "iPhone" 'SimDeviceType\.iPhone-18-Pro$' || overall=1
    run_sim_platform "iPhoneDuo" 'SimDeviceType\.iPhone-Duo$' || overall=1
    run_sim_platform "iPad" 'SimDeviceType\.iPad-Pro-11-inch-M5' || overall=1
    run_mac_platform || overall=1
    exit "$overall"
    ;;
  *)
    echo "Unsupported platform: $PLATFORM (expected all|iphone|duo|ipad|mac)" >&2
    exit 1
    ;;
esac

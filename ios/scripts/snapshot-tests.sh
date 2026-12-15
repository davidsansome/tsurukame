#!/usr/bin/env bash
set -euo pipefail

# Run or record Tsurukame visual snapshot tests across iPhone, iPhone Duo, iPad, and Mac Catalyst.
#
# Usage:
#   ./ios/scripts/snapshot-tests.sh [--record] [--platform all|iphone|duo|ipad|mac] \
#     [--only-testing <TestClass[/testMethod]>]... [--derived-data PATH] [--result-dir PATH] \
#     [--no-template]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
WORKSPACE="$REPO_ROOT/ios/Tsurukame.xcworkspace"
SCHEME="SnapshotTests"

RECORD=0
PLATFORM="all"
DERIVED_DATA="${DERIVED_DATA:-$REPO_ROOT/.build/SnapshotDerivedData}"
RESULT_DIR=""
ONLY_TESTING=()
# Reuse pre-migrated APFS-cloned template simulators locally; on ephemeral single-use CI VMs,
# creating once directly avoids the extra shutdown+clone step.
USE_TEMPLATE=1
if [[ -n "${CI:-}" ]]; then
  USE_TEMPLATE=0
fi
TEMPLATE_LOCK_DIR="${HOME}/Library/Caches/tsurukame-sim-templates"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --record)
      RECORD=1
      shift
      ;;
    --platform)
      [[ $# -ge 2 ]] || { echo "Missing value for --platform" >&2; exit 1; }
      PLATFORM="$2"
      shift 2
      ;;
    --only-testing)
      [[ $# -ge 2 ]] || { echo "Missing value for --only-testing" >&2; exit 1; }
      spec="$2"
      if [[ "$spec" != "$SCHEME" && "$spec" != "$SCHEME/"* ]]; then
        spec="$SCHEME/$spec"
      fi
      ONLY_TESTING+=("-only-testing:$spec")
      shift 2
      ;;
    --derived-data)
      [[ $# -ge 2 ]] || { echo "Missing value for --derived-data" >&2; exit 1; }
      DERIVED_DATA="$2"
      shift 2
      ;;
    --result-dir)
      [[ $# -ge 2 ]] || { echo "Missing value for --result-dir" >&2; exit 1; }
      RESULT_DIR="$2"
      shift 2
      ;;
    --no-template)
      USE_TEMPLATE=0
      shift
      ;;
    -h|--help)
      sed -n '4,9p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if [[ ${#ONLY_TESTING[@]} -eq 0 ]]; then
  ONLY_TESTING=("-only-testing:$SCHEME")
fi

CREATED_SIMS=()
SIM_BUILT=0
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

# Prints ONLY the new simulator's UDID to stdout (all progress logs go to stderr) so callers can
# capture it cleanly with `udid="$(create_or_clone_sim ...)"`.
create_or_clone_sim() {
  local sim_name="$1"
  local device_type="$2"
  local runtime="$3"

  if [[ "$USE_TEMPLATE" == "0" ]]; then
    echo "==> Creating simulator $sim_name ($device_type / $runtime)" >&2
    xcrun simctl create "$sim_name" "$device_type" "$runtime"
    return $?
  fi

  mkdir -p "$TEMPLATE_LOCK_DIR"
  python3 - "$sim_name" "$device_type" "$runtime" "$TEMPLATE_LOCK_DIR" <<'PY'
import fcntl
import json
import os
import subprocess
import sys
import time

clone_name, device_type, runtime, lock_dir = sys.argv[1:5]
short_device = device_type.rsplit(".", 1)[-1]
short_runtime = runtime.rsplit(".", 1)[-1]
template_name = f"tsurukame-snap-template-{short_device}-{short_runtime}"
lock_path = os.path.join(lock_dir, f"{template_name}.lock")


def run(cmd, capture=False):
    if capture:
        res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=sys.stderr, text=True, check=True)
        return res.stdout.strip()
    subprocess.run(cmd, stdout=sys.stderr, stderr=sys.stderr, check=True)
    return ""


def find_template():
    raw = subprocess.check_output(["xcrun", "simctl", "list", "devices", "-j"], text=True)
    data = json.loads(raw)
    for dev in data.get("devices", {}).get(runtime, []):
        if dev.get("isAvailable", True) and dev.get("name") == template_name:
            return dev["udid"], dev.get("state", "")
    return None, None


def ensure_shutdown(udid):
    subprocess.run(["xcrun", "simctl", "shutdown", udid], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(60):
        _, st = find_template()
        if st == "Shutdown":
            return
        time.sleep(0.5)
    raise RuntimeError(f"Template simulator {udid} did not reach Shutdown state")


with open(lock_path, "w") as lock_file:
    fcntl.flock(lock_file, fcntl.LOCK_EX)

    template_udid, state = find_template()
    if not template_udid:
        print(
            f"==> Creating & migrating template simulator {template_name} ({device_type} / {runtime})",
            file=sys.stderr,
        )
        template_udid = run(["xcrun", "simctl", "create", template_name, device_type, runtime], capture=True)
        try:
            run(["xcrun", "simctl", "boot", template_udid])
            subprocess.run(["xcrun", "simctl", "bootstatus", template_udid, "-b"], stdout=subprocess.DEVNULL, stderr=sys.stderr, check=True)
            ensure_shutdown(template_udid)
        except BaseException:
            subprocess.run(["xcrun", "simctl", "shutdown", template_udid], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            subprocess.run(["xcrun", "simctl", "delete", template_udid], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            raise
    elif state != "Shutdown":
        ensure_shutdown(template_udid)

    print(f"==> Cloning simulator {clone_name} from template {template_name}", file=sys.stderr)
    clone_udid = run(["xcrun", "simctl", "clone", template_udid, clone_name], capture=True)
    print(clone_udid)
PY
}

boot_sim() {
  local udid="$1"
  xcrun simctl boot "$udid" || return 1
  xcrun simctl bootstatus "$udid" -b >/dev/null || return 1
}

run_sim_platform() {
  local tag="$1"
  local device_pattern="$2"
  local device_type
  device_type="$(find_device_type "$device_pattern")" || return 1
  local runtime
  runtime="$(latest_ios_runtime_for_device "$device_type")" || return 1

  local sim_name="tsurukame-snap-${tag}-$$"
  local udid
  udid="$(create_or_clone_sim "$sim_name" "$device_type" "$runtime")" || return 1
  CREATED_SIMS+=("$udid")

  if ! boot_sim "$udid"; then
    echo "==> Boot failed for $tag ($udid); deleting and retrying once..." >&2
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    xcrun simctl delete "$udid" >/dev/null 2>&1 || true
    udid="$(create_or_clone_sim "${sim_name}-retry" "$device_type" "$runtime")" || return 1
    CREATED_SIMS+=("$udid")
    boot_sim "$udid" || return 1
  fi

  local extra_args=()
  if [[ -n "$RESULT_DIR" ]]; then
    mkdir -p "$RESULT_DIR"
    rm -rf "$RESULT_DIR/${tag}.xcresult"
    extra_args+=(-resultBundlePath "$RESULT_DIR/${tag}.xcresult")
  fi

  if [[ "$SIM_BUILT" == "0" ]]; then
    echo "==> Building SnapshotTests for iOS Simulator ($tag)"
    xcodebuild build-for-testing \
      -workspace "$WORKSPACE" \
      -scheme "$SCHEME" \
      -destination "platform=iOS Simulator,id=$udid" \
      -derivedDataPath "$DERIVED_DATA" \
      CODE_SIGNING_ALLOWED=NO || return 1
    SIM_BUILT=1
  else
    echo "==> Reusing iOS Simulator build for $tag"
  fi

  echo "==> Running SnapshotTests for $tag (record=$RECORD, filter=${ONLY_TESTING[*]})"
  set +e
  TEST_RUNNER_SNAPSHOT_RECORD="$RECORD" \
  TEST_RUNNER_SNAPSHOT_DEVICE_TAG="$tag" \
  xcodebuild test-without-building \
    -workspace "$WORKSPACE" \
    -scheme "$SCHEME" \
    -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath "$DERIVED_DATA" \
    "${ONLY_TESTING[@]}" \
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

  echo "==> Running SnapshotTests for $tag (record=$RECORD, filter=${ONLY_TESTING[*]})"
  set +e
  TEST_RUNNER_SNAPSHOT_RECORD="$RECORD" \
  TEST_RUNNER_SNAPSHOT_DEVICE_TAG="$tag" \
  xcodebuild test-without-building \
    -workspace "$WORKSPACE" \
    -scheme "$SCHEME" \
    -destination "platform=macOS,variant=Mac Catalyst" \
    -derivedDataPath "$DERIVED_DATA" \
    "${ONLY_TESTING[@]}" \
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

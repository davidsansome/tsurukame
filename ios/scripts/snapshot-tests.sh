#!/usr/bin/env bash
set -euo pipefail

# Run or record Tsurukame visual snapshot tests across iPhone, iPhone Duo, iPad, and Mac Catalyst.
#
# Usage:
#   ./ios/scripts/snapshot-tests.sh [--record] [--platform all|ios|iphone|duo|ipad|mac] \
#     [--only-testing <TestClass[/testMethod]>]... [--derived-data PATH] [--result-dir PATH] \
#     [--cloned-source-packages PATH] [--no-template] [--verbose]
#   ./ios/scripts/snapshot-tests.sh --app-store [--platform all|ios|iphone|ipad|mac]
#     Renders the App Store screenshots into ios/fastlane instead of running the tests.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
WORKSPACE="$REPO_ROOT/ios/Tsurukame.xcworkspace"
SCHEME="SnapshotTests"

# Pinned simulator runtimes matching the GitHub Actions `xcode-27` (Xcode 27.2) runner so local
# recordings and CI never drift across minor iOS point releases. iPhone Duo ships on its own
# device-specific iOS 27.2 runtime (`iOS-27-2-iPhone19-4`).
IOS_RUNTIME="${SNAPSHOT_IOS_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}"
DUO_RUNTIME="${SNAPSHOT_DUO_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4}"

RECORD=0
APP_STORE=0
VERBOSE=0
PLATFORM="all"
DERIVED_DATA="${DERIVED_DATA:-$REPO_ROOT/.build/SnapshotDerivedData}"
RESULT_DIR=""
CLONED_SOURCE_PACKAGES="${CLONED_SOURCE_PACKAGES:-}"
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
    --app-store)
      APP_STORE=1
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
    --cloned-source-packages)
      [[ $# -ge 2 ]] || { echo "Missing value for --cloned-source-packages" >&2; exit 1; }
      CLONED_SOURCE_PACKAGES="$2"
      shift 2
      ;;
    --no-template)
      USE_TEMPLATE=0
      shift
      ;;
    -v|--verbose)
      VERBOSE=1
      shift
      ;;
    -h|--help)
      sed -n '4,11p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

# Simulators for each platform. App Store screenshots need the largest screens.
IPHONE_DEVICE='SimDeviceType\.iPhone-18-Pro$'
IPAD_DEVICE='SimDeviceType\.iPad-Pro-11-inch-M5'
IOS_SCREENSHOT_DIR="$REPO_ROOT/ios/fastlane/screenshots/en-AU"
MAC_SCREENSHOT_DIR="$REPO_ROOT/ios/fastlane/screenshots_mac/en-AU"
if [[ "$APP_STORE" == "1" ]]; then
  if [[ "$RECORD" == "1" || ${#ONLY_TESTING[@]} -gt 0 || "$PLATFORM" == "duo" ]]; then
    echo "--app-store can't be used with --record, --only-testing or --platform duo" >&2
    exit 1
  fi
  ONLY_TESTING=("-only-testing:$SCHEME/AppStoreScreenshotTests")
  IPHONE_DEVICE='SimDeviceType\.iPhone-17-Pro-Max$'
  IPAD_DEVICE='SimDeviceType\.iPad-Pro-13-inch-M5-12GB$'
fi

if [[ ${#ONLY_TESTING[@]} -eq 0 ]]; then
  ONLY_TESTING=("-only-testing:$SCHEME")
fi

SPM_ARGS=()
if [[ -n "$CLONED_SOURCE_PACKAGES" ]]; then
  SPM_ARGS+=(-clonedSourcePackagesDirPath "$CLONED_SOURCE_PACKAGES")
fi

CREATED_SIMS=()
IOS_XCTESTRUN=""
TEMP_LOG_DIR=""
LOG_DIR=""

cleanup() {
  for udid in "${CREATED_SIMS[@]:-}"; do
    [[ -n "$udid" ]] || continue
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    xcrun simctl delete "$udid" >/dev/null 2>&1 || true
  done
  if [[ -n "$TEMP_LOG_DIR" && -d "$TEMP_LOG_DIR" ]]; then
    rm -rf "$TEMP_LOG_DIR"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ "$VERBOSE" == "0" ]]; then
  if [[ -n "$RESULT_DIR" ]]; then
    LOG_DIR="$RESULT_DIR/logs"
    mkdir -p "$LOG_DIR"
  else
    TEMP_LOG_DIR="$(mktemp -d)"
    LOG_DIR="$TEMP_LOG_DIR"
  fi
fi

dump_failure_log() {
  local kind="$1"
  local label="$2"
  local log_file="$3"
  [[ -s "$log_file" ]] || return 0

  if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then
    echo "::group::Full ${kind} log (${label})"
    cat "$log_file"
    echo "::endgroup::"
  fi

  if [[ "$kind" == "build" ]]; then
    python3 - "$log_file" <<'PY' >&2
import re, sys

with open(sys.argv[1], errors="replace") as f:
    lines = f.readlines()

error_idx = [
    i for i, l in enumerate(lines)
    if re.search(r"(^|\s)(error:|xcodebuild: error:|\*\* TEST BUILD FAILED \*\*|The following build commands failed:)", l)
]

if error_idx:
    # Include a small window around each error plus everything from "The following build commands failed:".
    keep = set()
    for i in error_idx:
        if "The following build commands failed:" in lines[i]:
            keep.update(range(i, len(lines)))
        else:
            keep.update(range(max(0, i - 1), min(len(lines), i + 4)))
    excerpt = [lines[i] for i in sorted(keep)]
    if len(excerpt) > 120:
        excerpt = excerpt[:120] + [f"... ({len(excerpt) - 120} more error lines truncated)\n"]
    sys.stdout.writelines(excerpt)
else:
    sys.stdout.writelines(lines[-80:])
PY
  else
    # For test failures, filtered output already printed failing test cases and error lines.
    # Only print the tail when no test-level error was emitted (e.g. simulator or test host crash).
    if ! grep -Eq "(Test Case '.*' failed|:[0-9]+:[[:space:]]*error:|failed -)" "$log_file"; then
      tail -n 80 "$log_file" >&2
    fi
  fi

  if [[ -n "$RESULT_DIR" ]]; then
    echo "==> Full ${kind} log saved to $log_file" >&2
  fi
}

filter_test_output() {
  python3 -u -c '
import re, sys

sys.stdin.reconfigure(errors="replace")
sys.stdout.reconfigure(errors="replace")

pattern = re.compile(
    r"^(Test Suite \x27.+\x27 (passed|failed)|"
    r"Test Case \x27.+\x27 (passed|failed)|"
    r"\s+Executed \d+ test|"
    r"\*\* TEST .+\*\*|"
    r"Testing failed:|"
    r"Failing tests:|"
    r"\t.+\(\)$|"
    r".*xcodebuild: error:|"
    r".*:\d+:\s*error:|"
    r".*\bfailed\s*-)"
)
failure_start = re.compile(r"(:\d+:\s*error:|\bfailed\s*-)")
failure_end = re.compile(
    r"^(Test Suite \x27|Test Case \x27|\s+Executed \d+ test|\*\* TEST |"
    r"Testing failed:|Failing tests:|\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})"
)

in_failure = False
continuation_lines = 0
for line in sys.stdin:
    if in_failure:
        if failure_end.search(line) or continuation_lines >= 40:
            in_failure = False
            continuation_lines = 0
        else:
            if failure_start.search(line):
                continuation_lines = 0
            else:
                continuation_lines += 1
            sys.stdout.write(line)
            sys.stdout.flush()
            continue
    if pattern.search(line):
        sys.stdout.write(line)
        sys.stdout.flush()
        if failure_start.search(line):
            in_failure = True
            continuation_lines = 0
'
}

run_xcodebuild_build() {
  local label="$1"
  local log_name="$2"
  shift 2

  echo "==> Building SnapshotTests for $label"
  if [[ "$VERBOSE" == "1" ]]; then
    xcodebuild build-for-testing "$@"
    return $?
  fi

  local build_log="$LOG_DIR/$log_name"
  local start_ts=$SECONDS
  local had_errexit=0
  [[ $- == *e* ]] && had_errexit=1
  set +e
  xcodebuild build-for-testing -quiet "$@" >"$build_log" 2>&1
  local status=$?
  (( had_errexit )) && set -e
  local elapsed=$((SECONDS - start_ts))

  if [[ "$status" -eq 0 ]]; then
    echo "==> Built SnapshotTests for $label (${elapsed}s)"
  else
    echo "==> Build failed for $label (exit=$status, ${elapsed}s)" >&2
    dump_failure_log "build" "$label" "$build_log" || true
  fi
  return "$status"
}

run_xcodebuild_test() {
  local tag="$1"
  shift

  local screenshot_dir=""
  if [[ "$APP_STORE" == "1" ]]; then
    screenshot_dir="$IOS_SCREENSHOT_DIR"
    [[ "$tag" == "MacCatalyst" ]] && screenshot_dir="$MAC_SCREENSHOT_DIR"
  fi

  echo "==> Running SnapshotTests for $tag (record=$RECORD, filter=${ONLY_TESTING[*]})"
  local had_errexit=0
  [[ $- == *e* ]] && had_errexit=1
  if [[ "$VERBOSE" == "1" ]]; then
    set +e
    TEST_RUNNER_SNAPSHOT_RECORD="$RECORD" \
    TEST_RUNNER_SNAPSHOT_DEVICE_TAG="$tag" \
    TEST_RUNNER_APP_STORE_SCREENSHOT_DIR="$screenshot_dir" \
    xcodebuild test-without-building "$@"
    local status=$?
    (( had_errexit )) && set -e
    return "$status"
  fi

  local test_log="$LOG_DIR/test-${tag}.log"
  set +e
  TEST_RUNNER_SNAPSHOT_RECORD="$RECORD" \
  TEST_RUNNER_SNAPSHOT_DEVICE_TAG="$tag" \
  TEST_RUNNER_APP_STORE_SCREENSHOT_DIR="$screenshot_dir" \
  xcodebuild test-without-building "$@" 2>&1 | tee "$test_log" | filter_test_output
  local status="${PIPESTATUS[0]}"
  (( had_errexit )) && set -e

  if [[ "$status" -ne 0 && "$RECORD" == "0" ]]; then
    dump_failure_log "test" "$tag" "$test_log" || true
  fi
  return "$status"
}

require_ios_runtime() {
  local device_type="$1"
  local pinned_runtime="$2"
  python3 - "$device_type" "$pinned_runtime" <<'PY'
import json
import subprocess
import sys

device_type, pinned = sys.argv[1:3]
raw = subprocess.check_output(["xcrun", "simctl", "list", "runtimes", "available", "-j"], text=True)
data = json.loads(raw)
installed_ios = []
for r in data["runtimes"]:
    ident = r["identifier"]
    if not r.get("isAvailable") or not ident.startswith("com.apple.CoreSimulator.SimRuntime.iOS-"):
        continue
    installed_ios.append(ident)
    if ident == pinned:
        supported = [d["identifier"] for d in r.get("supportedDeviceTypes", [])]
        if supported and device_type not in supported:
            print(
                f"Error: pinned runtime '{pinned}' does not support device type '{device_type}'.",
                file=sys.stderr,
            )
            sys.exit(1)
        print(ident)
        sys.exit(0)

print(
    f"Error: pinned simulator runtime '{pinned}' is not installed.\n"
    f"Install it in Xcode (Settings -> Components) or via: xcodebuild -downloadPlatform iOS\n"
    f"Installed iOS runtimes: {', '.join(sorted(installed_ios)) or '(none)'}",
    file=sys.stderr,
)
sys.exit(1)
PY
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

find_xctestrun() {
  local platform_glob="$1"
  local matches=()
  shopt -s nullglob
  matches=("$DERIVED_DATA/Build/Products/${SCHEME}_${platform_glob}"*.xctestrun)
  shopt -u nullglob
  if [[ ${#matches[@]} -eq 0 ]]; then
    echo "Error: no .xctestrun matching '${SCHEME}_${platform_glob}*.xctestrun' in $DERIVED_DATA/Build/Products" >&2
    return 1
  fi
  # If multiple exist, pick the most recently modified one.
  ls -t "${matches[@]}" | head -n 1
}

build_ios_sim() {
  [[ -n "$IOS_XCTESTRUN" ]] && return 0
  rm -f "$DERIVED_DATA/Build/Products/${SCHEME}_iphonesimulator"*.xctestrun
  # Build with 0 simulators booted so xcodebuild gets 100% of VM CPU/RAM.
  # `generic/platform=iOS Simulator` has no active arch, so pin ARCHS to the host arch
  # to avoid building a fat x86_64+arm64 binary (which doubles compile time).
  local host_arch
  host_arch="$(uname -m)"
  run_xcodebuild_build "iOS Simulator" "build-ios.log" \
    -workspace "$WORKSPACE" \
    -scheme "$SCHEME" \
    -destination "generic/platform=iOS Simulator" \
    -derivedDataPath "$DERIVED_DATA" \
    ${SPM_ARGS[@]+"${SPM_ARGS[@]}"} \
    ARCHS="$host_arch" \
    ONLY_ACTIVE_ARCH=YES \
    CODE_SIGNING_ALLOWED=NO || return 1
  IOS_XCTESTRUN="$(find_xctestrun "iphonesimulator")" || return 1
}

run_sim_platform() {
  local tag="$1"
  local device_pattern="$2"
  local pinned_runtime="$3"

  build_ios_sim || return 1

  local device_type
  device_type="$(find_device_type "$device_pattern")" || return 1
  local runtime
  runtime="$(require_ios_runtime "$device_type" "$pinned_runtime")" || return 1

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

  local status=0
  run_xcodebuild_test "$tag" \
    -xctestrun "$IOS_XCTESTRUN" \
    -destination "platform=iOS Simulator,id=$udid" \
    "${ONLY_TESTING[@]}" \
    ${extra_args[@]+"${extra_args[@]}"} || status=$?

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

  rm -f "$DERIVED_DATA/Build/Products/${SCHEME}_macosx"*.xctestrun \
        "$DERIVED_DATA/Build/Products/${SCHEME}_maccatalyst"*.xctestrun
  run_xcodebuild_build "$tag" "build-mac.log" \
    -workspace "$WORKSPACE" \
    -scheme "$SCHEME" \
    -destination "platform=macOS,variant=Mac Catalyst" \
    -derivedDataPath "$DERIVED_DATA" \
    ${SPM_ARGS[@]+"${SPM_ARGS[@]}"} \
    CODE_SIGNING_ALLOWED=NO || return 1

  local mac_xctestrun
  mac_xctestrun="$(find_xctestrun "macosx" 2>/dev/null || find_xctestrun "maccatalyst")" || return 1

  local status=0
  run_xcodebuild_test "$tag" \
    -xctestrun "$mac_xctestrun" \
    -destination "platform=macOS,variant=Mac Catalyst" \
    "${ONLY_TESTING[@]}" \
    ${extra_args[@]+"${extra_args[@]}"} || status=$?

  if [[ "$RECORD" == "1" ]]; then
    echo "==> Recorded goldens for $tag (xcodebuild exit=$status; expected non-zero in record mode)"
    return 0
  fi
  return "$status"
}

run_ios_all() {
  local status=0
  # Build once with 0 simulators booted, then boot -> test -> delete one simulator at a time
  # to avoid memory pressure and swap thrashing on GitHub Actions macOS VMs.
  build_ios_sim || return 1
  run_sim_platform "iPhone" "$IPHONE_DEVICE" "$IOS_RUNTIME" || status=1
  if [[ "$APP_STORE" == "0" ]]; then
    run_sim_platform "iPhoneDuo" 'SimDeviceType\.iPhone-Duo$' "$DUO_RUNTIME" || status=1
  fi
  run_sim_platform "iPad" "$IPAD_DEVICE" "$IOS_RUNTIME" || status=1
  return "$status"
}

case "$PLATFORM" in
  ios)
    run_ios_all
    ;;
  iphone)
    run_sim_platform "iPhone" "$IPHONE_DEVICE" "$IOS_RUNTIME"
    ;;
  duo)
    run_sim_platform "iPhoneDuo" 'SimDeviceType\.iPhone-Duo$' "$DUO_RUNTIME"
    ;;
  ipad)
    run_sim_platform "iPad" "$IPAD_DEVICE" "$IOS_RUNTIME"
    ;;
  mac)
    run_mac_platform
    ;;
  all)
    overall=0
    run_ios_all || overall=1
    run_mac_platform || overall=1
    exit "$overall"
    ;;
  *)
    echo "Unsupported platform: $PLATFORM (expected all|ios|iphone|duo|ipad|mac)" >&2
    exit 1
    ;;
esac

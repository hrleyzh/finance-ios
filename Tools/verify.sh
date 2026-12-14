#!/bin/bash
# Full local check: format, dead code, backend + publisher tests, audit,
# native tests, Release build and privacy guard. The pre-push hook runs this.
set -euo pipefail
cd "$(dirname "$0")/.."
# A pre-push hook exports these; they would point child git calls at the hook's repo.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE

# Fast JS and policy checks run alongside the native build.
logs=$(mktemp -d)
pids=()
checks=("npm run --silent typecheck" "npm test --silent" "npm run --silent format:check"
  "npm run --silent knip" "npm audit --audit-level=high" "python3 Tools/check_private_files.py")
for i in "${!checks[@]}"; do
  (eval "${checks[$i]}" >"$logs/$i.log" 2>&1 || { echo "FAILED: ${checks[$i]}"; cat "$logs/$i.log"; exit 1; }) &
  pids+=($!)
done

# Simulator: FINANCE_SIMULATOR_ID, else a booted one, else a dedicated device
# that this script boots and shuts down again.
started_sim=""
SIM="${FINANCE_SIMULATOR_ID:-$(xcrun simctl list devices booted -j | python3 -c 'import json,sys; print(next((d["udid"] for ds in json.load(sys.stdin)["devices"].values() for d in ds if d["state"] == "Booted"), ""))')}"
if [ -z "$SIM" ]; then
  SIM=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next((d["udid"] for ds in json.load(sys.stdin)["devices"].values() for d in ds if d["name"] == "Finance Verify"), ""))')
  if [ -z "$SIM" ]; then
    runtime=$(xcrun simctl list runtimes available -j | python3 -c 'import json,sys; print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["platform"] == "iOS" and any(t["name"] == "iPhone 17" for t in r["supportedDeviceTypes"])][-1])')
    SIM=$(xcrun simctl create "Finance Verify" com.apple.CoreSimulator.SimDeviceType.iPhone-17 "$runtime")
  fi
  started_sim="$SIM"
fi
cleanup() {
  [ -n "$started_sim" ] && xcrun simctl shutdown "$started_sim" >/dev/null 2>&1 || true
  rm -rf "$logs"
}
trap cleanup EXIT

xcodegen generate --quiet
xcodebuild test -project Finance.xcodeproj -scheme Finance -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath build CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- -quiet
xcodebuild build -project Finance.xcodeproj -scheme Finance -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO -quiet

status=0
for pid in "${pids[@]}"; do wait "$pid" || status=1; done
exit $status

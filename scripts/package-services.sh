#!/bin/bash
set -euo pipefail
app=$1
bin=$2
identity=$3
bundle_id=$4
sign_nested() {
  local path=$1 id=$2
  shift 2
  if [[ "$identity" == - ]]; then
    codesign --force --sign - --identifier "$id" "$@" "$path"
  else
    codesign --force --sign "$identity" --identifier "$id" --timestamp --options runtime "$@" "$path"
  fi
  codesign --verify --strict "$path"
}
mkdir -p "$app/Contents/Library/Helpers"
updater="$app/Contents/Library/Helpers/ModivUpdater"
cp "$bin/ModivUpdater" "$updater"
sign_nested "$updater" "$bundle_id.updater"
for domain in audio input capture cleaner network runtime; do
  id="$bundle_id.$domain"
  service="$app/Contents/XPCServices/$id.xpc"
  mkdir -p "$service/Contents/MacOS"
  cp "$bin/ModivService" "$service/Contents/MacOS/ModivService"
  python3 - "$service/Contents/Info.plist" "$id" <<'PY'
import plistlib,sys
with open(sys.argv[1], "wb") as f:
    plistlib.dump(dict(CFBundleIdentifier=sys.argv[2], CFBundleExecutable="ModivService",
                       CFBundleName=sys.argv[2], CFBundlePackageType="XPC!", CFBundleVersion="1",
                       LSMinimumSystemVersion="14.0", XPCService=dict(ServiceType="Application",
                       RunLoopType="dispatch_main")),f)
PY
  if [[ "$domain" == runtime ]]; then
    sign_nested "$service" "$id" --entitlements Resources/Runtime.entitlements
  else
    sign_nested "$service" "$id"
  fi
done

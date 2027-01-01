#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0

export RUSTUP_HOME="${RUSTUP_HOME:-$HOME/.rustup}"
export CARGO_HOME="${CARGO_HOME:-$HOME/.cargo}"
export PATH="$CARGO_HOME/bin:/opt/homebrew/bin:$PATH"

config=debug
identity=-
if [[ $# -ne 0 ]]; then
  if [[ $# -ne 2 || $1 != --developer-id || $2 != "Developer ID Application: "* ]]; then
    echo "사용법: bash scripts/build.sh [--developer-id 'Developer ID Application: 이름 (팀 ID)']" >&2
    exit 2
  fi
  config=release
  identity=$2
fi

echo "[1/5] Rust Wasm 런타임 및 modiv.clipboard 플러그인 빌드"
cargo build --locked --manifest-path rust/Cargo.toml --release -p modiv-runtime
cargo build --locked --manifest-path rust/Cargo.toml --release --target wasm32-unknown-unknown -p modiv-clipboard

echo "[2/5] Stage bundled WASM and verify its digest"
mkdir -p .ai/tmp
temp="$(mktemp -d "$PWD/.ai/tmp/modiv.XXXXXX")"
trap 'rm -rf "$temp"' EXIT
bundle_dir="$temp/BundledPlugins"
cp -R Resources/BundledPlugins "$bundle_dir"
wasm_src="rust/target/wasm32-unknown-unknown/release/modiv_clipboard.wasm"
manifest_src="rust/plugins/modiv-clipboard/modiv.manifest.json"
cp "$wasm_src" "$bundle_dir/modiv.clipboard/modiv_clipboard.wasm"
cp "$manifest_src" "$bundle_dir/modiv.clipboard/modiv.manifest.json"
python3 - "$bundle_dir/modiv.clipboard/modiv.manifest.json" "$bundle_dir/modiv.clipboard/modiv_clipboard.wasm" <<'PYCODE'
import hashlib, json, sys
manifest_path, wasm_path = sys.argv[1:]
with open(wasm_path, "rb") as f:
    digest = hashlib.sha256(f.read()).hexdigest()
with open(manifest_path, encoding="utf-8") as f:
    manifest = json.load(f)
manifest["sha256_pin"] = digest
with open(manifest_path, "w", encoding="utf-8") as f:
    json.dump(manifest, f, ensure_ascii=False, indent=2)
    f.write("\n")
with open(manifest_path, encoding="utf-8") as f:
    expected = json.load(f)["sha256_pin"]
with open(wasm_path, "rb") as f:
    actual = hashlib.sha256(f.read()).hexdigest()
if actual != expected:
    raise SystemExit("Staged WASM digest does not match its pin")
PYCODE

echo "[3/5] Swift 빌드 ($config)"
swift build -c "$config" -j 4
binary="$(swift build -c "$config" --show-bin-path)/Modiv"

echo "[4/5] Modiv 앱 번들 조립 및 코드 서명"
app="$temp/Modiv.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/BundledPlugins" "$app/Contents/Library/LaunchAgents" "$temp/Modiv.iconset"

cp "$binary" "$app/Contents/MacOS/Modiv"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp -R "$bundle_dir"/. "$app/Contents/Resources/BundledPlugins/"
if [[ -f catalog/announcements.json ]]; then
  cp catalog/announcements.json "$app/Contents/Resources/announcements.json"
fi
bundle_id="app.ezbuilder.modiv"
if [[ "$identity" == - ]]; then
  bundle_id="app.ezbuilder.modiv.dev"
  plutil -replace CFBundleName -string "Modiv Dev" "$app/Contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "Modiv 개발용" "$app/Contents/Info.plist"
fi
plutil -replace CFBundleIdentifier -string "$bundle_id" "$app/Contents/Info.plist"
if [[ "$identity" != - && -n "${MODIV_UPDATER_TEAM_ID:-}" ]]; then
  [[ "$MODIV_UPDATER_TEAM_ID" =~ ^[A-Z0-9]{10}$ && "$identity" == *"($MODIV_UPDATER_TEAM_ID)" ]] || exit 2
  plutil -replace ModivUpdaterTeamID -string "$MODIV_UPDATER_TEAM_ID" "$app/Contents/Info.plist"
fi
agent="$app/Contents/Library/LaunchAgents/$bundle_id.core.plist"
cp Resources/app.ezbuilder.modiv.core.plist "$agent"
plutil -replace Label -string "$bundle_id.core" "$agent"
plutil -replace AssociatedBundleIdentifiers -json "[\"$bundle_id\"]" "$agent"
plutil -lint "$agent"
[[ "$(plutil -extract AssociatedBundleIdentifiers raw "$agent")" == 1 &&
   "$(plutil -extract AssociatedBundleIdentifiers.0 raw "$agent")" == "$bundle_id" &&
   "$(plutil -extract Label raw "$agent")" == "$bundle_id.core" ]] || {
  echo "Launch agent does not match the packaged app" >&2
  exit 1
}
bash scripts/package-services.sh "$app" "$(dirname "$binary")" "$identity" "$bundle_id"

"$binary" --icon "$temp/Modiv.iconset"
iconutil --convert icns "$temp/Modiv.iconset" -o "$app/Contents/Resources/Modiv.icns"
plutil -lint "$app/Contents/Info.plist"

if [[ "$identity" == - ]]; then
  codesign --force --sign - --entitlements Resources/Modiv.entitlements --identifier app.ezbuilder.modiv.dev "$app"
else
  codesign --force --sign "$identity" --timestamp --options runtime --entitlements Resources/Modiv.entitlements --identifier app.ezbuilder.modiv "$app"
  details="$(codesign --display --verbose=4 "$app" 2>&1)"
  grep -Fxq "Authority=$identity" <<< "$details"
  grep -Eq '^Timestamp=.+$' <<< "$details"
  grep -Eq '^CodeDirectory .*flags=.*runtime' <<< "$details"
fi
codesign --verify --deep --strict --verbose=2 "$app"

echo "[5/5] 스모크 검증 실행"
"$app/Contents/MacOS/Modiv" --smoke

if [[ "$identity" != - ]]; then
  out="$(mktemp -d "$PWD/.ai/tmp/Modiv-install.XXXXXX")"
  mv "$app" "$out/Modiv.app"
  echo "$out/Modiv.app"
  exit 0
fi

if [[ -e Modiv-Dev.app ]]; then
  [[ ! -L Modiv-Dev.app && -f Modiv-Dev.app/Contents/Info.plist && "$(plutil -extract CFBundleIdentifier raw Modiv-Dev.app/Contents/Info.plist)" = app.ezbuilder.modiv.dev ]] || { echo "기존 Modiv-Dev.app 확인 필요" >&2; exit 2; }
  mv Modiv-Dev.app "$temp/previous.app"
fi
mv "$app" Modiv-Dev.app || { if [[ -e "$temp/previous.app" ]]; then mv "$temp/previous.app" Modiv-Dev.app; fi; exit 1; }
echo "$PWD/Modiv-Dev.app"

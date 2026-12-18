#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
DIST_DIR="$ROOT_DIR/dist"
ARCHIVE_PATH="$BUILD_DIR/MacPad.xcarchive"
IPA_PATH="$DIST_DIR/MacPad.ipa"
BUNDLE_ID="${MACPAD_BUNDLE_ID:-com.macpad.app}"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "ERROR: build_ipa.sh must run on macOS with Xcode installed." >&2
  exit 1
fi

for cmd in xcodegen xcodebuild zip unzip python3 codesign; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: Missing required tool '$cmd'." >&2
    exit 1
  fi
done

"$ROOT_DIR/scripts/fetch_stikjit.sh" "${STIKJIT_FETCH_MODE:-auto}"
"$ROOT_DIR/scripts/build_qemu_ios.sh"

pushd "$ROOT_DIR" >/dev/null

echo "[build_ipa] Generating Xcode project via XcodeGen..."
xcodegen generate

rm -rf "$BUILD_DIR" "$DIST_DIR"
mkdir -p "$BUILD_DIR" "$DIST_DIR"

echo "[build_ipa] Archiving MacPad for generic/platform=iOS (unsigned for sideloading)..."
xcodebuild archive \
  -project "$ROOT_DIR/MacPad.xcodeproj" \
  -scheme MacPad \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE_PATH" \
  MACPAD_BUNDLE_ID="$BUNDLE_ID" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  AD_HOC_CODE_SIGNING_ALLOWED=YES

APP_PATH="$ARCHIVE_PATH/Products/Applications/MacPad.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "ERROR: Archive succeeded but MacPad.app not found at $APP_PATH" >&2
  exit 1
fi

if [[ ! -d "$APP_PATH/PlugIns/MacPadJITHelper.appex" ]]; then
  echo "ERROR: Missing MacPadJITHelper.appex inside MacPad.app/PlugIns" >&2
  exit 1
fi

if [[ ! -f "$APP_PATH/Frameworks/StikJIT.framework/StikJIT" ]]; then
  echo "ERROR: Missing StikJIT.framework inside MacPad.app/Frameworks" >&2
  exit 1
fi

if [[ ! -f "$APP_PATH/Frameworks/MacPadQEMU.framework/MacPadQEMU" ]]; then
  echo "ERROR: Missing MacPadQEMU.framework inside MacPad.app/Frameworks" >&2
  exit 1
fi

if [[ ! -f "$APP_PATH/QEMUBios/edk2-x86_64-code.fd" ]]; then
  echo "ERROR: Missing QEMUBios/edk2-x86_64-code.fd inside MacPad.app" >&2
  exit 1
fi

echo "[build_ipa] Packaging $IPA_PATH..."
PAYLOAD_DIR="$BUILD_DIR/Payload"
rm -rf "$PAYLOAD_DIR"
mkdir -p "$PAYLOAD_DIR"
cp -R "$APP_PATH" "$PAYLOAD_DIR/MacPad.app"

echo "[build_ipa] Signing embedded frameworks, helper extension, and app bundle (ad-hoc inside-out)..."
rm -rf "$PAYLOAD_DIR/MacPad.app/Frameworks/MacPadQEMU.framework/_CodeSignature" \
       "$PAYLOAD_DIR/MacPad.app/Frameworks/StikJIT.framework/_CodeSignature" \
       "$PAYLOAD_DIR/MacPad.app/PlugIns/MacPadJITHelper.appex/_CodeSignature" \
       "$PAYLOAD_DIR/MacPad.app/_CodeSignature"

/usr/bin/codesign --force --sign - --timestamp=none \
  "$PAYLOAD_DIR/MacPad.app/Frameworks/MacPadQEMU.framework"
/usr/bin/codesign --force --sign - --timestamp=none \
  "$PAYLOAD_DIR/MacPad.app/Frameworks/StikJIT.framework"
/usr/bin/codesign --force --sign - --timestamp=none \
  --entitlements "$ROOT_DIR/MacPadJITHelper/MacPadJITHelper.entitlements" \
  "$PAYLOAD_DIR/MacPad.app/PlugIns/MacPadJITHelper.appex"
/usr/bin/codesign --force --sign - --timestamp=none \
  --entitlements "$ROOT_DIR/MacPad/Resources/MacPad.entitlements" \
  "$PAYLOAD_DIR/MacPad.app"

/usr/bin/codesign --verify --deep --strict --verbose=2 "$PAYLOAD_DIR/MacPad.app"
/usr/bin/codesign -d --entitlements :- "$PAYLOAD_DIR/MacPad.app" || true

pushd "$BUILD_DIR" >/dev/null
zip -qry "$IPA_PATH" Payload
popd >/dev/null

echo "[build_ipa] Verifying IPA contents..."
IPA_LISTING="$(unzip -l "$IPA_PATH" | grep -E "MacPadJITHelper.appex|StikJIT.framework|MacPadQEMU.framework|edk2-x86_64-code.fd|Info.plist" || true)"
printf '%s\n' "$IPA_LISTING" | sed -n '1,30p'
shasum -a 256 "$IPA_PATH" > "$IPA_PATH.sha256"

echo "[build_ipa] Done: $IPA_PATH"
popd >/dev/null

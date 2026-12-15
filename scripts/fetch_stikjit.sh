#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FRAMEWORKS_DIR="$ROOT_DIR/Frameworks"
OUT_XCFRAMEWORK="$FRAMEWORKS_DIR/StikJIT.xcframework"
MODE="${1:-auto}" # auto | download | build

mkdir -p "$FRAMEWORKS_DIR"

build_from_source() {
  echo "[fetch_stikjit] Building StikJIT.xcframework from source..."
  local tmp_dir
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "$tmp_dir"' RETURN

  git clone --depth 1 --recursive https://github.com/StikDebug/StikJIT.git "$tmp_dir/StikJIT"
  pushd "$tmp_dir/StikJIT" >/dev/null
  if ! command -v xcodegen >/dev/null 2>&1; then
    echo "ERROR: xcodegen is required to build StikJIT from source." >&2
    exit 1
  fi
  xcodegen generate
  xcodebuild archive \
    -project StikJIT.xcodeproj \
    -scheme StikJIT \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$tmp_dir/StikJIT.xcarchive" \
    SKIP_INSTALL=NO \
    BUILD_LIBRARY_FOR_DISTRIBUTION=NO \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO

  rm -rf "$OUT_XCFRAMEWORK"
  xcodebuild -create-xcframework \
    -framework "$tmp_dir/StikJIT.xcarchive/Products/Library/Frameworks/StikJIT.framework" \
    -output "$OUT_XCFRAMEWORK"
  find "$OUT_XCFRAMEWORK" -name '*.swiftinterface' -delete
  popd >/dev/null
  echo "[fetch_stikjit] Built $OUT_XCFRAMEWORK from source."
}

download_release() {
  echo "[fetch_stikjit] Downloading latest StikJIT.xcframework.zip release..."
  local tmp_dir
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "$tmp_dir"' RETURN

  local release_json asset_url
  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    release_json="$(curl -fsSL -H "Authorization: Bearer ${GITHUB_TOKEN}" https://api.github.com/repos/StikDebug/StikJIT/releases/latest)"
  else
    release_json="$(curl -fsSL https://api.github.com/repos/StikDebug/StikJIT/releases/latest)"
  fi
  asset_url="$(printf '%s' "$release_json" | python3 -c '
import json, sys
data = json.load(sys.stdin)
for asset in data.get("assets", []):
    name = asset.get("name", "")
    if "StikJIT.xcframework" in name and name.endswith(".zip"):
        print(asset["browser_download_url"])
        break
')"

  if [[ -z "$asset_url" ]]; then
    echo "[fetch_stikjit] Could not find StikJIT.xcframework.zip in latest release." >&2
    return 1
  fi

  echo "[fetch_stikjit] Fetching $asset_url"
  curl -fSL -o "$tmp_dir/StikJIT.xcframework.zip" "$asset_url"
  unzip -q "$tmp_dir/StikJIT.xcframework.zip" -d "$tmp_dir/unpacked"

  local extracted
  extracted="$(find "$tmp_dir/unpacked" -maxdepth 3 -name 'StikJIT.xcframework' -type d | head -n 1)"
  if [[ -z "$extracted" ]]; then
    echo "[fetch_stikjit] StikJIT.xcframework not found inside archive." >&2
    return 1
  fi

  rm -rf "$OUT_XCFRAMEWORK"
  cp -R "$extracted" "$OUT_XCFRAMEWORK"
  echo "[fetch_stikjit] Installed $OUT_XCFRAMEWORK"
}

if [[ "$MODE" == "build" ]]; then
  build_from_source
elif [[ "$MODE" == "download" ]]; then
  download_release
else
  if [[ -d "$OUT_XCFRAMEWORK" ]]; then
    echo "[fetch_stikjit] Reusing existing $OUT_XCFRAMEWORK"
  else
    download_release || build_from_source
  fi
fi

if [[ ! -d "$OUT_XCFRAMEWORK" ]]; then
  echo "ERROR: Failed to stage $OUT_XCFRAMEWORK" >&2
  exit 1
fi

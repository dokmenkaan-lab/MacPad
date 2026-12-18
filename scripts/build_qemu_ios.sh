#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR_DIR="$ROOT_DIR/Vendor"
SRC_CACHE="$VENDOR_DIR/src"
BUILD_TMP="$VENDOR_DIR/build-qemu-ios"
PREFIX="$VENDOR_DIR/ios-prefix"
OUT_FRAMEWORK="$ROOT_DIR/Frameworks/MacPadQEMU.framework"
OUT_BIOS="$ROOT_DIR/MacPad/Resources/QEMUBios"
FORCE_REBUILD=0

if [[ "${1:-}" == "--force" ]]; then
  FORCE_REBUILD=1
fi

if [[ "$FORCE_REBUILD" -eq 0 && -f "$OUT_FRAMEWORK/MacPadQEMU" && -f "$OUT_BIOS/edk2-x86_64-code.fd" ]]; then
  echo "[build_qemu_ios] Reusing existing $OUT_FRAMEWORK and $OUT_BIOS"
  exit 0
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "ERROR: build_qemu_ios.sh must run on macOS with Xcode iPhoneOS SDK installed." >&2
  exit 1
fi

for cmd in xcrun meson ninja pkg-config python3 curl tar bunzip2 install_name_tool make codesign; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: Missing required tool '$cmd'." >&2
    exit 1
  fi
done

IOS_SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
IOS_CC="$(xcrun --sdk iphoneos --find clang)"
IOS_CXX="$(xcrun --sdk iphoneos --find clang++)"
IOS_AR="$(xcrun --sdk iphoneos --find ar)"
IOS_RANLIB="$(xcrun --sdk iphoneos --find ranlib)"
IOS_STRIP="$(xcrun --sdk iphoneos --find strip)"
IOS_NM="$(xcrun --sdk iphoneos --find nm)"

IOS_ARCH_FLAGS="-arch arm64 -isysroot $IOS_SDK -miphoneos-version-min=17.4"
COMMON_CFLAGS="$IOS_ARCH_FLAGS -O2 -fPIC -I$PREFIX/include"
COMMON_LDFLAGS="$IOS_ARCH_FLAGS -L$PREFIX/lib"

NCPU="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"

mkdir -p "$SRC_CACHE" "$BUILD_TMP" "$PREFIX/lib/pkgconfig" "$PREFIX/include"

# Isolate pkg-config completely from macOS Homebrew host libraries
export PKG_CONFIG_PATH=""
export PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig:$PREFIX/share/pkgconfig"

# Create iOS SDK zlib pkg-config shim
cat > "$PREFIX/lib/pkgconfig/zlib.pc" <<EOF
prefix=$IOS_SDK/usr
libdir=$IOS_SDK/usr/lib
includedir=$IOS_SDK/usr/include

Name: zlib
Description: iOS SDK zlib
Version: 1.2.12
Libs: -lz
Cflags:
EOF

# Write shared Meson cross-file for arm64-apple-ios
CROSS_FILE="$BUILD_TMP/ios-arm64.ini"
write_cross_file() {
  local extra_cflags="${1:-}"
  local extra_ldflags="${2:-}"
  cat > "$CROSS_FILE" <<EOF
[binaries]
c = '$IOS_CC'
cpp = '$IOS_CXX'
objc = '$IOS_CC'
ar = '$IOS_AR'
ranlib = '$IOS_RANLIB'
strip = '$IOS_STRIP'
pkgconfig = 'pkg-config'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-arch', 'arm64', '-isysroot', '$IOS_SDK', '-miphoneos-version-min=17.4', '-O2', '-fPIC', '-I$PREFIX/include'$extra_cflags]
cpp_args = ['-arch', 'arm64', '-isysroot', '$IOS_SDK', '-miphoneos-version-min=17.4', '-O2', '-fPIC', '-I$PREFIX/include'$extra_cflags]
objc_args = ['-arch', 'arm64', '-isysroot', '$IOS_SDK', '-miphoneos-version-min=17.4', '-O2', '-fPIC', '-I$PREFIX/include'$extra_cflags]
c_link_args = ['-arch', 'arm64', '-isysroot', '$IOS_SDK', '-miphoneos-version-min=17.4', '-L$PREFIX/lib'$extra_ldflags]
cpp_link_args = ['-arch', 'arm64', '-isysroot', '$IOS_SDK', '-miphoneos-version-min=17.4', '-L$PREFIX/lib'$extra_ldflags]
objc_link_args = ['-arch', 'arm64', '-isysroot', '$IOS_SDK', '-miphoneos-version-min=17.4', '-L$PREFIX/lib'$extra_ldflags]

[properties]
needs_exe_wrapper = true
growing_stack = false
have_strlcpy = true

[host_machine]
system = 'darwin'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
EOF
}

fetch_tarball() {
  local url="$1"
  local filename="$2"
  local dest="$SRC_CACHE/$filename"
  if [[ ! -s "$dest" ]]; then
    echo "[build_qemu_ios] Downloading $filename..."
    curl -fsSL -o "$dest.tmp" "$url"
    mv "$dest.tmp" "$dest"
  fi
}

# 1. libucontext 1.3.2
if [[ ! -f "$PREFIX/lib/libucontext.a" ]]; then
  echo "[build_qemu_ios] Building libucontext 1.3.2 for arm64 iOS..."
  fetch_tarball "https://github.com/kaniini/libucontext/archive/refs/tags/libucontext-1.3.2.tar.gz" "libucontext-1.3.2.tar.gz"
  rm -rf "$BUILD_TMP/libucontext"
  mkdir -p "$BUILD_TMP/libucontext"
  tar -xzf "$SRC_CACHE/libucontext-1.3.2.tar.gz" -C "$BUILD_TMP/libucontext" --strip-components=1
  make -C "$BUILD_TMP/libucontext" -j"$NCPU" libucontext.a \
    ARCH=aarch64 \
    FREESTANDING=yes \
    EXPORT_UNPREFIXED=no \
    BUILD_POSIX=no \
    CC="$IOS_CC" \
    AR="$IOS_AR" \
    CFLAGS="$IOS_ARCH_FLAGS -O2 -fPIC -DFREESTANDING -Iarch/aarch64/include"
  mkdir -p "$PREFIX/include/libucontext"
  cp "$BUILD_TMP/libucontext/libucontext.a" "$PREFIX/lib/libucontext.a"
  cp "$BUILD_TMP/libucontext/include/libucontext/"*.h "$PREFIX/include/libucontext/"
  cp "$BUILD_TMP/libucontext/arch/aarch64/include/libucontext/bits.h" "$PREFIX/include/libucontext/"
fi

# 2. pixman 0.44.2
if [[ ! -f "$PREFIX/lib/libpixman-1.a" ]]; then
  echo "[build_qemu_ios] Building pixman 0.44.2 for arm64 iOS..."
  fetch_tarball "https://cairographics.org/releases/pixman-0.44.2.tar.gz" "pixman-0.44.2.tar.gz"
  rm -rf "$BUILD_TMP/pixman-src" "$BUILD_TMP/pixman-build"
  mkdir -p "$BUILD_TMP/pixman-src"
  tar -xzf "$SRC_CACHE/pixman-0.44.2.tar.gz" -C "$BUILD_TMP/pixman-src" --strip-components=1
  write_cross_file
  meson setup "$BUILD_TMP/pixman-build" "$BUILD_TMP/pixman-src" \
    --cross-file "$CROSS_FILE" \
    --prefix="$PREFIX" \
    --libdir=lib \
    --buildtype=release \
    --default-library=static \
    -Dtests=disabled \
    -Ddemos=disabled \
    -Dlibpng=disabled \
    -Dgtk=disabled \
    -Dopenmp=disabled \
    -Da64-neon=enabled
  ninja -C "$BUILD_TMP/pixman-build" -j"$NCPU"
  ninja -C "$BUILD_TMP/pixman-build" install
fi

# 3. glib 2.82.4 (downloads internal wraps for pcre2, libffi, proxy-libintl, gvdb)
if [[ ! -f "$PREFIX/lib/libglib-2.0.a" ]]; then
  echo "[build_qemu_ios] Building glib 2.82.4 for arm64 iOS..."
  fetch_tarball "https://download.gnome.org/sources/glib/2.82/glib-2.82.4.tar.xz" "glib-2.82.4.tar.xz"
  rm -rf "$BUILD_TMP/glib-src" "$BUILD_TMP/glib-build"
  mkdir -p "$BUILD_TMP/glib-src"
  tar -xJf "$SRC_CACHE/glib-2.82.4.tar.xz" -C "$BUILD_TMP/glib-src" --strip-components=1
  pushd "$BUILD_TMP/glib-src" >/dev/null
  meson subprojects download || true
  popd >/dev/null
  write_cross_file ", '-D_GNU_SOURCE'"
  meson setup "$BUILD_TMP/glib-build" "$BUILD_TMP/glib-src" \
    --cross-file "$CROSS_FILE" \
    --prefix="$PREFIX" \
    --libdir=lib \
    --buildtype=release \
    --default-library=static \
    -Dtests=false \
    -Dinstalled_tests=false \
    -Dglib_debug=disabled \
    -Dman-pages=disabled \
    -Ddtrace=disabled \
    -Dsystemtap=disabled \
    -Dsysprof=disabled \
    -Dlibmount=disabled \
    -Dlibelf=disabled \
    -Dselinux=disabled \
    -Dxattr=false \
    -Dintrospection=disabled \
    -Dnls=disabled \
    -Dforce_posix_threads=true \
    -Dpcre2:test=false \
    -Dpcre2:grep=false
  ninja -C "$BUILD_TMP/glib-build" -j"$NCPU"
  ninja -C "$BUILD_TMP/glib-build" install
fi

# 4. libslirp 4.9.1
if [[ ! -f "$PREFIX/lib/libslirp.a" ]]; then
  echo "[build_qemu_ios] Building libslirp 4.9.1 for arm64 iOS..."
  fetch_tarball "https://gitlab.freedesktop.org/slirp/libslirp/-/archive/v4.9.1/libslirp-v4.9.1.tar.gz" "libslirp-4.9.1.tar.gz"
  rm -rf "$BUILD_TMP/slirp-src" "$BUILD_TMP/slirp-build"
  mkdir -p "$BUILD_TMP/slirp-src"
  tar -xzf "$SRC_CACHE/libslirp-4.9.1.tar.gz" -C "$BUILD_TMP/slirp-src" --strip-components=1
  write_cross_file
  meson setup "$BUILD_TMP/slirp-build" "$BUILD_TMP/slirp-src" \
    --cross-file "$CROSS_FILE" \
    --prefix="$PREFIX" \
    --libdir=lib \
    --buildtype=release \
    --default-library=static
  ninja -C "$BUILD_TMP/slirp-build" -j"$NCPU"
  ninja -C "$BUILD_TMP/slirp-build" install
fi

# 5. Upstream QEMU 9.2.2 (x86_64-softmmu -> libmacpad-qemu-system-x86_64.dylib)
echo "[build_qemu_ios] Preparing upstream QEMU 9.2.2 for arm64 iOS..."
fetch_tarball "https://download.qemu.org/qemu-9.2.2.tar.xz" "qemu-9.2.2.tar.xz"
QEMU_SRC="$BUILD_TMP/qemu-9.2.2"
QEMU_BUILD="$BUILD_TMP/qemu-build"
rm -rf "$QEMU_SRC" "$QEMU_BUILD"
mkdir -p "$QEMU_SRC" "$QEMU_BUILD"
tar -xJf "$SRC_CACHE/qemu-9.2.2.tar.xz" -C "$QEMU_SRC" --strip-components=1

python3 "$ROOT_DIR/scripts/patch_qemu_ios.py" "$QEMU_SRC"

pushd "$QEMU_BUILD" >/dev/null
AR="$IOS_AR" \
RANLIB="$IOS_RANLIB" \
NM="$IOS_NM" \
STRIP="$IOS_STRIP" \
PKG_CONFIG="pkg-config" \
"$QEMU_SRC/configure" \
  --cross-prefix="" \
  --cpu=aarch64 \
  --cc="$IOS_CC" \
  --cxx="$IOS_CXX" \
  --objcc="$IOS_CC" \
  --host-cc="/usr/bin/clang" \
  --extra-cflags="$COMMON_CFLAGS" \
  --extra-ldflags="$COMMON_LDFLAGS -lucontext -lz -liconv -framework CoreFoundation -framework Foundation" \
  --target-list=x86_64-softmmu \
  --without-default-features \
  --enable-tcg \
  --enable-pixman \
  --enable-slirp \
  --enable-vnc \
  --disable-iconv \
  --disable-cocoa \
  --disable-coreaudio \
  --disable-hvf \
  --disable-vmnet \
  --disable-pie \
  --disable-rust \
  --disable-tools \
  --disable-docs \
  --disable-werror \
  --disable-qom-cast-debug \
  --disable-plugins \
  -Dcoroutine_backend=ucontext \
  -Daudio_drv_list=[]

ninja -j"$NCPU" libmacpad-qemu-system-x86_64.dylib
popd >/dev/null

DYLIB_PATH="$(find "$QEMU_BUILD" -maxdepth 2 -name 'libmacpad-qemu-system-x86_64.dylib' | head -n 1)"
if [[ -z "$DYLIB_PATH" || ! -f "$DYLIB_PATH" ]]; then
  echo "ERROR: Expected libmacpad-qemu-system-x86_64.dylib was not produced." >&2
  exit 1
fi

echo "[build_qemu_ios] Verifying MacPadQEMU exported symbols..."
EXPORTED_SYMS="$("$IOS_NM" -gU "$DYLIB_PATH")"
for sym in _macpad_qemu_run _macpad_qemu_set_jit_acquire_fn; do
  if ! grep -Fq "$sym" <<< "$EXPORTED_SYMS"; then
    echo "ERROR: $sym symbol missing from $DYLIB_PATH" >&2
    exit 1
  fi
done

rm -rf "$OUT_FRAMEWORK"
mkdir -p "$OUT_FRAMEWORK"
cp "$DYLIB_PATH" "$OUT_FRAMEWORK/MacPadQEMU"
"$IOS_STRIP" -x "$OUT_FRAMEWORK/MacPadQEMU" || true
install_name_tool -id "@rpath/MacPadQEMU.framework/MacPadQEMU" "$OUT_FRAMEWORK/MacPadQEMU"

cat > "$OUT_FRAMEWORK/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>MacPadQEMU</string>
	<key>CFBundleIdentifier</key>
	<string>com.macpad.qemu</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>MacPadQEMU</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>9.2.2</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>MinimumOSVersion</key>
	<string>17.4</string>
	<key>DTPlatformName</key>
	<string>iphoneos</string>
	<key>UIDeviceFamily</key>
	<array>
		<integer>2</integer>
	</array>
	<key>UIRequiredDeviceCapabilities</key>
	<array>
		<string>arm64</string>
	</array>
	<key>CFBundleSupportedPlatforms</key>
	<array>
		<string>iPhoneOS</string>
	</array>
</dict>
</plist>
EOF

/usr/bin/codesign --force --sign - --timestamp=none "$OUT_FRAMEWORK"

echo "[build_qemu_ios] Staging upstream QEMU x86_64 firmware and keymaps into $OUT_BIOS..."
rm -rf "$OUT_BIOS"
mkdir -p "$OUT_BIOS/keymaps"

for bz in edk2-x86_64-code.fd.bz2 edk2-i386-vars.fd.bz2; do
  if [[ -f "$QEMU_SRC/pc-bios/$bz" ]]; then
    bunzip2 -c "$QEMU_SRC/pc-bios/$bz" > "$OUT_BIOS/${bz%.bz2}"
  else
    echo "ERROR: Missing firmware blob $QEMU_SRC/pc-bios/$bz" >&2
    exit 1
  fi
done

for bin in vgabios-vmware.bin vgabios-stdvga.bin efi-vmxnet3.rom efi-e1000.rom efi-e1000e.rom bios-256k.bin kvmvapic.bin; do
  if [[ -f "$QEMU_SRC/pc-bios/$bin" ]]; then
    cp "$QEMU_SRC/pc-bios/$bin" "$OUT_BIOS/$bin"
  fi
done

for km in en-us common modifiers; do
  if [[ -f "$QEMU_SRC/pc-bios/keymaps/$km" ]]; then
    cp "$QEMU_SRC/pc-bios/keymaps/$km" "$OUT_BIOS/keymaps/$km"
  fi
done

echo "[build_qemu_ios] Done: $OUT_FRAMEWORK and $OUT_BIOS ready."

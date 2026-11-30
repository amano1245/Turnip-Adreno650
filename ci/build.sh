#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${WORKDIR:-$ROOT/work}"
OUT="${OUT_DIR:-$ROOT/out}"
NDK_VERSION="${NDK_VERSION:-r28c}"
ANDROID_API="${ANDROID_API:-33}"
MESA_REF="${MESA_REF:-main}"
MESA_REPO="https://gitlab.freedesktop.org/mesa/mesa.git"
VARIANT="POCO-F3-Adreno650-Upstream"
NDK_DIR="$WORK/android-ndk-$NDK_VERSION"
NDK_BIN="$NDK_DIR/toolchains/llvm/prebuilt/linux-x86_64/bin"
MESA_DIR="$WORK/mesa"
INSTALL="$WORK/install"

log() { printf '\n==> %s\n' "$*"; }
die() { echo "ERROR: $*" >&2; exit 1; }
trap 'rc=$?; echo "::error::Build failed at line $LINENO (exit $rc)"; exit "$rc"' ERR

for cmd in git curl unzip zip meson ninja python3 flex bison glslangValidator pkg-config sha256sum; do
    command -v "$cmd" >/dev/null 2>&1 || die "Missing dependency: $cmd"
done
python3 -c 'import mako, yaml, packaging' || die "Missing Python modules (mako, pyyaml, packaging)"

mkdir -p "$WORK" "$OUT"
WORK="$(cd "$WORK" && pwd)"
OUT="$(cd "$OUT" && pwd)"

if [[ ! -d "$NDK_DIR" ]]; then
    log "Downloading Android NDK $NDK_VERSION"
    curl -fL --retry 3 "https://dl.google.com/android/repository/android-ndk-$NDK_VERSION-linux.zip" -o "$WORK/ndk.zip"
    unzip -q "$WORK/ndk.zip" -d "$WORK"
    rm -f "$WORK/ndk.zip"
fi
[[ -x "$NDK_BIN/llvm-readelf" ]] || die "NDK toolchain missing: $NDK_BIN"

[[ -x "$NDK_BIN/aarch64-linux-android$ANDROID_API-clang" ]] || die "NDK $NDK_VERSION has no Android API $ANDROID_API compiler"

log "Fetching upstream Mesa ($MESA_REF)"
rm -rf "$MESA_DIR"
git init -q "$MESA_DIR"
git -C "$MESA_DIR" remote add origin "$MESA_REPO"
git -C "$MESA_DIR" fetch --depth=1 origin "$MESA_REF"
git -C "$MESA_DIR" -c advice.detachedHead=false checkout -q FETCH_HEAD
MESA_COMMIT="$(git -C "$MESA_DIR" rev-parse HEAD)"
MESA_SHORT="${MESA_COMMIT:0:12}"
MESA_VERSION="$(tr -d '[:space:]' < "$MESA_DIR/VERSION")"
log "Mesa $MESA_VERSION ($MESA_COMMIT)"

cat > "$WORK/android-aarch64.txt" <<CROSS
[binaries]
ar = '$NDK_BIN/llvm-ar'
c = ['$NDK_BIN/aarch64-linux-android$ANDROID_API-clang']
cpp = ['$NDK_BIN/aarch64-linux-android$ANDROID_API-clang++', '-fno-exceptions', '-fno-unwind-tables', '-fno-asynchronous-unwind-tables', '--start-no-unused-arguments', '-static-libstdc++', '--end-no-unused-arguments']
c_ld = '$NDK_BIN/ld.lld'
cpp_ld = '$NDK_BIN/ld.lld'
strip = '$NDK_BIN/llvm-strip'

[host_machine]
system = 'android'
cpu_family = 'aarch64'
cpu = 'armv8'
endian = 'little'
CROSS

cat > "$WORK/native.txt" <<'NATIVE'
[binaries]
c = ['cc']
cpp = ['c++']

[build_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
NATIVE

rm -rf "$MESA_DIR/build" "$INSTALL"
log "Configuring Mesa for Android ARM64 / KGSL / Vulkan Freedreno"
meson setup "$MESA_DIR/build" "$MESA_DIR" \
    --cross-file "$WORK/android-aarch64.txt" \
    --native-file "$WORK/native.txt" \
    --prefix "$INSTALL" \
    --libdir lib \
    -Dbuildtype=release \
    -Dstrip=true \
    -Dplatforms=android \
    -Dplatform-sdk-version="$ANDROID_API" \
    -Dandroid-stub=true \
    -Dandroid-libbacktrace=disabled \
    -Degl=disabled \
    -Dgallium-drivers= \
    -Dvideo-codecs= \
    -Dvulkan-drivers=freedreno \
    -Dvulkan-beta=true \
    -Dfreedreno-kmds=kgsl

log "Compiling Turnip"
ninja -C "$MESA_DIR/build"
ninja -C "$MESA_DIR/build" install

LIB="$INSTALL/lib/libvulkan_freedreno.so"
[[ -s "$LIB" ]] || die "libvulkan_freedreno.so not produced"

log "Validating ELF architecture and Vulkan ICD entry points"
"$NDK_BIN/llvm-readelf" -h "$LIB" | grep -q 'AArch64' || die "ELF is not AArch64"
SYMS="$("$NDK_BIN/llvm-readelf" --dyn-syms --wide "$LIB")"
echo "$SYMS" | grep -E ' HMI$| vk_icd| vkGetInstanceProcAddr| vkCreateInstance' || true
# Android's Vulkan HAL discovers this module through HMI (HAL_MODULE_INFO_SYM),
# not through the desktop/Linux vk_icd* exports.
grep -Eq '[[:space:]]HMIif "$NDK_BIN/llvm-readelf" --version-info "$LIB" 2>/dev/null | grep -q 'GLIBC_'; then
    die "Unexpected glibc symbol version in Android driver"
fi

mkdir -p "$OUT/package"
rm -rf "$OUT/package"/*
cp "$LIB" "$OUT/package/"
python3 - "$OUT/package/meta.json" "$MESA_VERSION" "$MESA_SHORT" "$ANDROID_API" <<'PY'
import json, sys
path, version, commit, api = sys.argv[1:]
meta = {
    "schemaVersion": 1,
    "name": "PkmF3 Turnip Upstream",
    "description": f"Unpatched upstream Mesa Turnip for POCO F3 Adreno 650; Mesa {version}, commit {commit}; Android API {api}; KGSL",
    "author": "amano1245",
    "packageVersion": "1",
    "vendor": "Mesa",
    "driverVersion": f"Mesa {version}-{commit}",
    "minApi": int(api),
    "libraryName": "libvulkan_freedreno.so"
}
with open(path, "w", encoding="utf-8") as f:
    json.dump(meta, f, indent=2)
    f.write("\n")
PY

ZIP="$OUT/Turnip-POCO-F3-Adreno650-Mesa-$MESA_VERSION-$MESA_SHORT.zip"
rm -f "$ZIP"
(cd "$OUT/package" && zip -9 -X "$ZIP" libvulkan_freedreno.so meta.json)
unzip -tq "$ZIP"
sha256sum "$ZIP" | tee "$ZIP.sha256"
{
    echo "Mesa repository: $MESA_REPO"
    echo "Mesa ref: $MESA_REF"
    echo "Mesa version: $MESA_VERSION"
    echo "Mesa commit: $MESA_COMMIT"
    echo "Android NDK: $NDK_VERSION"
    echo "Android API target/minApi: $ANDROID_API"
    echo "Target: aarch64-linux-android / KGSL / freedreno"
    echo "GPU target device: POCO F3 / Adreno 650"
    echo "Patches: none (upstream baseline)"
    echo "ELF: AArch64"
    echo "ICD entry points: verified"
} > "$OUT/build-info.txt"
log "BUILD COMPLETE: $ZIP"
 <<< "$SYMS" || die "Missing Android Vulkan HAL module symbol HMI"
if "$NDK_BIN/llvm-readelf" --version-info "$LIB" 2>/dev/null | grep -q 'GLIBC_'; then
    die "Unexpected glibc symbol version in Android driver"
fi

mkdir -p "$OUT/package"
rm -rf "$OUT/package"/*
cp "$LIB" "$OUT/package/"
python3 - "$OUT/package/meta.json" "$MESA_VERSION" "$MESA_SHORT" "$ANDROID_API" <<'PY'
import json, sys
path, version, commit, api = sys.argv[1:]
meta = {
    "schemaVersion": 1,
    "name": "PkmF3 Turnip Upstream",
    "description": f"Unpatched upstream Mesa Turnip for POCO F3 Adreno 650; Mesa {version}, commit {commit}; Android API {api}; KGSL",
    "author": "amano1245",
    "packageVersion": "1",
    "vendor": "Mesa",
    "driverVersion": f"Mesa {version}-{commit}",
    "minApi": int(api),
    "libraryName": "libvulkan_freedreno.so"
}
with open(path, "w", encoding="utf-8") as f:
    json.dump(meta, f, indent=2)
    f.write("\n")
PY

ZIP="$OUT/Turnip-POCO-F3-Adreno650-Mesa-$MESA_VERSION-$MESA_SHORT.zip"
rm -f "$ZIP"
(cd "$OUT/package" && zip -9 -X "$ZIP" libvulkan_freedreno.so meta.json)
unzip -tq "$ZIP"
sha256sum "$ZIP" | tee "$ZIP.sha256"
{
    echo "Mesa repository: $MESA_REPO"
    echo "Mesa ref: $MESA_REF"
    echo "Mesa version: $MESA_VERSION"
    echo "Mesa commit: $MESA_COMMIT"
    echo "Android NDK: $NDK_VERSION"
    echo "Android API target/minApi: $ANDROID_API"
    echo "Target: aarch64-linux-android / KGSL / freedreno"
    echo "GPU target device: POCO F3 / Adreno 650"
    echo "Patches: none (upstream baseline)"
    echo "ELF: AArch64"
    echo "ICD entry points: verified"
} > "$OUT/build-info.txt"
log "BUILD COMPLETE: $ZIP"

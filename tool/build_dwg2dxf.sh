#!/usr/bin/env bash
# GNU LibreDWG dwg2dxf aracını Android arm64 için derler ve APK'ya
# girecek yere (jniLibs/arm64-v8a/libdwg2dxf.so) koyar.
# CI'da çalışır (.github/workflows/apk.yml); sonuç önbelleğe alınır.
set -euo pipefail

VER="${LIBREDWG_VERSION:-0.15}"
NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_LATEST_HOME:-}}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/android/app/src/main/jniLibs/arm64-v8a"
WORK="${RUNNER_TEMP:-/tmp}/libredwg"

if [ -z "$NDK" ] || [ ! -d "$NDK" ]; then
  echo "Android NDK bulunamadı (ANDROID_NDK_HOME)." >&2
  exit 1
fi

rm -rf "$WORK"
git clone --quiet --depth 1 --branch "$VER" https://github.com/LibreDWG/libredwg "$WORK/src"

cmake -S "$WORK/src" -B "$WORK/build" \
  -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a \
  -DANDROID_PLATFORM=android-28 \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=OFF \
  -DDISABLE_WERROR=ON \
  -DENABLE_LTO=OFF \
  -DLIBREDWG_DISABLE_JSON=ON

cmake --build "$WORK/build" --target dwg2dxf -j "$(nproc)"

mkdir -p "$OUT"
"$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip" -o "$OUT/libdwg2dxf.so" "$WORK/build/dwg2dxf"
chmod 755 "$OUT/libdwg2dxf.so"
file "$OUT/libdwg2dxf.so" || true
ls -la "$OUT"

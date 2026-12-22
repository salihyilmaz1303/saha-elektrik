#!/usr/bin/env bash
# GNU LibreDWG ile iki aracı Android arm64 için derler ve APK'ya girecek
# yere (jniLibs/arm64-v8a/) koyar:
#   libsahadwg.so  DWG'yi doğrudan okur (tool/dwg/sahadwg.c), asıl yol
#   libdwg2dxf.so  DWG → DXF çevirici, eski (R12 ve öncesi) DWG'ler için yedek
#   libsahadwgw.so Haritayı DWG (AutoCAD 2000/AC1015) yazar (tool/dwg/sahadwgw.c)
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

# Doğrudan okuyucuyu LibreDWG ağacına ekle.
cp "$ROOT/tool/dwg/sahadwg.c" "$WORK/src/programs/sahadwg.c"
cp "$ROOT/tool/dwg/sahadwgw.c" "$WORK/src/programs/sahadwgw.c"
cat >> "$WORK/src/CMakeLists.txt" <<'CMAKE'

# Saha Elektrik: doğrudan DWG okuyucu
add_executable(sahadwg programs/sahadwg.c)
target_include_directories(sahadwg PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src ${CMAKE_CURRENT_BINARY_DIR}/src)
target_link_libraries(sahadwg ${redwg} m)

# Saha Elektrik: DWG yazıcı
add_executable(sahadwgw programs/sahadwgw.c)
target_include_directories(sahadwgw PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src ${CMAKE_CURRENT_BINARY_DIR}/src)
target_link_libraries(sahadwgw ${redwg} m)
CMAKE

cmake -S "$WORK/src" -B "$WORK/build" \
  -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a \
  -DANDROID_PLATFORM=android-28 \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=OFF \
  -DDISABLE_WERROR=ON \
  -DENABLE_LTO=OFF \
  -DLIBREDWG_DISABLE_JSON=ON

cmake --build "$WORK/build" --target dwg2dxf sahadwg sahadwgw -j "$(nproc)"

mkdir -p "$OUT"
STRIP="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip"
"$STRIP" -o "$OUT/libdwg2dxf.so" "$WORK/build/dwg2dxf"
"$STRIP" -o "$OUT/libsahadwg.so" "$WORK/build/sahadwg"
"$STRIP" -o "$OUT/libsahadwgw.so" "$WORK/build/sahadwgw"
chmod 755 "$OUT/libdwg2dxf.so" "$OUT/libsahadwg.so" "$OUT/libsahadwgw.so"
file "$OUT/libdwg2dxf.so" "$OUT/libsahadwg.so" "$OUT/libsahadwgw.so" || true
ls -la "$OUT"

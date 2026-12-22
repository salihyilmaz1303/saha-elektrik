#!/usr/bin/env bash
# Haritayı DWG olarak kaydeden yazıcıyı (tool/dwg/sahadwgx, ACadSharp) Android
# arm64 için NativeAOT ile derler: .NET çalışma ortamı gerekmeyen tek dosya,
# APK'ya jniLibs/arm64-v8a/libsahadwgx.so olarak girer, Process ile çalışır.
#
# Gerekenler: .NET 8 SDK, Android NDK (ANDROID_NDK_HOME).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_LATEST_HOME:-}}"
if [ -z "$NDK" ] || [ ! -d "$NDK" ]; then
  echo "Android NDK bulunamadı (ANDROID_NDK_HOME)." >&2
  exit 1
fi
LLVM="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
export PATH="$LLVM/bin:$PATH"
OUT="$ROOT/android/app/src/main/jniLibs/arm64-v8a"
PUB="$(mktemp -d)"

dotnet publish "$ROOT/tool/dwg/sahadwgx/sahadwgx.csproj" \
  -c Release -r linux-bionic-arm64 -o "$PUB" \
  -p:PublishAot=true \
  -p:DisableUnsupportedError=true \
  -p:PublishAotUsingRuntimePack=true \
  -p:CppCompilerAndLinker=clang \
  -p:ObjCopyName=llvm-objcopy \
  -p:SysRoot="$LLVM/sysroot"

mkdir -p "$OUT"
"$LLVM/bin/llvm-strip" -o "$OUT/libsahadwgx.so" "$PUB/sahadwgx"
chmod 755 "$OUT/libsahadwgx.so"
file "$OUT/libsahadwgx.so" || true
ls -la "$OUT/libsahadwgx.so"

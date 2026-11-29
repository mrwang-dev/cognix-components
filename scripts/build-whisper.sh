#!/usr/bin/env bash
# 构建 macOS 版 whisper.cpp（静态链接 + Metal），打包为 Cognix 组件下载用的 zip。
#
# 用法：build-whisper.sh <arm64|x86_64> <输出目录>
# 产物：<输出目录>/whisper-<版本>-macos-<架构>.zip，内含 whisper-cli、whisper-server、whisper-vad-speech-segments
#
# - 版本与 Windows 端一致（components.rs 里的 b5907）
# - 静态链接、Metal 着色器嵌入可执行文件：解压即可运行，不依赖动态库
# - GGML_NATIVE=OFF：不按构建机的 CPU 优化，避免在较旧的 Mac 上崩溃
set -euo pipefail

ARCH="${1:?架构：arm64 或 x86_64}"
OUT="$(mkdir -p "${2:?输出目录}" && cd "$2" && pwd)"
WHISPER_REF="b5907"
MIN_MACOS="11.0"
WORK="${RUNNER_TEMP:-/tmp}/whisper-build-$ARCH"

rm -rf "$WORK" && mkdir -p "$WORK"
git clone --depth 1 --branch "$WHISPER_REF" https://github.com/ggml-org/whisper.cpp.git "$WORK/src"

cmake -S "$WORK/src" -B "$WORK/build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_MACOS" \
  -DBUILD_SHARED_LIBS=OFF \
  -DGGML_NATIVE=OFF \
  -DGGML_METAL=ON \
  -DGGML_METAL_EMBED_LIBRARY=ON \
  -DWHISPER_BUILD_TESTS=OFF \
  -DWHISPER_BUILD_EXAMPLES=ON \
  -DWHISPER_SDL2=OFF
cmake --build "$WORK/build" --config Release -j "$(sysctl -n hw.ncpu)" \
  --target whisper-cli whisper-server whisper-vad-speech-segments

PKG="$WORK/pkg/whisper-macos-$ARCH"
mkdir -p "$PKG"
for bin in whisper-cli whisper-server whisper-vad-speech-segments; do
  cp "$WORK/build/bin/$bin" "$PKG/"
done
cp "$WORK/src/LICENSE" "$PKG/LICENSE-whisper.cpp.txt"

# 校验：架构正确、只依赖系统库、能运行
for bin in whisper-cli whisper-server whisper-vad-speech-segments; do
  lipo -archs "$PKG/$bin" | grep -qx "$ARCH" || { echo "$bin 架构不是 $ARCH"; exit 1; }
  if otool -L "$PKG/$bin" | tail -n +2 | grep -vE '^\s*(/usr/lib/|/System/Library/)'; then
    echo "$bin 依赖了非系统动态库"; exit 1
  fi
done
if [ "$(uname -m)" = "$ARCH" ]; then
  "$PKG/whisper-cli" --help >/dev/null
fi

NAME="whisper-$WHISPER_REF-macos-$ARCH.zip"
(cd "$WORK/pkg" && zip -9 -r "$OUT/$NAME" "whisper-macos-$ARCH")
echo "已生成 $OUT/$NAME"

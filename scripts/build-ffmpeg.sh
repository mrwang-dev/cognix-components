#!/usr/bin/env bash
# 构建 macOS 版 FFmpeg（LGPL、动态库），打包为 Cognix 组件下载用的 zip。
#
# 用法：build-ffmpeg.sh <arm64|x86_64> <输出目录>
# 产物：<输出目录>/ffmpeg-<版本>-macos-<架构>.zip，内含 ffmpeg、ffprobe 与 libav*.dylib
#
# 与 Windows 端（BtbN 的 lgpl-shared 构建）保持一致：
# - 不启用 GPL / nonfree：没有 libx264，成片编码用系统自带的 VideoToolbox（h264_videotoolbox）
# - FFmpeg 自身为动态库，满足 LGPL "用户可替换库"的要求；install name 用 @loader_path，解压到任意目录都能运行
# - 文字层需要 libass：freetype、fribidi、harfbuzz、libass 从源码静态编译进 libavfilter，
#   字体由 macOS 的 CoreText 提供（不需要 fontconfig）
# - 依赖都按固定版本标签拉取源码；最低系统版本 11.0
set -euo pipefail

ARCH="${1:?架构：arm64 或 x86_64}"
OUT="$(mkdir -p "${2:?输出目录}" && cd "$2" && pwd)"
FFMPEG_TAG="n8.1.3"
FREETYPE_TAG="VER-2-13-3"
FRIBIDI_TAG="v1.0.16"
HARFBUZZ_TAG="10.1.0"
LIBASS_TAG="0.17.3"
MIN_MACOS="11.0"

WORK="${RUNNER_TEMP:-/tmp}/ffmpeg-build-$ARCH"
DEPS="$WORK/deps"        # 静态依赖的安装前缀
PREFIX="$WORK/ffmpeg"    # FFmpeg 安装前缀
rm -rf "$WORK" && mkdir -p "$WORK/src" "$DEPS" "$PREFIX"

export MACOSX_DEPLOYMENT_TARGET="$MIN_MACOS"
export CFLAGS="-arch $ARCH -mmacosx-version-min=$MIN_MACOS -O2 -fPIC"
export CXXFLAGS="$CFLAGS"
export LDFLAGS="-arch $ARCH -mmacosx-version-min=$MIN_MACOS"
export PKG_CONFIG_PATH="$DEPS/lib/pkgconfig"
# 只用自己编译的依赖，避免链接到 Homebrew 的动态库
export PKG_CONFIG_LIBDIR="$DEPS/lib/pkgconfig"
JOBS="$(sysctl -n hw.ncpu)"

fetch() { git clone --depth 1 --branch "$2" "$1" "$WORK/src/$3"; }

# meson 交叉信息：在 Apple 芯片的机器上构建 x86_64（或反之）时需要
MESON_CROSS=()
if [ "$(uname -m)" != "$ARCH" ]; then
  CPU_FAMILY=$([ "$ARCH" = "arm64" ] && echo aarch64 || echo x86_64)
  cat > "$WORK/cross.ini" <<EOF
[binaries]
c = ['clang', '-arch', '$ARCH']
cpp = ['clang++', '-arch', '$ARCH']
ar = 'ar'
strip = 'strip'
pkg-config = 'pkg-config'
[host_machine]
system = 'darwin'
cpu_family = '$CPU_FAMILY'
cpu = '$ARCH'
endian = 'little'
EOF
  MESON_CROSS=(--cross-file "$WORK/cross.ini")
fi
meson_build() { # <源码目录名> <meson 参数...>
  local name="$1"; shift
  # bash 3.2 在 set -u 下展开空数组会报 unbound variable，用 ${arr[@]+...} 兜底
  meson setup "$WORK/src/$name/build" "$WORK/src/$name" ${MESON_CROSS[@]+"${MESON_CROSS[@]}"} \
    --prefix="$DEPS" --libdir=lib --buildtype=release --default-library=static "$@"
  ninja -C "$WORK/src/$name/build" install
}

# ── freetype ──
fetch https://github.com/freetype/freetype.git "$FREETYPE_TAG" freetype
meson_build freetype -Dharfbuzz=disabled -Dpng=disabled -Dbzip2=disabled -Dbrotli=disabled -Dzlib=disabled -Dtests=disabled

# ── fribidi ──
fetch https://github.com/fribidi/fribidi.git "$FRIBIDI_TAG" fribidi
meson_build fribidi -Ddocs=false -Dtests=false -Dbin=false

# ── harfbuzz（只要 freetype 后端）──
fetch https://github.com/harfbuzz/harfbuzz.git "$HARFBUZZ_TAG" harfbuzz
meson_build harfbuzz -Dfreetype=enabled -Dglib=disabled -Dgobject=disabled -Dcairo=disabled -Dicu=disabled \
  -Dchafa=disabled -Dcoretext=disabled -Dtests=disabled -Ddocs=disabled -Dutilities=disabled -Dintrospection=disabled

# ── libass（CoreText 字体，关闭 fontconfig）──
fetch https://github.com/libass/libass.git "$LIBASS_TAG" libass
(
  cd "$WORK/src/libass"
  ./autogen.sh
  HOST=$([ "$ARCH" = "arm64" ] && echo aarch64-apple-darwin || echo x86_64-apple-darwin)
  ./configure --host="$HOST" --prefix="$DEPS" --enable-static --disable-shared --with-pic \
    --disable-fontconfig --disable-libunibreak --disable-asm --disable-require-system-font-provider
  make -j "$JOBS" install
)

# ── FFmpeg ──
fetch https://github.com/FFmpeg/FFmpeg.git "$FFMPEG_TAG" ffmpeg
(
  cd "$WORK/src/ffmpeg"
  CROSS=()
  if [ "$(uname -m)" != "$ARCH" ]; then
    CROSS=(--enable-cross-compile --arch="$ARCH" --target-os=darwin)
  fi
  # libiconv 在 macOS 上位于 /usr/lib，configure 探测到 -liconv 但不会自动带进共享库链接，需显式加入
  ./configure ${CROSS[@]+"${CROSS[@]}"} \
    --prefix="$PREFIX" \
    --cc="clang -arch $ARCH" --cxx="clang++ -arch $ARCH" \
    --extra-cflags="-mmacosx-version-min=$MIN_MACOS" \
    --extra-ldflags="-mmacosx-version-min=$MIN_MACOS" \
    --extra-libs="-lc++ -liconv" \
    --pkg-config-flags="--static" \
    --enable-shared --disable-static \
    --install-name-dir='@loader_path' \
    --disable-gpl --disable-nonfree \
    --disable-doc --disable-debug --disable-ffplay \
    --disable-autodetect \
    --enable-videotoolbox --enable-audiotoolbox \
    --enable-libass --enable-libfreetype --enable-libfribidi --enable-libharfbuzz \
    --enable-zlib --enable-bzlib --enable-iconv
  make -j "$JOBS"
  make install
)

PKG="$WORK/pkg/ffmpeg-macos-$ARCH"
mkdir -p "$PKG"
cp "$PREFIX/bin/ffmpeg" "$PREFIX/bin/ffprobe" "$PKG/"
# 只复制可执行文件实际引用的版本化动态库（真实文件，不带符号链接）
for lib in $(otool -L "$PKG/ffmpeg" "$PKG/ffprobe" | awk '/@loader_path\//{print $1}' | sed 's|@loader_path/||' | sort -u); do
  cp "$PREFIX/lib/$lib" "$PKG/$lib"
done
# 动态库之间的互相引用也要齐全
for lib in "$PKG"/*.dylib; do
  for dep in $(otool -L "$lib" | awk '/@loader_path\//{print $1}' | sed 's|@loader_path/||'); do
    [ -f "$PKG/$dep" ] || cp "$PREFIX/lib/$dep" "$PKG/$dep"
  done
done
cp "$WORK/src/ffmpeg/COPYING.LGPLv2.1" "$PKG/LICENSE-ffmpeg-LGPL.txt"

# 校验：LGPL、架构正确、不依赖构建机上的路径、带 libass 与 VideoToolbox
for f in "$PKG"/ffmpeg "$PKG"/ffprobe "$PKG"/*.dylib; do
  lipo -archs "$f" | grep -qx "$ARCH" || { echo "$f 架构不是 $ARCH"; exit 1; }
  if otool -L "$f" | tail -n +2 | grep -vE '^\s*(/usr/lib/|/System/Library/|@loader_path/)'; then
    echo "$f 依赖了构建机上的库"; exit 1
  fi
done
if [ "$(uname -m)" = "$ARCH" ]; then
  "$PKG/ffmpeg" -hide_banner -L | grep -q "Lesser General Public" || { echo "不是 LGPL 构建"; exit 1; }
  "$PKG/ffmpeg" -hide_banner -buildconf | grep -q -- "--enable-libass"
  "$PKG/ffmpeg" -hide_banner -encoders | grep -q h264_videotoolbox
  # 用 ASS 文字层 + VideoToolbox 编一小段，确认字体与编码都可用（CI 虚拟机没有硬件编码时用 Apple 软件编码）
  printf '[Script Info]\nScriptType: v4.00+\nPlayResX: 1080\nPlayResY: 1920\n\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, Bold, Alignment\nStyle: Default,PingFang SC,72,&H00FFFFFF,1,2\n\n[Events]\nFormat: Layer, Start, End, Style, Text\nDialogue: 0,0:00:00.00,0:00:01.00,Default,测试字幕 Test\n' > "$WORK/t.ass"
  "$PKG/ffmpeg" -hide_banner -loglevel error -y -f lavfi -i testsrc2=size=1080x1920:rate=30 -t 1 \
    -vf "ass=$WORK/t.ass" -c:v h264_videotoolbox -allow_sw 1 -b:v 2M -pix_fmt yuv420p "$WORK/t.mp4"
  [ -s "$WORK/t.mp4" ]
fi

NAME="ffmpeg-${FFMPEG_TAG#n}-macos-$ARCH.zip"
(cd "$WORK/pkg" && zip -9 -r "$OUT/$NAME" "ffmpeg-macos-$ARCH")
echo "已生成 $OUT/$NAME"

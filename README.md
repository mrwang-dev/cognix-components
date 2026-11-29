# cognix-components

Cognix（桌面视频处理应用）的 macOS 组件安装包发布仓库。应用在设置页自动下载这里的 Release 产物来安装 FFmpeg 和 whisper.cpp 转写引擎。

本仓库只存放**构建脚本**与 **Release 二进制**，不含应用源码。

## 组件版本

| 组件 | 版本 | 许可证 | 说明 |
| --- | --- | --- | --- |
| FFmpeg | n8.1.3 | LGPL v2.1 或更高 | 动态库（`libav*.dylib`）+ `ffmpeg` / `ffprobe` 可执行文件 |
| whisper.cpp | b5907 | MIT | 静态链接，Metal 着色器已嵌入可执行文件 |

FFmpeg 构建时静态链接的第三方库（均从源码按固定标签编译）：

| 依赖 | 标签 | 用途 |
| --- | --- | --- |
| freetype | VER-2-13-3 | 字形渲染 |
| fribidi | v1.0.16 | 双向文本 |
| harfbuzz | 10.1.0 | 文字整形 |
| libass | 0.17.3 | 字幕渲染（字体走 macOS CoreText，不用 fontconfig） |

- 最低系统版本：macOS 11.0
- 支持架构：`arm64`、`x86_64`
- FFmpeg 为 **LGPL 构建**：未启用 `--enable-gpl` / `--enable-nonfree`，不含 libx264；成片编码使用系统自带的 VideoToolbox（`h264_videotoolbox`）

## 构建方法

### 环境准备

```bash
xcode-select --install
brew install cmake meson ninja nasm pkg-config autoconf automake libtool
```

### 构建

在任意目录执行（产物输出到 `dist/`）：

```bash
# 本机架构：Apple 芯片为 arm64，脚本会顺带运行自检（含中文字幕 + VideoToolbox 试编码）
bash scripts/build-whisper.sh arm64 dist
bash scripts/build-ffmpeg.sh arm64 dist

# Intel 架构：在 Apple 芯片上交叉编译，脚本会跳过运行自检
bash scripts/build-whisper.sh x86_64 dist
bash scripts/build-ffmpeg.sh x86_64 dist
```

产物：

- `ffmpeg-8.1.3-macos-arm64.zip` / `ffmpeg-8.1.3-macos-x86_64.zip`
- `whisper-b5907-macos-arm64.zip` / `whisper-b5907-macos-x86_64.zip`

### 生成校验清单

```bash
cd dist
for f in *.zip; do echo "$(shasum -a 256 "$f" | cut -d' ' -f1)  $(stat -f%z "$f")  $f"; done | tee SHA256SUMS
```

### 发布

新建 Release，tag 使用 `components-macos-v1`，上传 4 个 zip 与 `SHA256SUMS`。应用端按 `SHA256SUMS` 中的哈希与字节数校验下载结果。

## 许可证与源码获取

- FFmpeg 以 LGPL v2.1 或更高版本分发。二进制包的 `LICENSE-ffmpeg-LGPL.txt` 为许可证全文；FFmpeg 采用动态库形式，满足 LGPL 对「用户可替换库」的要求。
- FFmpeg 对应源码：<https://github.com/FFmpeg/FFmpeg>，标签 `n8.1.3`；其静态依赖源码标签见上表。构建所用的完整配置参数见 `scripts/build-ffmpeg.sh`，可据此复现相同二进制。
- whisper.cpp 以 MIT 许可分发，源码：<https://github.com/ggml-org/whisper.cpp>，标签 `b5907`。

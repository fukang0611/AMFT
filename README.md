<p align="center"><img src="Logo.png" width="108" alt="AMFT 的折纸双箭头标志"></p>
<h1 align="center">AMFT · Android Mac File Transfer</h1>
<p align="center">在 Mac 上浏览 Android 手机，和 Finder 双向拖放文件。</p>
<p align="center"><a href="https://github.com/fukang0611/AMFT/releases/latest">下载 macOS 版</a> · <a href="#从源码构建">从源码构建</a> · <a href="LICENSE">MIT</a></p>

AMFT 基于 Swift、AppKit 和 Android Debug Bridge。连接手机后，打开「下载」或「相机」，把文件拖到 Finder 就能保存到 Mac。要发给手机，先进入目标目录，再把文件拖进右侧列表。文件走 USB 或本地网络，手机无需安装配套 App。

![AMFT 选中图片后显示右侧预览](docs/preview.png)

*界面示例使用离线样例数据。*

## 安装

1. 准备 macOS 13 或以上版本。发布包包含 arm64 和 x86_64 架构，实际启动验证环境为 Apple 芯片、macOS 26.4。
2. 安装 [Android SDK Platform Tools](https://developer.android.com/tools/releases/platform-tools)。已安装 Homebrew 的用户可以执行 `brew install --cask android-platform-tools`。AMFT 依次查找 `/opt/homebrew/bin/adb`、`/usr/local/bin/adb` 和 `~/Library/Android/sdk/platform-tools/adb`。
3. 从 [Releases](https://github.com/fukang0611/AMFT/releases/latest) 下载压缩包，使用 `shasum -a 256 AMFT-1.2.0-universal.zip` 对照 SHA256SUMS。解压后将 AMFT 拖入「应用程序」。

本版采用本地临时签名，未经 Apple Developer ID 签名或公证。macOS 可能阻止打开网络下载的应用。可检查源码后自行构建。ADB 需要调试权限，请只授权自己的电脑。

## 选择连接方式

| 场景 | 操作 |
| --- | --- |
| USB 数据线 | 开启手机开发者选项和 USB 调试，接线后解锁，确认调试授权。 |
| 同一可信局域网 | 手机进入「无线调试 → 使用配对码配对设备」。在 AMFT「无线连接」中输入手机 IPv4 地址、配对端口和六位码。配对后如未自动连接，再用无线调试主页的连接端口连接。 |
| Mac 连接手机自己的热点 | 先通过 USB 授权，在「无线连接」中选择「USB 转热点直连」。等左上角显示 Wi-Fi 后再拔线。当前通过 en0 读取网关。 |

**热点直连使用传统 ADB TCP，未加密。** 只在自己控制的热点上使用。结束后点「关闭热点调试」。应用正常退出时会尝试关闭自己开启的临时端口。若断线，可重新接线，在仅连接一台 USB 设备时执行 `adb -d usb` 恢复。热点连接信息会留在本机偏好中以便关闭端口，AMFT 不保存配对码。

## 设备与预览边栏

- 点击左侧手机卡片切换 USB 和 Wi-Fi，离线时灰色图标保留上次设备名。最近 12 台设备的名称与标识摘要保存在本机。菜单中可清除离线记录。首次使用 1.2 时从下一次连接开始记录。
- 单选图片、视频或文本，右侧显示预览。视频默认暂停，点击播放。可用工具栏最右侧按钮隐藏或恢复边栏，偏好会自动保存。文件夹和多选状态收起预览。
- 自动预览会完整读取选中的文件，超过 100 MiB 须手动载入。文本边栏最多显示前 256 KiB，按空格可打开系统快速查看。切换文件会清理原预览副本。
- 从旧版升级时，先退出并移走原应用，再将 AMFT.app 拖入应用程序目录。新版沿用旧版偏好域。

## 文件操作

| 操作 | 用法 |
| --- | --- |
| 快速查看 | 单选普通文件按空格或 ⌘Y，空格或 Esc 关闭。支持格式取决于系统 Quick Look。 |
| 上传与保存 | ⌘U 发送、⌘S 保存。支持文件夹和多选。同名跳过并提示。 |
| 查找和导航 | ⌘F 搜索当前目录，⌘R 刷新，⌘[ 和 ⌘] 前后导航，⌘. 切换点文件。 |
| 路径与统计 | 右键复制手机路径。多选普通文件时底部显示合计大小。 |
| 传输记录 | 左下角查看最近 10 项操作，退出清空。 |

预览先将文件完整下载至 Mac 临时目录，超过 100 MiB 会先询问。正常关闭预览时清理副本，异常退出可能留下临时文件。只浏览调试权限允许的共享存储。系统私有目录、符号链接及部分特殊文件可能不可用。请先在本机下载好云盘占位文件，以免云盘软件额外使用网络。

## 从源码构建

需要 macOS、较新的 Xcode Command Line Tools 与 Swift 编译器。项目使用系统框架，构建不下载第三方依赖。

```sh
git clone https://github.com/fukang0611/AMFT.git
cd AMFT
./build.sh
open build/AMFT.app
```

只构建本机架构可运行 `ARCHS="$(uname -m)" ./build.sh`。希望只看启动界面时，先退出已有实例，再执行 `open build/AMFT.app --args --offline`。此模式下不轮询 ADB，正常重启应用恢复检测。

## 验证范围

1.0 在小米 14 Ultra 上实测 USB 和手机热点 TCP 的 Finder 双向拖放，覆盖单文件、中文子目录和空文件。1.2.0 使用本地样例检查设备状态、图片和文本预览、视频点击播放、快速切换和大文件门槛。1.2.0 尚未重测手机传输、Android 原生 TLS 配对或 Intel 实机。

## English

AMFT is a native macOS Android file browser built with Swift and AppKit. Install Android Platform Tools separately. Connect via USB debugging or a trusted local network, drag files and folders between Finder and the app, and press Space for Quick Look. The universal build is ad-hoc signed and not notarized. The optional USB-to-hotspot mode uses unencrypted ADB TCP. Use only on a private hotspot. Licensed under MIT.

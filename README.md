# 奶蛙键盘桌宠 · Naiwa Desktop Pet

奶蛙平时站在桌前。你打字，它跟着敲键盘。你停一会儿，它偶尔回头看你。点一下奶蛙，它会从桌边退一步，捧着肚子大笑，接一个小跳，落地展掌定住，再走回键盘前。

![奶蛙从键盘前退步、捧腹大笑并回到原位的实际动画](docs/laugh.webp)

## 下载

| 平台 | 安装包 | 首次使用 |
| --- | --- | --- |
| Windows 10 / 11 · x64 | [下载 MSI](https://github.com/BrokenHT/naiwa-desktop-pet/releases/latest/download/Naiwa-Desktop-Pet-Windows-x64.msi) | 安装后，从开始菜单打开「奶蛙键盘桌宠」。 |
| macOS 14.2 及以上 · Apple M 系列 | [下载 arm64 PKG](https://github.com/BrokenHT/naiwa-desktop-pet/releases/latest/download/Naiwa-Desktop-Pet-macOS-arm64.pkg) | 从「应用程序」打开「奶蛙桌宠」。要在其他应用里触发跟打，请允许「系统设置 → 隐私与安全性 → 输入监控」。 |

macOS 版使用原生 AppKit。当前已校验 arm64 安装包、程序和动画资源，尚未在 M 系列 Mac 上实机验收，也未取得 Apple 公证。首次安装时可能遇到系统安全提示。

## 和奶蛙互动

| 你做什么 | 奶蛙会怎样 |
| --- | --- |
| 输入字母或数字 | 手指敲键，键盘旁跳出白底黑边的字符。敲击音和弹字可分别关闭。 |
| 让键盘歇一会儿 | 奶蛙自然眨眼，偶尔转头看向屏幕外，又慢慢转回去。 |
| 左键点击或拖动奶蛙 | 点击触发带笑声的捧腹大笑和起手式。听歌时会戴着耳机做完整套动作。拖动可以换位置。 |
| 用受支持的播放器放音乐 | 奶蛙从背后拿出耳机，看一眼再戴上，随后随节奏轻晃，耳边冒出音符。暂停后仍戴着耳机，退出播放器后再收起。播放器能否被识别取决于系统提供的播放状态。 |
| 右键奶蛙 | 下方弹出指令框。输入时它托腮思考，执行成功时转头比 OK，遇到无法执行的指令时低头叹气。再次右键可收起。 |

指令框可以打开本机应用和常用文件夹，也能查询本机 IP、日期等信息。Windows 可试「打开任务管理器」，Mac 可试「打开活动监视器」。常用指令可以添加、编辑和删除，点击快捷按钮即执行。输入「关机」时会先弹出确认。

右键 Windows 托盘中的奶蛙图标，或点击 Mac 菜单栏中的奶蛙图标，可以调节大小、开关音效或设置开机自启动。默认开启自启动，桌宠会记住你后续的选择，以及大小、位置和快捷指令。

## 运行与内存

桌宠播放从 3D 模型渲染的动画帧。键帽上的 26 个字母和 10 个数字使用固定的炭棕色嵌字，随键帽一起下沉。两个版本共用动画和音效，按需读取当前动作。

- **Windows** 使用 WPF，打字和全身动作共用一块画布。开发机连续五轮混合动画测试中，进程私有内存峰值为 99.9 MiB，第五轮结束时为 91.3 MiB。实际占用会随设备和场景变化。
- **macOS** 连续动作只保留当前全身帧，打字和转头的小图缓存预算为 3 MiB，收到系统内存压力通知时释放缓存。Mac 进程总内存尚未实测。

跟打字符用于本地动画，程序不会把全局键入的内容保存成输入历史。快捷栏中主动保存的指令和桌宠偏好存储在本机。

## 源码与构建

Windows 源码在 [src/pet](src/pet)，macOS 源码在 [distribution/mac](src/pet/distribution/mac)。仓库包含两个版本使用的渲染帧、图标和音效。

Windows 构建需要 64 位 .NET Framework 4.x 的 WPF 编译工具、Windows 的 WinRT 元数据、Python 3、NumPy 和 Pillow。使用 PowerShell 从仓库根目录运行：

```powershell
python -m pip install numpy pillow
./src/pet/build.ps1
```

生成的桌宠在 `outputs` 下。制作 MSI 时运行 `src/pet/distribution/windows/build_installer.ps1 -WixBin <WiX-3.14-bin目录>`。

Mac 的[打包脚本](src/pet/distribution/build_mac.py)支持在 Windows 上交叉构建。传入 `--sdk <macOS-SDK目录>`，并通过 `NAIWA_BUILD_TOOLS` 指定工具根目录。当前构建使用 macOS 14.4 SDK、Zig 0.14.1、rcodesign 0.29.0 和 macospkg 0.7.3。工具目录布局见脚本。

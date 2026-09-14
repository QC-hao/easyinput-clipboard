# EasyInput Clipboard

EasyInput Clipboard 是一个面向 macOS 的剪贴板辅助程序：进入剪贴板模式后，S1～S8 对应八个临时槽位。第一次按某个键会保存当前选中的内容，第二次按同一个键会粘贴并自动清空该槽位。

它支持文字、图片、文件和其他系统剪贴板格式，并提供一个可拖动、可调整大小、保持置顶的提示窗口。窗口只显示摘要，不把剪贴板内容写入磁盘。

## 约定

- 长按 S7 3 秒切换剪贴板模式；模式外保留原硬件动作。
- 剪贴板模式内，S1～S8 分别对应八个槽位；S7 短按也是普通槽位操作。
- 硬件事件通过 EasyInput App Command HID 传递，桌面端不使用全局键盘事件猜测按键。
- 退出模式、设备断连或应用退出时，槽位自动清空，窗口隐藏，并显示退出提醒。

硬件固件的烧录、恢复和检查仍应使用 EasyInput 原有的安全升级入口。本仓库只提供桌面端剪贴板程序及其接口约定。

## 目录

- `native/clipboard-controller.swift`：原生 macOS 控制器、HID 接收、剪贴板槽位和悬浮窗口。
- `src/clipboard-controller.mjs`：Node.js 封装，用于启动原生控制器。
- `config/`：HID 事件与界面行为配置示例。
- `test/`：剪贴板状态与接口测试。
- `scripts/`：原生辅助程序和 `.app` 构建脚本。
- `launchd/`：LaunchAgent 配置示例。

## 环境

- macOS 13 或更高版本
- Xcode Command Line Tools（包含 `xcrun swiftc`）
- Node.js 20 或更高版本
- 辅助功能权限；接收硬件 HID 报告时还需要输入监控权限

## 开始使用

```sh
npm test
npm run build:clipboard-app
```

构建结果位于 `dist/EasyInput Clipboard.app`。首次使用时，在“系统设置 → 隐私与安全性”中授予辅助功能和输入监控权限，然后通过硬件长按 S7 3 秒进入模式。

## 配置按键映射

如果使用开发模式而不是生产 HID 事件，请先根据设备实际报告生成映射，再把映射文件传给控制器。不要根据普通键盘键码猜测 S1～S8。

## 版本管理

本项目使用语义化版本号。每次可发布的功能变更都应创建一个版本提交，并在 GitHub 上打对应标签，例如 `v0.1.0`。

## 许可证

本项目采用 MIT License，详见 `LICENSE`。

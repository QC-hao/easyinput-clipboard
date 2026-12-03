# EasyInput Clipboard Windows 完整版 0.4.0

目标：Windows 11，Intel / AMD 64位（win-x64）。Windows 原生 WPF 应用，与 Mac 版并列维护。

## 当前交付状态

Windows 构建已实际生成 `EasyInputClipboard-0.4.0-win-x64-Setup.exe` 与自包含便携包。84 项通用测试、7 项 Windows 原生测试、发布程序自检和安装器编译已在 GitHub Windows Server 2025 运行器通过。目标仍是 Windows 11 Intel/AMD；CI 证据不等于用户电脑的交互界面或实体键盘验收。详见 [ACCEPTANCE.md](ACCEPTANCE.md)。

请使用同批 `build-evidence.json`、`installer-smoke-evidence.json` 和 `SHA256SUMS.txt` 检查对应构建的状态与校验值。安装、自检、同版本重装、卸载保留公开标记的自动检查通过时，生命周期证据为 Pass；它不等同跨版本升级、无运行时干净系统、真实输入焦点或硬件验收。

早期 `cross-compiled-unverified` ZIP 仅为 Mac 交叉编译备份，不是安装器。分享安装版时使用实际生成的 Setup.exe，无需分享源码或本机资料。

## 安装与启动

1. 收到 Windows 构建产出的 Setup.exe 后，核对同批 `SHA256SUMS.txt` 中对应文件的 SHA256。EXE 和 ZIP 分别有自己的哈希。
2. 在 Windows 11 双击安装。安装到 `%LOCALAPPDATA%\Programs\EasyInputClipboard`，不需要管理员权限，不安装驱动。桌面快捷方式和开机启动默认不选。
3. 从开始菜单启动，程序驻留系统托盘。连接 EasyInput，长按 S7 约3秒开启剪贴板模式。
4. 首版未签名。若 Windows 安全提示阻止运行，先核对来源、文件与校验值；不修改或关闭 SmartScreen、Defender 等系统保护。

便携包：完整解压到一个目录，再运行 `EasyInputClipboard.exe`，不要只取其中的 EXE。`EasyInputClipboard.exe --demo` 为演示模式，不连接 HID、不发送输入、不读取或写入正式资料；产生的测试设置在独立临时目录，退出后清理。

## 使用

- **八个临时槽**：在普通输入框选中文字/支持的内容，按空槽 S1—S8 复制保存；在目标输入框按已存槽请求粘贴。浮窗不激活地等待确认：检查实际输入结果后选择“已收到”才清槽；选择“未收到”保留槽。恢复被占用时可在“设备”重试或明确保留当前内容，完成前保留槽。程序从不发送回车。右键临时槽可明确清空。
- **剪贴板保护**：文本 Unicode/RTF/HTML、PNG/DIB、HDROP 文件列表使用可恢复格式白名单。有 DIB/DIBV5 时重建 Windows 可合成的位图/调色板格式；含未知格式、无等价安全表示的 GDI 句柄、虚拟文件或混合类型时会拒绝改写。文件列表只存路径，不复制文件内容。先准备普通文本再重试，不能把拒绝当成功。
- **焦点保护**：被动浮窗不抢输入焦点。只向已核验 HWND、进程创建时间与同一 UIA 输入元素请求粘贴；密码框、管理员窗口或无法核验的控件会被阻止。固定文本/工作台提供指令预览和手动复制；手动复制也会检查原剪贴板能否安全读取。
- **旋钮场景**：短按进入选择，转动预览，再按确认；静止约5秒自动确认。同方向连续转动以250ms停顿为新一轮，反向立即返回。选择期间不处理槽位。切换场景保留临时槽。
- **屏幕选择**：左侧“选择场景”与旋钮使用同一组场景，兼容未上报旋钮事件的旧固件。窗口系统关闭操作会请求退出设备模式；单独的“隐藏到托盘”只隐藏界面。
- **固定场景**：“场景”入口可新增/编辑/删除最多7组，每组8键，每键最多2,000字；可显式添加常用短语、填写信息、会议协作模板。
- **工作台**：独立系统场景可启停、改名、编辑默认八步和对应 Skill ID，每步固定规则最多8,000字。稳定规则与本次任务素材分别构建。
- **本次任务**：“任务”设置主题、素材、临时要求与身份快照。任务与临时槽仅在内存；退出模式、断连或退出程序清空。库中后续编辑不会悄悄改变任务快照。
- **配图**：选择现有图片、课堂 Skill 或无需图片，分别管理参考与成品，各最多20张；保存前确认方案。人工检查可用不等于 Agent 已看图。S5 默认写正文；仅配图需先确认方案并勾选对应选项，每次按键再确认身份/不出镜。换身份会撤回旧配图确认，需复核后继续。gbro 仅支持有有效参考图的真人出镜。
- **身份库**：公开空白真人、宠物动画占位；支持搜索、新增、编辑和删除。图片明确保存时才复制；最大32MiB，最多4,000万像素，单帧图片实际解码校验；拒绝父目录链接并在编码期间限制输出大小。删除身份保留旧图，保护既有任务引用。
- **设备与启动**：多台 EasyInput 时显式选择设备；登录启动默认关闭，可在设备设置中开启。退出模式发送 EIC 请求，约1.5秒无同设备 mode-off 确认时保留浮窗，提示在设备长按 S7。

工作台只准备和插入指令，不运行 Skill、不直接出图、不上传、不订阅模型、不自动归档。目标 Agent 需实际安装相应 Skill。Windows 本地路径并不代表 WSL、远程或云端 Agent 能访问；需要时手动附图。

## 用户资料、升级、回退

- 正式资料：`%LOCALAPPDATA%\EasyInputClipboard`。`settings.dat` 为 DPAPI CurrentUser 加密设置；`identities.json` 与 `References` 图片使用当前用户私有目录权限，图片没有额外加密。`window.json` 保存窗口位置。
- DPAPI 数据不承诺跨用户、跨电脑可解密。配置损坏或未知版本会保留原文件并拒绝保存，不使用空默认覆盖。`.backup` 是前一次成功写入的本机备份。
- 升级前保存临时任务、退出设备模式并从托盘退出程序。安装器不静默强杀进程。回退可先卸载当前程序再装旧版本；不要删除资料目录，未知版本配置不得覆盖。
- 卸载只移除程序和快捷方式，保留用户资料。需要删除资料时先自行备份，再单独明确删除。

## 开发与生成安装器

Windows 构建电脑安装 [Microsoft .NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0)、[PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) 与官方 [Inno Setup](https://jrsoftware.org/isinfo.php)。最终用户无需安装这些工具或 .NET 运行时。

在仓库根目录用 PowerShell 7：

```powershell
./windows/scripts/Build.ps1 -OutputDir "$env:USERPROFILE/Downloads/EasyInputClipboard-0.4.0-test"
```

输出目录必须不存在。脚本逐项执行 Core/策略/存储/包审计/Windows 原生测试，发布 win-x64 自包含运行时，运行发布程序 `--self-test`，审计白名单，再编译 Inno Setup。任一失败都会留下 BUILD-FAILED.txt，不生成成功声明。`-PortableOnly` 显式跳过安装器。

成功产物：Setup.exe、完整 portable.zip、每份独立 SHA256、逐文件相对路径哈希清单、构建证据、中文说明与验收表。构建证据会继续将交互 Windows 和实体 HID 标为 NotRun，不能用 CI 替代用户真机验收。

仅手动触发的 `.github/workflows/windows-clipboard.yml` 已准备，不会在 push/PR 时执行。源码上传、目标仓库与远端构建须用户另行授权；首次使用 workflow_dispatch 还需工作流进入默认分支。未自动上传本地 Mac 工作区或任何个人资料。

Mac 可运行四个 net10.0 行为测试工程并交叉编译 Windows 项目；不能运行 WPF/Windows 原生测试或 Inno 安装器。程序不裁剪 .NET，避免 WPF/COM/反射裁剪风险。

## Windows 系统集成测试

默认自动测试不读系统剪贴板。以下入口会启动独立普通进程中的真实输入框，临时使用系统剪贴板，并在仍持有测试内容时恢复；只在已知可恢复的原剪贴板上执行。请在普通权限的 Windows 桌面运行，先保存私人内容，人工查看焦点和结果：

```powershell
dotnet run --project windows/tests/EasyInput.Clipboard.Windows.Tests -- --interactive --confirm-clipboard-use
```

覆盖不同输入元素、独立进程密码框、实际 Ctrl+C/粘贴、慢速多格式读取、后台提前读取、新复制优先、Unicode/RTF/HTML 与 DIB/DIBV5 往返、目标进程退出。当前 Mac 只能编译此入口，尚未执行，不能视作系统用例通过。管理员目标、PID重用、DPI、多屏、真实USB与安装升级另做手工验收。

CI 另外使用 `-VerifyInstall`，在临时目录静默安装、自检、同版本重装、卸载，并验证用户资料目录中的公开测试标记保留；证据写入 `installer-smoke-evidence.json`。这不是无运行时干净系统、跨版本升级、交互界面或真实硬件验收。本机开发默认不启用该选项，避免构建时意外安装软件。

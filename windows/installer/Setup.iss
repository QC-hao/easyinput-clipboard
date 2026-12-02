#ifndef PublishDir
  #error PublishDir must be an audited fresh dotnet publish directory
#endif
#ifndef OutputDir
  #error OutputDir is required
#endif
[Setup]
AppId={{562CDE70-EDBC-4EAB-BE5D-11F94B938F61}
AppName=EasyInput Clipboard
AppVersion=0.4.0
AppPublisher=EasyInput
DefaultDirName={localappdata}\Programs\EasyInputClipboard
DefaultGroupName=EasyInput Clipboard
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.22000
OutputDir={#OutputDir}
OutputBaseFilename=EasyInputClipboard-0.4.0-win-x64-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\EasyInputClipboard.exe
AppMutex=Local\EasyInputClipboard,Local\EasyInputClipboard-Demo
CloseApplications=no
RestartApplications=no
SetupLogging=no
InfoBeforeFile=NOTICE.zh-CN.txt
[Languages]
Name: "chinesesimp"; MessagesFile: "compiler:Default.isl"
[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; Flags: unchecked
Name: "startup"; Description: "登录 Windows 后自动启动（默认关闭）"; Flags: unchecked
[Files]
Source: "{#PublishDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
[Icons]
Name: "{group}\EasyInput Clipboard"; Filename: "{app}\EasyInputClipboard.exe"
Name: "{group}\卸载 EasyInput Clipboard"; Filename: "{uninstallexe}"
Name: "{autodesktop}\EasyInput Clipboard"; Filename: "{app}\EasyInputClipboard.exe"; Tasks: desktopicon
[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "EasyInputClipboard"; ValueData: """{app}\EasyInputClipboard.exe"" --startup"; Tasks: startup; Flags: uninsdeletevalue
[Run]
Filename: "{app}\EasyInputClipboard.exe"; Description: "启动 EasyInput Clipboard"; Flags: nowait postinstall skipifsilent
[Messages]
chinesesimp.ButtonNext=下一步(&N) >
chinesesimp.ButtonBack=< 上一步(&B)
chinesesimp.ButtonCancel=取消
chinesesimp.ButtonInstall=安装(&I)
chinesesimp.ButtonFinish=完成(&F)
chinesesimp.SetupAppRunningError=EasyInput 正在运行。请先在应用中退出设备模式，再从托盘退出程序。临时槽位和任务会清空，请先保存需要的内容。关闭后选择确定继续，或取消安装。安装器不会强制结束进程。
chinesesimp.UninstallAppRunningError=EasyInput 正在运行。请先保存临时任务，从托盘退出程序，再继续卸载。
[Code]
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
    SuppressibleMsgBox('程序已卸载。用户设置、身份库和图片仍保留在 %LOCALAPPDATA%\EasyInputClipboard。需要删除时请先自行备份。', mbInformation, MB_OK, IDOK);
end;

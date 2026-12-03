param(
  [Parameter(Mandatory=$true)][string]$SetupPath,
  [Parameter(Mandatory=$true)][string]$WorkDir,
  [Parameter(Mandatory=$true)][string]$EvidencePath
)
$ErrorActionPreference='Stop'
if (!$IsWindows) { throw 'Installer smoke test requires Windows.' }
$SetupPath=[IO.Path]::GetFullPath($SetupPath)
$WorkDir=[IO.Path]::GetFullPath($WorkDir)
$install=Join-Path $WorkDir 'installed'
$dataRoot=Join-Path $env:LOCALAPPDATA 'EasyInputClipboard'
$sentinel=Join-Path $dataRoot 'CI-public-retention-test.txt'
if (!(Test-Path $SetupPath -PathType Leaf)) { throw 'Installer file does not exist.' }
if ((Test-Path $install) -or (Test-Path $dataRoot)) { throw 'Smoke test requires an unused install path and no existing EasyInput user data. Nothing was overwritten.' }
New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
New-Item -ItemType Directory -Path $dataRoot | Out-Null
Set-Content $sentinel 'public installer retention fixture' -Encoding utf8
$checks=[ordered]@{install='NotRun';installedSelfTest='NotRun';trayAndExitLifecycle='NotRun';sameVersionReinstall='NotRun';uninstall='NotRun';userDataRetained='NotRun';interactiveUi='NotRun';physicalHid='NotRun';runtimeAbsentMachine='NotRun'}
function Run-Checked([string]$File,[string[]]$Arguments) {
  $p=Start-Process -FilePath $File -ArgumentList $Arguments -Wait -PassThru
  if ($p.ExitCode -ne 0) { throw "Process failed with exit code $($p.ExitCode): $([IO.Path]::GetFileName($File))" }
}
try {
  $arguments=@('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART',('/DIR="'+$install+'"'),'/MERGETASKS="!startup,!desktopicon"')
  Run-Checked -File $SetupPath -Arguments $arguments
  $exe=Join-Path $install 'EasyInputClipboard.exe'
  if (!(Test-Path $exe)) { throw 'Installed executable missing.' }
  $checks.install='Pass'
  Run-Checked -File $exe -Arguments @('--self-test')
  $checks.installedSelfTest='Pass'
  Run-Checked -File $exe -Arguments @('--self-test-ui')
  $checks.trayAndExitLifecycle='Pass'
  Run-Checked -File $SetupPath -Arguments $arguments
  Run-Checked -File $exe -Arguments @('--self-test')
  if ((Get-Content $sentinel -Raw).Trim() -ne 'public installer retention fixture') { throw 'Reinstall changed user data.' }
  $checks.sameVersionReinstall='Pass'
  $uninstaller=Join-Path $install 'unins000.exe'
  if (!(Test-Path $uninstaller)) { throw 'Uninstaller missing.' }
  Run-Checked -File $uninstaller -Arguments @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART')
  if (Test-Path $exe) { throw 'Uninstall left the application executable.' }
  $checks.uninstall='Pass'
  if (!(Test-Path $sentinel) -or (Get-Content $sentinel -Raw).Trim() -ne 'public installer retention fixture') { throw 'Uninstall did not retain user data.' }
  $checks.userDataRetained='Pass'
} finally {
  $checks | ConvertTo-Json | Set-Content $EvidencePath -Encoding utf8
  # This directory was required to be absent. Remove only the fixture created by this test.
  if (Test-Path $sentinel) { Remove-Item $sentinel }
  if ((Test-Path $dataRoot) -and @(Get-ChildItem $dataRoot -Force).Count -eq 0) { Remove-Item $dataRoot }
}
Write-Host 'Installer smoke tests passed; interactive UI, hardware and runtime-absent machine checks remain separate.'

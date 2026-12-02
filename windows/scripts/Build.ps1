param([string]$OutputDir,[switch]$PortableOnly,[switch]$VerifyInstall)
$ErrorActionPreference='Stop'
if (!$IsWindows) { throw 'Build.ps1 must run in PowerShell 7 on Windows; Mac cross-publish is not installer acceptance.' }
$windowsRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$repoRoot=Split-Path $windowsRoot -Parent
if (!$OutputDir) { $OutputDir=Join-Path (Split-Path $repoRoot -Parent) 'EasyInputClipboard-Windows-Releases/0.4.0' }
$OutputDir=[IO.Path]::GetFullPath($OutputDir)
if (Test-Path $OutputDir) { throw "Use a new empty output directory: $OutputDir" }
$buildRoot=Join-Path ([IO.Path]::GetTempPath()) ('eic-build-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $buildRoot,$OutputDir | Out-Null
$publish=Join-Path $buildRoot 'publish'
$env:DOTNET_CLI_TELEMETRY_OPTOUT='1'
function Run-Dotnet([string[]]$Arguments) { & dotnet @Arguments; if ($LASTEXITCODE -ne 0) { throw ('dotnet failed: '+($Arguments -join ' ')) } }
Push-Location $windowsRoot
try {
  foreach ($name in @('EasyInput.Clipboard.Core.Tests','EasyInput.Clipboard.Policy.Tests','EasyInput.Clipboard.Storage.Tests','EasyInput.PackageAudit.Tests','EasyInput.Clipboard.Windows.Tests')) {
    Run-Dotnet -Arguments @('run','--project',"tests/$name",'-c','Release','-p:NuGetAudit=false')
  }
  Run-Dotnet -Arguments @('publish','src/EasyInput.Clipboard.App','-c','Release','-r','win-x64','--self-contained','true','-p:PublishTrimmed=false','-p:DebugSymbols=false','-p:DebugType=None','-p:NuGetAudit=false','-o',$publish)
  $nugetRoot=if($env:NUGET_PACKAGES){$env:NUGET_PACKAGES}else{Join-Path $env:USERPROFILE '.nuget/packages'}
  $runtime=(Get-Content (Join-Path $publish 'EasyInputClipboard.runtimeconfig.json') -Raw | ConvertFrom-Json).runtimeOptions.includedFrameworks
  foreach($framework in $runtime){
    $package=Join-Path $nugetRoot ($framework.name.ToLowerInvariant()+'.runtime.win-x64/'+$framework.version)
    if($framework.name -eq 'Microsoft.NETCore.App'){
      Copy-Item (Join-Path $package 'LICENSE.TXT') (Join-Path $publish 'Microsoft.NETCore.LICENSE.txt')
      Copy-Item (Join-Path $package 'THIRD-PARTY-NOTICES.TXT') (Join-Path $publish 'Microsoft.NETCore.NOTICES.txt')
    }elseif($framework.name -eq 'Microsoft.WindowsDesktop.App'){
      Copy-Item (Join-Path $package 'LICENSE') (Join-Path $publish 'Microsoft.WindowsDesktop.LICENSE.txt')
    }
  }
  Copy-Item (Join-Path $repoRoot 'LICENSE') (Join-Path $publish 'EasyInput.LICENSE.txt')
  & (Join-Path $PSScriptRoot 'Verify-Package.ps1') -PublishDir $publish -Manifest (Join-Path $OutputDir 'package-manifest.json')
  $selfTest=Start-Process -FilePath (Join-Path $publish 'EasyInputClipboard.exe') -ArgumentList '--self-test' -Wait -PassThru
  if ($selfTest.ExitCode -ne 0) { throw 'Packaged app self-test failed.' }
  Compress-Archive -Path (Join-Path $publish '*') -DestinationPath (Join-Path $OutputDir 'EasyInputClipboard-0.4.0-win-x64-portable.zip')
  if (!$PortableOnly) {
    $candidates=@((Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6/ISCC.exe'),(Join-Path $env:ProgramFiles 'Inno Setup 7/ISCC.exe'))
    $iscc=$candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (!$iscc) { $cmd=Get-Command ISCC.exe -ErrorAction SilentlyContinue; if ($cmd) {$iscc=$cmd.Source} }
    if (!$iscc) { throw 'Install official Inno Setup (ISCC) before building the installer. No installer generated.' }
    & $iscc "/DPublishDir=$publish" "/DOutputDir=$OutputDir" (Join-Path $windowsRoot 'installer/Setup.iss')
    if ($LASTEXITCODE -ne 0 -or !(Test-Path (Join-Path $OutputDir 'EasyInputClipboard-0.4.0-win-x64-Setup.exe'))) { throw 'Installer compilation failed.' }
  }
  if ($VerifyInstall) {
    if ($PortableOnly) { throw 'Installer verification requires a Setup.exe build.' }
    & (Join-Path $PSScriptRoot 'Test-Installer.ps1') -SetupPath (Join-Path $OutputDir 'EasyInputClipboard-0.4.0-win-x64-Setup.exe') -WorkDir (Join-Path $buildRoot 'smoke') -EvidencePath (Join-Path $OutputDir 'installer-smoke-evidence.json')
  }
  Copy-Item (Join-Path $windowsRoot 'README.md') (Join-Path $OutputDir '安装与使用说明.md')
  Copy-Item (Join-Path $windowsRoot 'ACCEPTANCE.md') (Join-Path $OutputDir '验收记录模板.md')
  Get-ChildItem $OutputDir -File | Where-Object { $_.Extension -in @('.exe','.zip') } | Sort-Object Name | ForEach-Object { $h=(Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(); "$h  $($_.Name)" } | Set-Content (Join-Path $OutputDir 'SHA256SUMS.txt') -Encoding utf8
  [ordered]@{schema=1;builtAtUtc=[DateTime]::UtcNow.ToString('o');runtime='win-x64';version='0.4.0';nativeAutomatedTests='Pass';installerGenerated=(!$PortableOnly);installerSmoke=$(if($VerifyInstall){'Pass'}else{'NotRun'});interactiveWindows='NotRun';physicalHid='NotRun';signed=$false} | ConvertTo-Json | Set-Content (Join-Path $OutputDir 'build-evidence.json') -Encoding utf8
  Write-Host "Build artifacts: $OutputDir. This is not interactive or physical-device acceptance."
} catch { $_ | Out-String | Set-Content (Join-Path $OutputDir 'BUILD-FAILED.txt'); throw }
finally { Pop-Location; if(Test-Path $buildRoot){Remove-Item $buildRoot -Recurse -Force} }

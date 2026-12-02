param([Parameter(Mandatory=$true)][string]$PublishDir,[Parameter(Mandatory=$true)][string]$Manifest)
$ErrorActionPreference='Stop'
$project=Join-Path $PSScriptRoot '../tools/EasyInput.PackageAudit/EasyInput.PackageAudit.csproj'
& dotnet run --project $project -c Release -- $PublishDir $Manifest
if ($LASTEXITCODE -ne 0) { throw 'Package audit failed.' }

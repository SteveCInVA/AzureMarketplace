<#
.SYNOPSIS
  Builds the Bicep source, runs arm-ttk, and packages the Marketplace zip.
.EXAMPLE
  ./scripts/build.ps1 -Version 0.0.1
  ./scripts/build.ps1 -Version 0.0.2 -ArmTtkPath C:\tools\arm-ttk\arm-ttk
#>
param(
    [string]$Version = "0.0.1",
    [string]$ArmTtkPath = $env:ARM_TTK_PATH,
    [switch]$SkipTests
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

Write-Host "1/3 Building Bicep into package/mainTemplate.json" -ForegroundColor Cyan
az bicep build --file ./src/mainTemplate.bicep --outfile ./package/mainTemplate.json
if ($LASTEXITCODE -ne 0) { throw "Bicep build failed." }

if (-not $SkipTests) {
  Write-Host "2/3 Running package contract checks and arm-ttk against package/" -ForegroundColor Cyan
  & (Join-Path $root "tests/validate-package.ps1")
    if (-not $ArmTtkPath) { throw "Set -ArmTtkPath or the ARM_TTK_PATH environment variable to the arm-ttk folder (the one containing arm-ttk.psd1), or use -SkipTests." }
    Import-Module (Join-Path $ArmTtkPath "arm-ttk.psd1") -Force
    $results = Test-AzTemplate -TemplatePath ./package
    $failed = $results | Where-Object { -not $_.Passed }
    $results | Format-Table -AutoSize Name, Passed, Group
    if ($failed) { throw "arm-ttk reported $($failed.Count) failing test(s). Fix them before packaging." }
} else {
    Write-Host "2/3 Skipping arm-ttk" -ForegroundColor Yellow
}

Write-Host "3/3 Packaging" -ForegroundColor Cyan
New-Item -ItemType Directory -Force ./dist | Out-Null
$zip = "./dist/app-v$Version.zip"
# The wildcard keeps mainTemplate.json and createUiDefinition.json at the zip ROOT.
Compress-Archive -Path ./package/* -DestinationPath $zip -Force
Write-Host "Package ready: $zip" -ForegroundColor Green

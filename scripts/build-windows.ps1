$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

if (-not (Test-Path "node_modules/electron-builder")) {
    throw "Desktop build tools are missing. Run .\scripts\setup-windows.ps1 first."
}
git submodule update --init --recursive
npm run check
if ($LASTEXITCODE -ne 0) { throw "PHASESHIFT checks failed." }
npm test
if ($LASTEXITCODE -ne 0) { throw "PulseGrid tests failed." }
npm run build:win
if ($LASTEXITCODE -ne 0) { throw "Windows installer build failed." }

Write-Host "Installer output is in .\release" -ForegroundColor Green

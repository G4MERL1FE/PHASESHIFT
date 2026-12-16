$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

if (-not (Test-Path "node_modules/electron")) {
    throw "Desktop dependencies are missing. Run .\scripts\setup-windows.ps1 first."
}
if (-not (Test-Path "vendor/pulsegrid/digital-mixer/server.mjs")) {
    git submodule update --init --recursive
}
npm start

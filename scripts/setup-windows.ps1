$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

Write-Host "PHASESHIFT Windows setup" -ForegroundColor Cyan

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    throw "Git is required. Install Git for Windows, then run this script again."
}
if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    throw "Node.js 22 or later is required. Install the current Node.js LTS release, then run this script again."
}
$NodeMajor = [int]((node -p "process.versions.node.split('.')[0]"))
if ($NodeMajor -lt 22) {
    throw "Node.js 22 or later is required. Current version: $(node --version)"
}
if (-not (Get-Command py -ErrorAction SilentlyContinue)) {
    throw "Python Launcher is required for the PulseGrid analysis environment. Install Python 3.12 from python.org."
}
py -3.12 --version | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw "Python 3.12 was not found. Install Python 3.12 and select the Python Launcher option."
}
if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
    throw "FFmpeg is required for track analysis. Install FFmpeg and add ffmpeg.exe to PATH."
}

git submodule update --init --recursive

if (-not (Test-Path "vendor/pulsegrid/digital-mixer/server.mjs")) {
    throw "PulseGrid submodule was not initialised. Check your Git access and run git submodule update --init --recursive."
}

$UvCommand = Get-Command uv -ErrorAction SilentlyContinue
$UvPrefix = @()
if (-not $UvCommand) {
    py -3.12 -m pip install --user uv
    if ($LASTEXITCODE -ne 0) { throw "Could not install uv. Install it from https://docs.astral.sh/uv/ and run setup again." }
    $UvCommand = Get-Command uv -ErrorAction SilentlyContinue
}
if ($UvCommand) {
    $UvExecutable = $UvCommand.Source
} else {
    $UvExecutable = "py"
    $UvPrefix = @("-3.12", "-m", "uv")
}

Push-Location "vendor/pulsegrid"
try {
    & $UvExecutable @UvPrefix sync --frozen --no-dev --python 3.12
    if ($LASTEXITCODE -ne 0) { throw "Could not install the PulseGrid Python analysis dependencies." }
}
finally {
    Pop-Location
}

npm install
if ($LASTEXITCODE -ne 0) { throw "Could not install PHASESHIFT desktop dependencies." }

Write-Host ""
Write-Host "Setup complete." -ForegroundColor Green
Write-Host "Run .\scripts\run-windows.ps1 to start PHASESHIFT."

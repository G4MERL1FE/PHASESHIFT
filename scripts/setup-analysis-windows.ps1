param(
    [Parameter(Mandatory = $true)]
    [string]$AppDataPath,

    [Parameter(Mandatory = $true)]
    [string]$PulseGridRoot,

    [Parameter(Mandatory = $true)]
    [string]$AiRoot
)

$ErrorActionPreference = "Stop"

function Write-Failure {
    param([string]$Message)
    Write-Host ""
    Write-Host "Track analysis setup could not finish." -ForegroundColor Red
    Write-Host $Message -ForegroundColor Yellow
    Write-Host ""
    Write-Host "The PHASESHIFT mixer and music library will still work. You can run this setup again from Tools > Set up track analysis."
}

try {
    Write-Host "PHASESHIFT - Track Analysis Setup" -ForegroundColor Cyan
    Write-Host "This installs the local Python analysis dependencies in your Windows user profile."
    Write-Host ""

    if (-not (Test-Path (Join-Path $PulseGridRoot "pyproject.toml"))) {
        throw "The PulseGrid analysis project was not found at: $PulseGridRoot"
    }
    if (-not (Test-Path (Join-Path $PulseGridRoot "uv.lock"))) {
        throw "The locked dependency file (uv.lock) is missing from the PulseGrid project."
    }
    if (-not (Test-Path (Join-Path $AiRoot "pyproject.toml"))) {
        throw "The PHASESHIFT-AI service source was not found at: $AiRoot"
    }

    $PythonCommand = Get-Command py -ErrorAction SilentlyContinue
    if (-not $PythonCommand) {
        throw "Python Launcher was not found. Install Python 3.12 from python.org and enable the Python Launcher option, then run setup again."
    }

    $PythonExecutable = (& py -3.12 -c "import sys; print(sys.executable)" 2>$null | Select-Object -Last 1).Trim()
    if ($LASTEXITCODE -ne 0 -or -not $PythonExecutable -or -not (Test-Path $PythonExecutable)) {
        throw "Python 3.12 was not found. Install Python 3.12, then run setup again."
    }
    Write-Host "Using Python: $PythonExecutable" -ForegroundColor DarkGray

    $FfmpegCommand = Get-Command ffmpeg -ErrorAction SilentlyContinue
    if (-not $FfmpegCommand) {
        throw "FFmpeg was not found on PATH. Install FFmpeg, add the folder containing ffmpeg.exe to PATH, reopen PHASESHIFT and run this setup again."
    }
    $FfmpegExecutable = $FfmpegCommand.Source
    $FfmpegDirectory = Split-Path -Parent $FfmpegExecutable
    Write-Host "Using FFmpeg: $FfmpegExecutable" -ForegroundColor DarkGray

    $UserScripts = (& py -3.12 -c "import sysconfig; print(sysconfig.get_path('scripts', 'nt_user'))" 2>$null | Select-Object -Last 1).Trim()
    if (-not $UserScripts) {
        throw "Could not locate the Python 3.12 user scripts folder."
    }
    $UvExecutable = Join-Path $UserScripts "uv.exe"
    if (-not (Test-Path $UvExecutable)) {
        Write-Host "Installing the uv Python environment manager..." -ForegroundColor Cyan
        & py -3.12 -m pip install --user uv
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $UvExecutable)) {
            throw "Could not install uv for Python 3.12. Check your internet connection and Python installation."
        }
    }

    $EnvironmentPath = Join-Path $AppDataPath "analysis-runtime"
    New-Item -ItemType Directory -Force -Path $AppDataPath | Out-Null
    $env:UV_PROJECT_ENVIRONMENT = $EnvironmentPath

    Write-Host ""
    Write-Host "Installing locked PulseGrid analysis dependencies. This may take several minutes..." -ForegroundColor Cyan
    & $UvExecutable sync --project $PulseGridRoot --frozen --no-dev --python $PythonExecutable
    if ($LASTEXITCODE -ne 0) {
        throw "Dependency installation failed. The current music library was not changed."
    }

    $EnvironmentPython = Join-Path $EnvironmentPath "Scripts\python.exe"
    if (-not (Test-Path $EnvironmentPython)) {
        throw "The analysis environment was created, but its Python executable is missing."
    }

    Write-Host "Installing the separate PHASESHIFT-AI service..." -ForegroundColor Cyan
    & $UvExecutable pip install --python $EnvironmentPython $AiRoot
    if ($LASTEXITCODE -ne 0) {
        throw "PHASESHIFT-AI could not be installed in the local analysis environment."
    }

    Write-Host "Checking the installed analysis libraries and AI service..." -ForegroundColor Cyan
    & $EnvironmentPython -c "import librosa, numpy, pedalboard, pydub, pyloudnorm, scipy, soundfile, yaml, phaseshift_ai; print('Analysis libraries and PHASESHIFT-AI ready')"
    if ($LASTEXITCODE -ne 0) {
        throw "The analysis libraries or PHASESHIFT-AI failed their import check."
    }

    $Configuration = @{
        pythonExecutable = $EnvironmentPython
        aiPython = $EnvironmentPython
        ffmpegDirectory = $FfmpegDirectory
        preparedAt = (Get-Date).ToUniversalTime().ToString("o")
    } | ConvertTo-Json -Depth 4

    $ConfigurationPath = Join-Path $AppDataPath "analysis-runtime.json"
    $TemporaryPath = "$ConfigurationPath.tmp"
    Set-Content -Path $TemporaryPath -Value $Configuration -Encoding UTF8
    Move-Item -Path $TemporaryPath -Destination $ConfigurationPath -Force

    Write-Host ""
    Write-Host "Track analysis setup completed successfully." -ForegroundColor Green
    Write-Host "Restart PHASESHIFT. BPM, key, structure analysis and set creation will then be available."
}
catch {
    Write-Failure $_.Exception.Message
}
finally {
    Write-Host ""
    if ($env:PHASESHIFT_SETUP_GUI -ne "1") { Read-Host "Press Enter to close this window" }
}

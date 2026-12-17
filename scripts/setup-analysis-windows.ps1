param(
    [Parameter(Mandatory = $true)]
    [string]$AppDataPath,

    [Parameter(Mandatory = $true)]
    [string]$PulseGridRoot,

    [Parameter(Mandatory = $true)]
    [string]$AiRoot,

    [string]$RuntimeRoot = "B:\PHASESHIFT-AI"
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
    Write-Host "Choose where PHASESHIFT stores its managed music library and analysis data."
    Write-Host ""

    if (-not (Test-Path "B:\")) {
        throw "Drive B: is not available. Connect or mount the B: drive, then run setup again."
    }
    New-Item -ItemType Directory -Force -Path $RuntimeRoot | Out-Null
    $RuntimeRoot = (Resolve-Path $RuntimeRoot).Path

    $EnvironmentPath = Join-Path $RuntimeRoot "environment"
    $ToolsRoot = Join-Path $RuntimeRoot "tools"
    $CacheRoot = Join-Path $RuntimeRoot "cache"
    $PipCache = Join-Path $CacheRoot "pip"
    $UvCache = Join-Path $CacheRoot "uv"
    $ModelRoot = Join-Path $RuntimeRoot "models"
    $TempRoot = Join-Path $RuntimeRoot "temp"
    Add-Type -AssemblyName System.Windows.Forms
    $DrivePicker = New-Object System.Windows.Forms.FolderBrowserDialog
    $DrivePicker.Description = "Choose the drive or folder for PHASESHIFT data. PHASESHIFT will create PHASESHIFT-DATA\library-data inside it."
    $DrivePicker.ShowNewFolderButton = $true
    $DrivePicker.RootFolder = [System.Environment+SpecialFolder]::MyComputer
    if ($DrivePicker.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK -or -not $DrivePicker.SelectedPath) {
        throw "Data location selection was cancelled. No library data was moved."
    }
    $SelectedDataRoot = $DrivePicker.SelectedPath
    if (-not [System.IO.Path]::IsPathRooted($SelectedDataRoot)) {
        throw "The selected data location is not an absolute path."
    }
    $DataRoot = Join-Path $SelectedDataRoot "PHASESHIFT-DATA\library-data"
    Write-Host "Selected library and analysis data location: $DataRoot" -ForegroundColor Cyan

    foreach ($directory in @($EnvironmentPath, $ToolsRoot, $CacheRoot, $PipCache, $UvCache, $ModelRoot, $TempRoot, $DataRoot)) {
        New-Item -ItemType Directory -Force -Path $directory | Out-Null
    }

    # Keep package downloads and temporary extraction off the Windows drive.
    $env:PIP_CACHE_DIR = $PipCache
    $env:UV_CACHE_DIR = $UvCache
    $env:TEMP = $TempRoot
    $env:TMP = $TempRoot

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
    Write-Host "Using AI runtime folder: $RuntimeRoot" -ForegroundColor DarkGray

    $UvExecutable = Join-Path $ToolsRoot "Scripts\uv.exe"
    if (-not (Test-Path $UvExecutable)) {
        Write-Host "Installing uv into the B: tools folder..." -ForegroundColor Cyan
        & py -3.12 -m pip install --disable-pip-version-check --no-warn-script-location --prefix $ToolsRoot uv
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $UvExecutable)) {
            throw "Could not install uv into $ToolsRoot. Check available space on B: and your internet connection."
        }
    }

    $FfmpegCommand = Get-Command ffmpeg -ErrorAction SilentlyContinue
    if (-not $FfmpegCommand) {
        throw "FFmpeg was not found on PATH. Install FFmpeg, add the folder containing ffmpeg.exe to PATH, reopen PHASESHIFT and run this setup again."
    }
    $FfmpegExecutable = $FfmpegCommand.Source
    $FfmpegDirectory = Split-Path -Parent $FfmpegExecutable
    Write-Host "Using FFmpeg: $FfmpegExecutable" -ForegroundColor DarkGray

    $env:UV_PROJECT_ENVIRONMENT = $EnvironmentPath

    Write-Host ""
    Write-Host "Installing locked PulseGrid analysis dependencies on B:. This may take several minutes..." -ForegroundColor Cyan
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
        aiHome = $RuntimeRoot
        modelDirectory = $ModelRoot
        cacheDirectory = $CacheRoot
        tempDirectory = $TempRoot
        dataDirectory = $DataRoot
        preparedAt = (Get-Date).ToUniversalTime().ToString("o")
    } | ConvertTo-Json -Depth 4

    # Keep only the small runtime pointer in Electron userData on C:.
    New-Item -ItemType Directory -Force -Path $AppDataPath | Out-Null
    $ConfigurationPath = Join-Path $AppDataPath "analysis-runtime.json"
    $TemporaryPath = "$ConfigurationPath.tmp"
    Set-Content -Path $TemporaryPath -Value $Configuration -Encoding UTF8
    Move-Item -Path $TemporaryPath -Destination $ConfigurationPath -Force

    Write-Host ""
    Write-Host "Track analysis setup completed successfully." -ForegroundColor Green
    Write-Host "AI environment, dependencies, caches and model folder: $RuntimeRoot"
    Write-Host "Restart PHASESHIFT. BPM, key, structure analysis and set creation will then be available."
}
catch {
    Write-Failure $_.Exception.Message
}
finally {
    Write-Host ""
    if ($env:PHASESHIFT_SETUP_GUI -ne "1") { Read-Host "Press Enter to close this window" }
}

param(
    [Parameter(Mandatory = $true)][string]$AppDataPath,
    [Parameter(Mandatory = $true)][string]$PulseGridRoot,
    [Parameter(Mandatory = $true)][string]$AiRoot,
    [Parameter(Mandatory = $true)][string]$AppVersion
)

$ErrorActionPreference = "Stop"

function Write-Failure {
    param([string]$Message)
    Write-Host ""
    Write-Host "Track analysis setup could not finish." -ForegroundColor Red
    Write-Host $Message -ForegroundColor Yellow
    Write-Host "No existing music source files are changed by this setup."
}

try {
    Write-Host "PHASESHIFT - Track Analysis Setup" -ForegroundColor Cyan
    Write-Host "Choose the drive or folder that will contain ALL PHASESHIFT-managed data."
    Add-Type -AssemblyName System.Windows.Forms
    $Picker = New-Object System.Windows.Forms.FolderBrowserDialog
    $Picker.Description = "Choose a storage drive/folder. PHASESHIFT will create its own PHASESHIFT folder inside it."
    $Picker.ShowNewFolderButton = $true
    $Picker.RootFolder = [System.Environment+SpecialFolder]::MyComputer
    $ExistingConfigurationPath = Join-Path $AppDataPath "analysis-runtime.json"
    if (Test-Path -LiteralPath $ExistingConfigurationPath -PathType Leaf) {
        try {
            $ExistingConfiguration = Get-Content -LiteralPath $ExistingConfigurationPath -Raw | ConvertFrom-Json
            if ($ExistingConfiguration.storageRoot -and (Test-Path -LiteralPath $ExistingConfiguration.storageRoot -PathType Container)) { $Picker.SelectedPath = [string]$ExistingConfiguration.storageRoot }
        } catch { Write-Host "Previous storage preference could not be read; please select the intended location." -ForegroundColor Yellow }
    }
    if ($Picker.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK -or -not $Picker.SelectedPath) {
        Write-Host "Setup cancelled. No files or settings were changed." -ForegroundColor Yellow
        exit 2
    }

    $SelectedRoot = [System.IO.Path]::GetFullPath($Picker.SelectedPath)
    if (-not [System.IO.Path]::IsPathRooted($SelectedRoot)) { throw "The selected location must be an absolute path." }
    if (-not (Test-Path -LiteralPath $SelectedRoot -PathType Container)) { throw "The selected storage location is unavailable." }

    $Drive = [System.IO.Path]::GetPathRoot($SelectedRoot)
    $Volume = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($Drive.TrimEnd('\'))'"
    if (-not $Volume) { throw "Could not verify free space on the selected drive." }
    $RequiredBytes = 10GB
    if ($Volume.FreeSpace -lt $RequiredBytes) {
        throw ("The selected drive has less than 10 GB free. At least 10 GB is required; available: {0:N1} GB." -f ($Volume.FreeSpace / 1GB))
    }

    $Probe = Join-Path $SelectedRoot (".phaseshift-write-test-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $Probe -ErrorAction Stop | Out-Null
    Remove-Item -LiteralPath $Probe -Force

    $ManagedRoot = Join-Path $SelectedRoot "PHASESHIFT"
    $RuntimeRoot = Join-Path $ManagedRoot "AI"
    $DataRoot = Join-Path $ManagedRoot "library-data"
    $EnvironmentPath = Join-Path $RuntimeRoot "environment"
    $ToolsRoot = Join-Path $RuntimeRoot "tools"
    $CacheRoot = Join-Path $RuntimeRoot "cache"
    $PipCache = Join-Path $CacheRoot "pip"
    $UvCache = Join-Path $CacheRoot "uv"
    $ModelRoot = Join-Path $RuntimeRoot "models"
    $TempRoot = Join-Path $RuntimeRoot "temp"

    foreach ($directory in @($EnvironmentPath, $ToolsRoot, $CacheRoot, $PipCache, $UvCache, $ModelRoot, $TempRoot, $DataRoot)) {
        New-Item -ItemType Directory -Force -Path $directory | Out-Null
    }

    $env:PIP_CACHE_DIR = $PipCache
    $env:UV_CACHE_DIR = $UvCache
    $env:XDG_CACHE_HOME = $CacheRoot
    $env:TEMP = $TempRoot
    $env:TMP = $TempRoot

    if (-not (Test-Path (Join-Path $PulseGridRoot "pyproject.toml"))) { throw "PulseGrid analysis project not found: $PulseGridRoot" }
    if (-not (Test-Path (Join-Path $PulseGridRoot "uv.lock"))) { throw "PulseGrid uv.lock is missing." }
    if (-not (Test-Path (Join-Path $AiRoot "pyproject.toml"))) { throw "PHASESHIFT-AI source not found: $AiRoot" }

    if (-not (Get-Command py -ErrorAction SilentlyContinue)) {
        throw "Python Launcher was not found. Install Python 3.12 and enable the Python Launcher option."
    }
    $PythonExecutable = (& py -3.12 -c "import sys; print(sys.executable)" 2>$null | Select-Object -Last 1).Trim()
    if ($LASTEXITCODE -ne 0 -or -not $PythonExecutable -or -not (Test-Path $PythonExecutable)) {
        throw "Python 3.12 was not found. Install Python 3.12 and run setup again."
    }

    $UvExecutable = Join-Path $ToolsRoot "Scripts\uv.exe"
    if (-not (Test-Path $UvExecutable)) {
        Write-Host "Installing uv on the selected drive..." -ForegroundColor Cyan
        & py -3.12 -m pip install --disable-pip-version-check --no-warn-script-location --cache-dir $PipCache --prefix $ToolsRoot uv
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $UvExecutable)) { throw "Could not install uv on the selected drive." }
    }

    $FfmpegCommand = Get-Command ffmpeg -ErrorAction SilentlyContinue
    if (-not $FfmpegCommand) { throw "FFmpeg was not found on PATH. Install FFmpeg, then reopen PHASESHIFT." }
    $FfmpegDirectory = Split-Path -Parent $FfmpegCommand.Source

    $env:UV_PROJECT_ENVIRONMENT = $EnvironmentPath
    Write-Host "Installing analysis dependencies on $SelectedRoot. This may take several minutes..." -ForegroundColor Cyan
    & $UvExecutable sync --project $PulseGridRoot --frozen --no-dev --python $PythonExecutable
    if ($LASTEXITCODE -ne 0) { throw "Dependency installation failed." }

    $EnvironmentPython = Join-Path $EnvironmentPath "Scripts\python.exe"
    if (-not (Test-Path $EnvironmentPython)) { throw "The analysis environment Python executable is missing." }
    & $UvExecutable pip install --python $EnvironmentPython $AiRoot
    if ($LASTEXITCODE -ne 0) { throw "PHASESHIFT-AI could not be installed." }

    & $EnvironmentPython -c "import librosa, numpy, pedalboard, pydub, pyloudnorm, scipy, soundfile, yaml, phaseshift_ai; print('Analysis libraries and PHASESHIFT-AI ready')"
    if ($LASTEXITCODE -ne 0) { throw "The analysis libraries failed their import check." }

    $Configuration = @{
        storageRoot = $SelectedRoot
        appVersion = $AppVersion
        setupRequired = $false
        managedRoot = $ManagedRoot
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

    New-Item -ItemType Directory -Force -Path $AppDataPath | Out-Null
    $ConfigurationPath = Join-Path $AppDataPath "analysis-runtime.json"
    $TemporaryPath = "$ConfigurationPath.tmp"
    Set-Content -Path $TemporaryPath -Value $Configuration -Encoding UTF8
    Move-Item -Path $TemporaryPath -Destination $ConfigurationPath -Force

    Write-Host "Setup completed. All PHASESHIFT-managed data is under: $ManagedRoot" -ForegroundColor Green
    Write-Host "Restart PHASESHIFT to enable analysis."
}
catch {
    Write-Failure $_.Exception.Message
    exit 1
}
finally {
    if ($env:PHASESHIFT_SETUP_GUI -ne "1") { Read-Host "Press Enter to close this window" }
}

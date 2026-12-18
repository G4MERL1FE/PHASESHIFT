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
            $ExistingConfigurationText = [System.IO.File]::ReadAllText($ExistingConfigurationPath).TrimStart([char]0xFEFF)
            $ExistingConfiguration = $ExistingConfigurationText | ConvertFrom-Json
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

    # Reject symbolic-link roots and ordinary directory junctions. A volume mount point
    # is allowed when it resolves to a different backing volume than its parent.
    $CurrentPath = $SelectedRoot
    while ($CurrentPath) {
        $CurrentItem = Get-Item -LiteralPath $CurrentPath -Force -ErrorAction Stop
        if ($CurrentItem.LinkType -eq "SymbolicLink") {
            throw "The selected storage path contains a symbolic link. Choose the real folder path instead."
        }
        if ($CurrentItem.LinkType -eq "Junction") {
            $ParentPath = Split-Path -Parent $CurrentPath
            if ($ParentPath -and $ParentPath -ne $CurrentPath) {
                $CurrentVolume = Get-Volume -FilePath $CurrentPath -ErrorAction Stop | Select-Object -First 1
                $ParentVolume = Get-Volume -FilePath $ParentPath -ErrorAction Stop | Select-Object -First 1
                if (-not $CurrentVolume -or -not $ParentVolume -or $CurrentVolume.UniqueId -eq $ParentVolume.UniqueId) {
                    throw "The selected storage path contains a directory junction. Choose the real folder path instead."
                }
            }
        }
        $NextPath = Split-Path -Parent $CurrentPath
        if (-not $NextPath -or $NextPath -eq $CurrentPath) { break }
        $CurrentPath = $NextPath
    }

    if ($ExistingConfiguration -and $ExistingConfiguration.storageRoot) {
        $PreviousRoot = [System.IO.Path]::GetFullPath([string]$ExistingConfiguration.storageRoot).TrimEnd('\')
        $SelectedRootComparable = $SelectedRoot.TrimEnd('\')
        if (-not [string]::Equals($PreviousRoot, $SelectedRootComparable, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "PHASESHIFT is already configured for $PreviousRoot. To protect your existing library, this setup will not silently move or abandon it. Keep the existing location selected."
        }
    }

    # Get-Volume -FilePath resolves the actual backing volume, including mounted volumes.
    $Volume = Get-Volume -FilePath $SelectedRoot -ErrorAction Stop | Select-Object -First 1
    if (-not $Volume) { throw "Could not identify the volume containing the selected folder." }
    $RequiredBytes = 10GB
    if ($Volume.SizeRemaining -lt $RequiredBytes) {
        throw ("The selected volume has less than 10 GB free. At least 10 GB is required; available: {0:N1} GB." -f ($Volume.SizeRemaining / 1GB))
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

    $FfmpegCommand = Get-Command ffmpeg -ErrorAction SilentlyContinue
    if (-not $FfmpegCommand) { throw "FFmpeg was not found on PATH. Install FFmpeg, then reopen PHASESHIFT." }
    $FfmpegDirectory = Split-Path -Parent $FfmpegCommand.Source

    if (Test-Path -LiteralPath $ManagedRoot) {
        if (-not (Test-Path -LiteralPath $ManagedRoot -PathType Container)) { throw "The PHASESHIFT managed path exists but is not a directory." }
        $ManagedItem = Get-Item -LiteralPath $ManagedRoot -Force
        if ($ManagedItem.LinkType -eq "SymbolicLink" -or $ManagedItem.LinkType -eq "Junction") { throw "The PHASESHIFT managed folder must not be a symbolic link or junction." }
        $OwnershipMarker = Join-Path $ManagedRoot ".phaseshift-managed-root"
        if (-not (Test-Path -LiteralPath $OwnershipMarker -PathType Leaf)) { throw "The selected location already contains a PHASESHIFT folder that this app cannot verify as its own. Choose another parent folder; no existing files were changed." }
        $MarkerContents = [System.IO.File]::ReadAllText($OwnershipMarker)
        if ($MarkerContents -ne "PHASESHIFT managed data root v1`n") { throw "The existing PHASESHIFT ownership marker is invalid. No existing files were changed." }
    } else {
        New-Item -ItemType Directory -Path $ManagedRoot | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $ManagedRoot ".phaseshift-managed-root"), "PHASESHIFT managed data root v1`n", (New-Object System.Text.UTF8Encoding($false)))
    }

    foreach ($directory in @($EnvironmentPath, $ToolsRoot, $CacheRoot, $PipCache, $UvCache, $ModelRoot, $TempRoot, $DataRoot)) {
        New-Item -ItemType Directory -Force -Path $directory | Out-Null
    }

    # Migrate the 0.1 userData library before publishing the new dataDirectory pointer.
    # Keep the original source untouched as a recovery copy; copying is repeatable if setup
    # is interrupted, and the selected destination remains the authoritative new location.
    $LegacyDataRoot = Join-Path $AppDataPath "library-data"
    $IsLegacyConfiguration = (-not $ExistingConfiguration) -or (-not $ExistingConfiguration.storageRoot) -or (-not $ExistingConfiguration.managedRoot)
    if ($IsLegacyConfiguration -and (Test-Path -LiteralPath $LegacyDataRoot -PathType Container)) {
        $LegacyItems = @(Get-ChildItem -LiteralPath $LegacyDataRoot -Force -ErrorAction Stop)
        if ($LegacyItems.Count -gt 0) {
            Write-Host "Preserving the existing PHASESHIFT library in the selected location..." -ForegroundColor Cyan
            foreach ($LegacyItem in $LegacyItems) {
                Copy-Item -LiteralPath $LegacyItem.FullName -Destination $DataRoot -Recurse -Force -ErrorAction Stop
            }
            Write-Host "Existing library copied. The original userData copy has been retained as a recovery copy." -ForegroundColor Green
        }
    }

    $env:PIP_CACHE_DIR = $PipCache
    $env:UV_CACHE_DIR = $UvCache
    $env:XDG_CACHE_HOME = $CacheRoot
    $env:TEMP = $TempRoot
    $env:TMP = $TempRoot

    $UvExecutable = Join-Path $ToolsRoot "Scripts\uv.exe"
    if (-not (Test-Path $UvExecutable)) {
        Write-Host "Installing uv on the selected drive..." -ForegroundColor Cyan
        & py -3.12 -m pip install --disable-pip-version-check --no-warn-script-location --cache-dir $PipCache --prefix $ToolsRoot uv
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $UvExecutable)) { throw "Could not install uv on the selected drive." }
    }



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
        cleanupComplete = $true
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
    [System.IO.File]::WriteAllText($TemporaryPath, $Configuration, (New-Object System.Text.UTF8Encoding($false)))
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

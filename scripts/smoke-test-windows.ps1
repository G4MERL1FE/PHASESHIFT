$ErrorActionPreference = "Stop"

$Package = Get-Content (Join-Path (Get-Location) "package.json") -Raw | ConvertFrom-Json
$Version = [string]$Package.version
if ([string]::IsNullOrWhiteSpace($Version)) {
    throw "The PHASESHIFT package version is missing from package.json."
}

$InstallerPath = Join-Path (Get-Location) "release\PHASESHIFT Setup $Version.exe"
$InstallDirectory = Join-Path $env:RUNNER_TEMP "PHASESHIFT-CI-$PID"

if (-not (Test-Path $InstallerPath)) {
    throw "Windows installer was not found at $InstallerPath"
}

try {
    Write-Host "Installing PHASESHIFT $Version into the isolated CI test folder..." -ForegroundColor Cyan
    $InstallerProcess = Start-Process -FilePath $InstallerPath -ArgumentList @("/S", "/D=$InstallDirectory") -PassThru -Wait
    if ($InstallerProcess.ExitCode -ne 0) {
        throw "The NSIS installer exited with code $($InstallerProcess.ExitCode)."
    }

    $ApplicationPath = Join-Path $InstallDirectory "PHASESHIFT.exe"
    if (-not (Test-Path $ApplicationPath)) {
        throw "The installer completed but PHASESHIFT.exe was not found in the install folder."
    }

    Write-Host "Starting the packaged app's service/interface/library smoke test..." -ForegroundColor Cyan
    $SmokeTest = Start-Process -FilePath $ApplicationPath -ArgumentList @("--phaseshift-smoke-test") -PassThru -Wait
    if ($SmokeTest.ExitCode -ne 0) {
        throw "The packaged PHASESHIFT smoke test failed with exit code $($SmokeTest.ExitCode)."
    }

    Write-Host "Windows install and desktop smoke test passed." -ForegroundColor Green
}
finally {
    if (Test-Path $InstallDirectory) {
        Remove-Item -Path $InstallDirectory -Recurse -Force -ErrorAction SilentlyContinue
    }
}

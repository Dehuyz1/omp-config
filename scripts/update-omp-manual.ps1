[CmdletBinding()]
param(
    [string]$SourcePath,
    [string]$Version,
    [switch]$Download,
    [switch]$Force,
    [switch]$CheckOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$Repo = "can1357/oh-my-pi"
$Arch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64" -or $env:PROCESSOR_ARCHITEW6432 -eq "ARM64") { "arm64" } else { "x64" }
$AssetName = "omp-windows-$Arch.exe"
$TargetDir = Join-Path ([Environment]::GetFolderPath("LocalApplicationData")) "omp"
$TargetExe = Join-Path $TargetDir "omp.exe"
$DefaultDownloadSource = Join-Path ([Environment]::GetFolderPath("UserProfile")) "Downloads\$AssetName"
$AutoUpdateState = Join-Path ([Environment]::GetFolderPath("UserProfile")) ".omp\update\auto-update.json"

function Get-OmpVersion {
    param([Parameter(Mandatory)][string]$ExePath)

    if (-not (Test-Path -LiteralPath $ExePath -PathType Leaf)) {
        return $null
    }

    $output = & $ExePath --version 2>$null
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($output)) {
        return $null
    }

    $trimmed = ($output | Select-Object -First 1).Trim()
    if ($trimmed -match "^omp/(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)$") {
        return $Matches[1]
    }
    return $null
}

function Test-PeExecutable {
    param([Parameter(Mandatory)][string]$FilePath)

    $stream = [System.IO.File]::OpenRead($FilePath)
    try {
        if ($stream.Length -lt 64) { return $false }
        $header = New-Object byte[] 2
        $read = $stream.Read($header, 0, 2)
        return ($read -eq 2 -and $header[0] -eq 0x4D -and $header[1] -eq 0x5A)
    }
    finally {
        $stream.Dispose()
    }
}

function Invoke-HttpText {
    param([Parameter(Mandatory)][string]$Url)

    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        $out = & $curl.Source --fail --silent --show-error --location --max-time 15 $Url
        if ($LASTEXITCODE -ne 0) {
            throw "curl failed ($LASTEXITCODE) fetching $Url"
        }
        return ($out -join "`n")
    }

    $params = @{ Uri = $Url; TimeoutSec = 15 }
    if ($PSVersionTable.PSVersion.Major -lt 6) {
        $params["UseBasicParsing"] = $true
    }
    return (Invoke-WebRequest @params).Content
}

function Invoke-DownloadFile {
    param(
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$Destination
    )

    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        & $curl.Source --fail --location --retry 3 --retry-delay 2 --progress-bar --output $Destination $Url
        if ($LASTEXITCODE -ne 0) {
            throw "curl failed ($LASTEXITCODE) downloading $Url"
        }
        return
    }

    $params = @{ Uri = $Url; OutFile = $Destination; TimeoutSec = 900 }
    if ($PSVersionTable.PSVersion.Major -lt 6) {
        $params["UseBasicParsing"] = $true
    }
    Invoke-WebRequest @params
}

function Get-LatestReleaseTag {
    $latestUrl = "https://github.com/$Repo/releases/latest"
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        $effective = & $curl.Source --head --silent --show-error --location --max-time 15 --output NUL --write-out "%{url_effective}" $latestUrl
        if ($LASTEXITCODE -eq 0 -and $effective -match "/releases/tag/(v?[^/\s]+)$") {
            return $Matches[1]
        }
    }

    $apiJson = Invoke-HttpText -Url "https://api.github.com/repos/$Repo/releases/latest"
    $release = $apiJson | ConvertFrom-Json
    if (-not $release.tag_name) {
        throw "Could not determine latest release tag from GitHub"
    }
    return [string]$release.tag_name
}

function Get-ReleaseChecksum {
    param(
        [Parameter(Mandatory)][string]$TagPath,
        [Parameter(Mandatory)][string]$ExpectedAsset
    )

    $sumsUrl = "https://github.com/$Repo/releases/$TagPath/SHA256SUMS.txt"
    $content = Invoke-HttpText -Url $sumsUrl
    foreach ($line in ($content -split "`r?`n")) {
        if ($line -match "^\s*([0-9a-fA-F]{64})\s+\*?(.+?)\s*$") {
            if ($Matches[2] -eq $ExpectedAsset) {
                return $Matches[1].ToLowerInvariant()
            }
        }
    }
    throw "Checksum entry for $ExpectedAsset not found in $sumsUrl"
}

function Assert-NotRunningInsideOmp {
    $procs = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue
    if (-not $procs) { return }

    $byPid = @{}
    foreach ($p in $procs) {
        $byPid[[int]$p.ProcessId] = $p
    }

    $seen = New-Object "System.Collections.Generic.HashSet[int]"
    $cur = [int]$PID
    while ($cur -gt 0 -and $seen.Add($cur) -and $byPid.ContainsKey($cur)) {
        $proc = $byPid[$cur]
        $name = [string]$proc.Name
        if ($cur -ne $PID -and $name -match "^omp(-windows-(x64|arm64))?\.exe$") {
            throw "Running inside active $name (PID $cur). Exit all omp sessions first, then run this script from a standalone PowerShell terminal."
        }
        $cur = [int]$proc.ParentProcessId
    }
}

$installedVersion = Get-OmpVersion -ExePath $TargetExe
Write-Host ("Installed omp : {0}" -f ($(if ($installedVersion) { $installedVersion } else { "not found ($TargetExe)" })))

$explicitSource = -not [string]::IsNullOrWhiteSpace($SourcePath)
$useLocalFile = $false
if (-not $Download) {
    if ($explicitSource) {
        if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
            throw "Source file not found: $SourcePath"
        }
        $useLocalFile = $true
    }
    elseif (Test-Path -LiteralPath $DefaultDownloadSource -PathType Leaf) {
        $SourcePath = $DefaultDownloadSource
        $useLocalFile = $true
    }
}

if ($CheckOnly) {
    if ($useLocalFile) {
        if (-not (Test-PeExecutable -FilePath $SourcePath)) {
            throw "Local file is not a valid Windows executable: $SourcePath"
        }
        $localVer = Get-OmpVersion -ExePath $SourcePath
        Write-Host ("Local file    : {0} (version: {1})" -f $SourcePath, ($(if ($localVer) { $localVer } else { "unknown" })))
        $actualHash = (Get-FileHash -LiteralPath $SourcePath -Algorithm SHA256).Hash.ToLowerInvariant()
        Write-Host ("Local sha256  : {0}" -f $actualHash)
        if ($localVer) {
            try {
                $expectedHash = Get-ReleaseChecksum -TagPath "download/v$localVer" -ExpectedAsset $AssetName
                $match = ($actualHash -eq $expectedHash)
                Write-Host ("Release sha256: {0} (match={1})" -f $expectedHash, $match)
            }
            catch {
                Write-Warning "Could not verify checksum against GitHub Releases: $($_.Exception.Message)"
            }
        }
    }
    else {
        $latestTag = if ([string]::IsNullOrWhiteSpace($Version)) {
            Get-LatestReleaseTag
        }
        else {
            "v" + $Version.TrimStart("v")
        }
        $latestVer = $latestTag.TrimStart("v")
        Write-Host ("Target GitHub : {0}" -f $latestTag)
        if ($installedVersion -and ($installedVersion -eq $latestVer)) {
            Write-Host "Status        : Up to date ($installedVersion)"
        }
        else {
            Write-Host ("Status        : Update available ({0} -> {1})" -f ($(if ($installedVersion) { $installedVersion } else { "none" }), $latestVer))
        }
    }
    return
}

Assert-NotRunningInsideOmp

$tempDownloadPath = $null
try {
    if ($useLocalFile) {
        Write-Host "Using local binary: $SourcePath"
        if (-not (Test-PeExecutable -FilePath $SourcePath)) {
            throw "File is not a valid PE executable: $SourcePath"
        }

        $candidateVersion = Get-OmpVersion -ExePath $SourcePath
        if (-not $candidateVersion) {
            throw "Could not read omp version from $SourcePath"
        }
        Write-Host "Candidate version: $candidateVersion"

        $actualHash = (Get-FileHash -LiteralPath $SourcePath -Algorithm SHA256).Hash.ToLowerInvariant()
        try {
            $expectedHash = Get-ReleaseChecksum -TagPath "download/v$candidateVersion" -ExpectedAsset $AssetName
            if ($actualHash -ne $expectedHash) {
                throw "SHA-256 mismatch for $SourcePath (expected $expectedHash, got $actualHash)"
            }
            Write-Host "Verified SHA-256 against GitHub release v$candidateVersion"
        }
        catch {
            if ($_.Exception.Message -like "SHA-256 mismatch*") {
                throw
            }
            Write-Warning "Skipped remote SHA-256 verification: $($_.Exception.Message)"
        }

        $candidatePath = $SourcePath
        $removeSourceAfterInstall = $true
    }
    else {
        $targetTag = if ([string]::IsNullOrWhiteSpace($Version)) {
            Get-LatestReleaseTag
        }
        else {
            "v" + $Version.TrimStart("v")
        }
        $targetVer = $targetTag.TrimStart("v")
        if ($installedVersion -and ($installedVersion -eq $targetVer) -and (-not $Force)) {
            Write-Host "omp $installedVersion is already installed (latest: $targetVer). Use -Force to reinstall."
            return
        }

        $resolvedTagPath = "download/$targetTag"
        $downloadUrl = "https://github.com/$Repo/releases/$resolvedTagPath/$AssetName"
        Write-Host "Fetching SHA256SUMS.txt for $targetTag..."
        $expectedHash = Get-ReleaseChecksum -TagPath $resolvedTagPath -ExpectedAsset $AssetName

        $tempDownloadPath = Join-Path ([System.IO.Path]::GetTempPath()) ("$AssetName." + [System.Guid]::NewGuid().ToString("N") + ".tmp")
        Write-Host "Downloading $downloadUrl ..."
        Invoke-DownloadFile -Url $downloadUrl -Destination $tempDownloadPath

        if (-not (Test-PeExecutable -FilePath $tempDownloadPath)) {
            throw "Downloaded file is not a valid PE executable"
        }

        $actualHash = (Get-FileHash -LiteralPath $tempDownloadPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actualHash -ne $expectedHash) {
            throw "SHA-256 mismatch after download (expected $expectedHash, got $actualHash)"
        }
        Write-Host "Verified SHA-256: $actualHash"

        $candidateVersion = Get-OmpVersion -ExePath $tempDownloadPath
        if (-not $candidateVersion) {
            throw "Downloaded binary did not report a valid omp version"
        }
        Write-Host "Downloaded version: $candidateVersion"

        $candidatePath = $tempDownloadPath
        $removeSourceAfterInstall = $true
    }

    if ($installedVersion -and ($installedVersion -eq $candidateVersion) -and (-not $Force)) {
        Write-Host "omp $installedVersion is already installed. Use -Force to reinstall."
        return
    }

    Write-Host "Stopping running omp processes..."
    $running = Get-Process | Where-Object { $_.ProcessName -match "^omp(-windows-(x64|arm64))?$" }
    if ($running) {
        $running | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
    }

    New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
    $stagedExe = "$TargetExe.staged.tmp"
    $rollbackExe = "$TargetExe.rollback.tmp"

    Remove-Item -LiteralPath $stagedExe, $rollbackExe -Force -ErrorAction SilentlyContinue
    if ($removeSourceAfterInstall) {
        Move-Item -LiteralPath $candidatePath -Destination $stagedExe -Force
    }
    else {
        Copy-Item -LiteralPath $candidatePath -Destination $stagedExe -Force
    }

    $movedOriginal = $false
    try {
        if (Test-Path -LiteralPath $TargetExe -PathType Leaf) {
            Move-Item -LiteralPath $TargetExe -Destination $rollbackExe -Force
            $movedOriginal = $true
        }
        Move-Item -LiteralPath $stagedExe -Destination $TargetExe -Force

        $verified = Get-OmpVersion -ExePath $TargetExe
        if ($verified -ne $candidateVersion) {
            throw "Post-install verification failed: expected $candidateVersion, got $verified"
        }
        if ($movedOriginal) {
            Remove-Item -LiteralPath $rollbackExe -Force -ErrorAction SilentlyContinue
        }
    }
    catch {
        if ($movedOriginal -and (Test-Path -LiteralPath $rollbackExe -PathType Leaf)) {
            Remove-Item -LiteralPath $TargetExe -Force -ErrorAction SilentlyContinue
            Move-Item -LiteralPath $rollbackExe -Destination $TargetExe -Force -ErrorAction SilentlyContinue
        }
        Remove-Item -LiteralPath $stagedExe -Force -ErrorAction SilentlyContinue
        throw
    }

    Remove-Item -Path "$TargetExe.*.new", "$TargetExe.*.bak" -Force -ErrorAction SilentlyContinue

    if (Test-Path -LiteralPath $AutoUpdateState -PathType Leaf) {
        try {
            $state = Get-Content -LiteralPath $AutoUpdateState -Raw | ConvertFrom-Json
            if ($state.phase -eq "failed") {
                Remove-Item -LiteralPath $AutoUpdateState -Force -ErrorAction SilentlyContinue
            }
        }
        catch {
        }
    }

    Write-Host "Updated omp to $verified at $TargetExe"
    & $TargetExe --version
    & $TargetExe browser-relay sync
}
finally {
    if ($tempDownloadPath -and (Test-Path -LiteralPath $tempDownloadPath -PathType Leaf)) {
        Remove-Item -LiteralPath $tempDownloadPath -Force -ErrorAction SilentlyContinue
    }
}

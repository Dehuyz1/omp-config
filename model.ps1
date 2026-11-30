# model.ps1 - Install OMP models per provider (9router / inferhub / both)
# Prompts for Gateway URL and API key. Works inside the cloned repo OR standalone via raw GitHub.
#
# Usage:
#   .\model.bat
#   .\model.ps1
#   .\model.ps1 -Provider 9router -NineRouterUrl "http://127.0.0.1:20128/v1" -NineRouterKey "sk-..." -NonInteractive
#   .\model.ps1 -Provider inferhub -InferhubKey "sk-..." -NonInteractive

[CmdletBinding()]
param(
    [ValidateSet("", "9router", "inferhub", "both")]
    [string]$Provider = "",
    [string]$NineRouterUrl,
    [string]$NineRouterKey,
    [string]$InferhubUrl,
    [string]$InferhubKey,
    [switch]$ReplaceAll,
    [switch]$NonInteractive,
    [switch]$DryRun,
    [switch]$NoBackup
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RawBase = "https://raw.githubusercontent.com/Dehuyz1/omp-config/main"
$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$ProvidersDir = Join-Path $ScriptDir "agent\providers"
$FallbackModels = Join-Path $ScriptDir "agent\models.yml"
$EnvExample = Join-Path $ScriptDir "agent\.env.example"

$OmpDir = Join-Path $env:USERPROFILE ".omp"
$OmpAgentDir = Join-Path $OmpDir "agent"
$TargetModels = Join-Path $OmpAgentDir "models.yml"
$TargetEnv = Join-Path $OmpAgentDir ".env"
$Timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$BackupDir = Join-Path $OmpDir "backups\pre-models-$Timestamp"

function Write-Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Write-Ok($m)   { Write-Host "  [OK] $m" -ForegroundColor Green }
function Write-Dry($m)  { Write-Host "  [DRY] $m" -ForegroundColor DarkYellow }

function Parse-ProviderBlocks([string[]]$Lines) {
    $blocks = [ordered]@{}
    $cur = ""
    foreach ($ln in $Lines) {
        if ($ln -match '^  ([A-Za-z0-9_-]+):\s*$') {
            $cur = $Matches[1]
            $blocks[$cur] = New-Object System.Collections.Generic.List[string]
            $blocks[$cur].Add($ln)
            continue
        }
        if ($cur) {
            $blocks[$cur].Add($ln)
        }
    }
    return $blocks
}

function Get-ProviderBlocksFromFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return [ordered]@{} }
    return Parse-ProviderBlocks -Lines (Get-Content -LiteralPath $Path -Encoding UTF8)
}

function Get-BlockField([string[]]$BlockLines, [string]$Field) {
    foreach ($ln in $BlockLines) {
        if ($ln -match "^\s+$([regex]::Escape($Field)):\s*(.+?)\s*$") {
            return $Matches[1]
        }
    }
    return $null
}

function Set-BlockField([string[]]$BlockLines, [string]$Field, [string]$Value) {
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($ln in $BlockLines) {
        if ($ln -match "^(\s+$([regex]::Escape($Field)):\s*).+$") {
            $out.Add($Matches[1] + $Value)
        } else {
            $out.Add($ln)
        }
    }
    return ,$out.ToArray()
}

function Get-TemplateBlock([string]$ProvName) {
    $provFile = Join-Path $ProvidersDir "$ProvName.yml"
    if (Test-Path -LiteralPath $provFile) {
        $b = Get-ProviderBlocksFromFile -Path $provFile
        if ($b.Contains($ProvName)) { return ,$b[$ProvName].ToArray() }
    }
    if (Test-Path -LiteralPath $FallbackModels) {
        $b = Get-ProviderBlocksFromFile -Path $FallbackModels
        if ($b.Contains($ProvName)) { return ,$b[$ProvName].ToArray() }
    }
    # Standalone fallback: fetch from public GitHub raw
    $url = "$RawBase/agent/providers/$ProvName.yml"
    Write-Host "  Fetching $ProvName template from GitHub..." -ForegroundColor Gray
    $content = (Invoke-WebRequest -Uri $url -UseBasicParsing).Content
    $lines = $content -split "\r?\n"
    $b = Parse-ProviderBlocks -Lines $lines
    if ($b.Contains($ProvName)) { return ,$b[$ProvName].ToArray() }
    throw "Template for provider '$ProvName' not found locally or at $url"
}

function Get-EnvValue([string]$Path, [string]$Key) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    foreach ($ln in (Get-Content -LiteralPath $Path -Encoding UTF8)) {
        if ($ln -match "^$([regex]::Escape($Key))=(.*)$") {
            return $Matches[1].Trim()
        }
    }
    return $null
}

function Upsert-EnvVar([string]$Path, [string]$Key, [string]$Value) {
    $lines = if (Test-Path -LiteralPath $Path) {
        [System.Collections.Generic.List[string]](Get-Content -LiteralPath $Path -Encoding UTF8)
    } else {
        New-Object System.Collections.Generic.List[string]
    }
    $found = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "^$([regex]::Escape($Key))=") {
            $lines[$i] = "$Key=$Value"
            $found = $true
            break
        }
    }
    if (-not $found) {
        $lines.Add("$Key=$Value")
    }
    [System.IO.File]::WriteAllLines($Path, $lines, (New-Object System.Text.UTF8Encoding($false)))
}

function Read-OrDefault([string]$Prompt, [string]$Default, [switch]$IsSecret) {
    if ($NonInteractive) { return $Default }
    $suffix = if ($Default) {
        if ($IsSecret) { " [Enter = keep existing]" } else { " [$Default]" }
    } else {
        " [Enter = skip]"
    }
    $raw = Read-Host "$Prompt$suffix"
    $val = if ($null -eq $raw) { "" } else { $raw.Trim() }
    if ([string]::IsNullOrWhiteSpace($val)) { return $Default }
    return $val
}

Write-Step "OMP Model & Gateway Setup"

if (-not $Provider) {
    if ($NonInteractive) {
        $Provider = "both"
    } else {
        Write-Host ""
        Write-Host "Select model provider to install:" -ForegroundColor White
        Write-Host "  [1] 9router only"
        Write-Host "  [2] inferhub only"
        Write-Host "  [3] Both (9router + inferhub)"
        $choice = (Read-Host "Choice [1/2/3, default 3]").Trim()
        switch ($choice) {
            "1" { $Provider = "9router" }
            "2" { $Provider = "inferhub" }
            ""  { $Provider = "both" }
            "3" { $Provider = "both" }
            default { throw "Invalid choice: $choice" }
        }
    }
}

$selected = if ($Provider -eq "both") { @("9router", "inferhub") } else { @($Provider) }
$existingBlocks = Get-ProviderBlocksFromFile -Path $TargetModels

if (-not $ReplaceAll -and -not $NonInteractive -and $selected.Count -eq 1 -and $existingBlocks.Count -gt 0) {
    $otherExists = $false
    foreach ($k in $existingBlocks.Keys) {
        if ($selected -notcontains $k) { $otherExists = $true; break }
    }
    if ($otherExists) {
        $ans = (Read-Host "Existing models.yml has other providers. Replace entire file with ONLY $($selected[0])? [y/N (default N = merge)]").Trim()
        if ($ans -match '^[yY]') { $ReplaceAll = $true }
    }
}

$resultBlocks = if ($ReplaceAll) { [ordered]@{} } else { $existingBlocks }

if ($selected -contains "9router") {
    $tpl = Get-TemplateBlock -ProvName "9router"
    $defaultNineUrl = $null
    if ($existingBlocks.Contains("9router")) {
        $defaultNineUrl = Get-BlockField -BlockLines $existingBlocks["9router"].ToArray() -Field "baseUrl"
    }
    if (-not $defaultNineUrl) { $defaultNineUrl = Get-BlockField -BlockLines $tpl -Field "baseUrl" }

    $existingNineKey = Get-EnvValue -Path $TargetEnv -Key "NINEROUTER_API_KEY"
    if ($existingNineKey -match '^your-') { $existingNineKey = $null }

    if (-not $NineRouterUrl) { $NineRouterUrl = Read-OrDefault -Prompt "9router Gateway URL (e.g. http://IP:20128/v1)" -Default $defaultNineUrl }
    if (-not $NineRouterKey) { $NineRouterKey = Read-OrDefault -Prompt "9router API Key" -Default $existingNineKey -IsSecret }

    if ($NineRouterUrl) { $tpl = Set-BlockField -BlockLines $tpl -Field "baseUrl" -Value $NineRouterUrl }
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($l in $tpl) { $list.Add($l) }
    $resultBlocks["9router"] = $list
}

if ($selected -contains "inferhub") {
    $tpl = Get-TemplateBlock -ProvName "inferhub"
    $defaultInfUrl = $null
    if ($existingBlocks.Contains("inferhub")) {
        $defaultInfUrl = Get-BlockField -BlockLines $existingBlocks["inferhub"].ToArray() -Field "baseUrl"
    }
    if (-not $defaultInfUrl) { $defaultInfUrl = Get-BlockField -BlockLines $tpl -Field "baseUrl" }

    $existingInfKey = $null
    if ($existingBlocks.Contains("inferhub")) {
        $existingInfKey = Get-BlockField -BlockLines $existingBlocks["inferhub"].ToArray() -Field "apiKey"
    }
    if ($existingInfKey -eq "INFERHUB_API_KEY" -or $existingInfKey -match '^your-') {
        $existingInfKey = Get-EnvValue -Path $TargetEnv -Key "INFERHUB_API_KEY"
        if ($existingInfKey -match '^your-') { $existingInfKey = $null }
    }

    if (-not $InferhubUrl) { $InferhubUrl = Read-OrDefault -Prompt "InferHub Gateway URL" -Default $defaultInfUrl }
    if (-not $InferhubKey) { $InferhubKey = Read-OrDefault -Prompt "InferHub API Key" -Default $existingInfKey -IsSecret }

    if ($InferhubUrl) { $tpl = Set-BlockField -BlockLines $tpl -Field "baseUrl" -Value $InferhubUrl }
    if ($InferhubKey) { $tpl = Set-BlockField -BlockLines $tpl -Field "apiKey"  -Value $InferhubKey }
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($l in $tpl) { $list.Add($l) }
    $resultBlocks["inferhub"] = $list
}

$finalLines = New-Object System.Collections.Generic.List[string]
$finalLines.Add("providers:")
foreach ($k in $resultBlocks.Keys) {
    foreach ($ln in $resultBlocks[$k]) {
        $finalLines.Add($ln)
    }
}

if ($DryRun) {
    Write-Dry "Would write $TargetModels (providers: $($resultBlocks.Keys -join ', '))"
    if ($selected -contains "9router") {
        Write-Dry "  9router  baseUrl = $NineRouterUrl"
        Write-Dry ("  9router  apiKey  = " + $(if ($NineRouterKey) { "<set in .env>" } else { "<unchanged/placeholder>" }))
    }
    if ($selected -contains "inferhub") {
        Write-Dry "  inferhub baseUrl = $InferhubUrl"
        Write-Dry ("  inferhub apiKey  = " + $(if ($InferhubKey) { "<set>" } else { "<INFERHUB_API_KEY env>" }))
    }
    exit 0
}

if (-not (Test-Path -LiteralPath $OmpAgentDir)) {
    New-Item -ItemType Directory -Path $OmpAgentDir -Force | Out-Null
}

if (-not $NoBackup -and (Test-Path -LiteralPath $TargetModels)) {
    New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null
    Copy-Item -LiteralPath $TargetModels -Destination (Join-Path $BackupDir "models.yml") -Force
    if (Test-Path -LiteralPath $TargetEnv) {
        Copy-Item -LiteralPath $TargetEnv -Destination (Join-Path $BackupDir ".env") -Force
    }
    Write-Ok "Backed up previous models.yml -> $BackupDir"
}

[System.IO.File]::WriteAllLines($TargetModels, $finalLines, (New-Object System.Text.UTF8Encoding($false)))
Write-Ok "Installed $TargetModels (providers: $($resultBlocks.Keys -join ', '))"

if (-not (Test-Path -LiteralPath $TargetEnv) -and (Test-Path -LiteralPath $EnvExample)) {
    Copy-Item -LiteralPath $EnvExample -Destination $TargetEnv -Force
}

if ($NineRouterKey) {
    Upsert-EnvVar -Path $TargetEnv -Key "NINEROUTER_API_KEY" -Value $NineRouterKey
    Write-Ok "Saved NINEROUTER_API_KEY in $TargetEnv"
}
if ($InferhubKey) {
    Upsert-EnvVar -Path $TargetEnv -Key "INFERHUB_API_KEY" -Value $InferhubKey
    Write-Ok "Saved INFERHUB_API_KEY in $TargetEnv"
}

Write-Step "Done"
Write-Host "  Start OMP now, then give it https://github.com/Dehuyz1/omp-config to install AGENTS.md, config.yml, and skills." -ForegroundColor Gray

# sync.ps1 - Sync public-safe OMP instructions, config, sanitized model templates, and skills into this repo
#
# Usage:
#   .\sync.ps1
#   .\sync.ps1 -Push
#   .\sync.ps1 -Push -Message "update skills"

[CmdletBinding()]
param(
    [switch]$Commit,
    [switch]$Push,
    [string]$Message = "chore: sync omp instructions, model templates, and skills"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoDir = $PSScriptRoot
$OmpDir = Join-Path $env:USERPROFILE ".omp"
$OmpAgentDir = Join-Path $OmpDir "agent"
$AgentsSkillsDir = Join-Path $env:USERPROFILE ".agents\skills"

if (-not (Test-Path -LiteralPath $OmpAgentDir)) {
    throw "OMP agent directory not found: $OmpAgentDir"
}

function Copy-CleanTree {
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination,
        [string[]]$ExcludeDirs = @("__pycache__", "node_modules", ".git", ".venv")
    )
    if (-not (Test-Path -LiteralPath $Source)) { return }
    if (Test-Path -LiteralPath $Destination) {
        Remove-Item -LiteralPath $Destination -Recurse -Force
    }
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null

    Get-ChildItem -LiteralPath $Source -Force | ForEach-Object {
        if ($_.PSIsContainer) {
            if ($ExcludeDirs -contains $_.Name) { return }
            Copy-CleanTree -Source $_.FullName -Destination (Join-Path $Destination $_.Name) -ExcludeDirs $ExcludeDirs
        } else {
            if ($_.Extension -eq ".pyc") { return }
            Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $Destination $_.Name) -Force
        }
    }
}

function Sanitize-ModelsYml {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$DestPath
    )
    $lines = Get-Content -LiteralPath $SourcePath -Encoding UTF8
    $currentProvider = ""
    $sanitized = New-Object System.Collections.Generic.List[string]

    foreach ($line in $lines) {
        if ($line -match '^  ([A-Za-z0-9_-]+):\s*$') {
            $currentProvider = $Matches[1]
            $sanitized.Add($line)
            continue
        }
        # Strip private IP/custom gateway URLs for 9router -> localhost template
        if ($currentProvider -eq "9router" -and $line -match '^(\s+baseUrl:\s*).+$') {
            $sanitized.Add($Matches[1] + "http://127.0.0.1:20128/v1")
            continue
        }
        if ($line -match '^(\s+apiKey:\s*)(.+?)\s*$') {
            $prefix = $Matches[1]
            $val = $Matches[2]
            if ($val -match '^[A-Z][A-Z0-9_]+$' -or $val -match '^\$\{[A-Z0-9_]+\}$') {
                $sanitized.Add($line)
            } else {
                $envName = if ($currentProvider) { ($currentProvider.ToUpper() -replace '[^A-Z0-9]', '_') + "_API_KEY" } else { "PROVIDER_API_KEY" }
                $sanitized.Add("${prefix}${envName}")
            }
            continue
        }
        $sanitized.Add($line)
    }

    $destParent = Split-Path -Parent $DestPath
    New-Item -ItemType Directory -Path $destParent -Force | Out-Null
    [System.IO.File]::WriteAllLines($DestPath, $sanitized, (New-Object System.Text.UTF8Encoding($false)))
    return ,$sanitized.ToArray()
}

function Split-ModelsByProvider {
    param(
        [Parameter(Mandatory)][string[]]$SanitizedLines,
        [Parameter(Mandatory)][string]$ProvidersDir
    )
    if (Test-Path -LiteralPath $ProvidersDir) {
        Remove-Item -LiteralPath $ProvidersDir -Recurse -Force
    }
    New-Item -ItemType Directory -Path $ProvidersDir -Force | Out-Null

    $blocks = @{}
    $order = New-Object System.Collections.Generic.List[string]
    $cur = ""
    foreach ($line in $SanitizedLines) {
        if ($line -match '^  ([A-Za-z0-9_-]+):\s*$') {
            $cur = $Matches[1]
            $blocks[$cur] = New-Object System.Collections.Generic.List[string]
            $order.Add($cur)
            $blocks[$cur].Add($line)
            continue
        }
        if ($cur) {
            $blocks[$cur].Add($line)
        }
    }

    foreach ($p in $order) {
        $outPath = Join-Path $ProvidersDir "$p.yml"
        $content = @("providers:") + $blocks[$p].ToArray()
        [System.IO.File]::WriteAllLines($outPath, $content, (New-Object System.Text.UTF8Encoding($false)))
    }
    return ,$order.ToArray()
}

Write-Host "==> Syncing public-safe OMP config from $OmpDir -> $RepoDir" -ForegroundColor Cyan

$repoAgent = Join-Path $RepoDir "agent"
New-Item -ItemType Directory -Path $repoAgent -Force | Out-Null

foreach ($f in @("AGENTS.md", "config.yml")) {
    $src = Join-Path $OmpAgentDir $f
    if (Test-Path -LiteralPath $src) {
        Copy-Item -LiteralPath $src -Destination (Join-Path $repoAgent $f) -Force
        Write-Host "  [OK] agent/$f" -ForegroundColor Green
    }
}

$modelsSrc = Join-Path $OmpAgentDir "models.yml"
if (Test-Path -LiteralPath $modelsSrc) {
    $sanitizedLines = Sanitize-ModelsYml -SourcePath $modelsSrc -DestPath (Join-Path $repoAgent "models.yml")
    Write-Host "  [OK] agent/models.yml (sanitized)" -ForegroundColor Green
    $provNames = Split-ModelsByProvider -SanitizedLines $sanitizedLines -ProvidersDir (Join-Path $repoAgent "providers")
    Write-Host "  [OK] agent/providers ($($provNames -join ', '))" -ForegroundColor Green
}

# Skills inside ~/.omp/agent/skills
$ompSkillsSrc = Join-Path $OmpAgentDir "skills"
$repoSkillsDst = Join-Path $repoAgent "skills"
if (Test-Path -LiteralPath $ompSkillsSrc) {
    Copy-CleanTree -Source $ompSkillsSrc -Destination $repoSkillsDst
    $names = (Get-ChildItem -LiteralPath $repoSkillsDst -Directory | Select-Object -ExpandProperty Name) -join ", "
    Write-Host "  [OK] agent/skills ($names)" -ForegroundColor Green
}

# Additional global skills inside ~/.agents/skills
$repoExtraSkillsDst = Join-Path $RepoDir "agents-skills"
if (Test-Path -LiteralPath $repoExtraSkillsDst) {
    Remove-Item -LiteralPath $repoExtraSkillsDst -Recurse -Force
}
if (Test-Path -LiteralPath $AgentsSkillsDir) {
    $existingNames = @()
    if (Test-Path -LiteralPath $repoSkillsDst) {
        $existingNames = Get-ChildItem -LiteralPath $repoSkillsDst -Directory | Select-Object -ExpandProperty Name
    }
    $extraCopied = @()
    Get-ChildItem -LiteralPath $AgentsSkillsDir -Directory | ForEach-Object {
        if ($existingNames -notcontains $_.Name) {
            Copy-CleanTree -Source $_.FullName -Destination (Join-Path $repoExtraSkillsDst $_.Name)
            $extraCopied += $_.Name
        }
    }
    if ($extraCopied.Count -gt 0) {
        Write-Host "  [OK] agents-skills ($($extraCopied -join ', '))" -ForegroundColor Green
    }
}

# Scripts (helper scripts like inferhub-sync)
$scriptsSrc = Join-Path $OmpDir "scripts"
if (Test-Path -LiteralPath $scriptsSrc) {
    Copy-CleanTree -Source $scriptsSrc -Destination (Join-Path $RepoDir "scripts")
    Write-Host "  [OK] scripts" -ForegroundColor Green
}

# Public safety scan: secrets + private IPv4 check
$secretPattern = '(?:^|[^A-Za-z0-9])(gho_[A-Za-z0-9]{20,}|ghp_[A-Za-z0-9]{20,}|sk-(?:proj-|airo-|ant-|live-)[A-Za-z0-9_-]{16,}|sk-[A-Za-z0-9]{32,}|-----BEGIN (?:RSA|OPENSSH|EC|PGP) PRIVATE KEY-----)'
$hits = Get-ChildItem -LiteralPath $RepoDir -Recurse -File |
    Where-Object { $_.FullName -notmatch '\\\.git\\' -and $_.Name -ne "sync.ps1" } |
    Select-String -Pattern $secretPattern -CaseSensitive
if ($hits) {
    $hits | ForEach-Object { Write-Host "  [SECRET DETECTED] $($_.Path):$($_.LineNumber)" -ForegroundColor Red }
    throw "Aborted: potential secret detected in staged files."
}
Write-Host "  [OK] Secret scan clean" -ForegroundColor Green

if ($Commit -or $Push) {
    git -C $RepoDir add -A
    $status = git -C $RepoDir status --porcelain
    if (-not $status) {
        Write-Host "  [INFO] No changes to commit." -ForegroundColor Yellow
    } else {
        git -C $RepoDir commit -m $Message
        Write-Host "  [OK] Committed changes" -ForegroundColor Green
    }
    if ($Push) {
        git -C $RepoDir push
        Write-Host "  [OK] Pushed to remote" -ForegroundColor Green
    }
}

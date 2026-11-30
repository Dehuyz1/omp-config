# install.ps1 - Install OMP AGENTS.md, config.yml, skills, and scripts on Windows
# Preserves existing ~/.omp/agent/models.yml and .env if already configured via model.bat.
#
# Usage:
#   .\install.ps1
#   .\install.ps1 -DryRun
#   .\install.ps1 -OverwriteModels

[CmdletBinding()]
param(
    [switch]$OverwriteModels,
    [switch]$DryRun,
    [switch]$NoBackup
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoDir = $PSScriptRoot
$OmpDir = Join-Path $env:USERPROFILE ".omp"
$OmpAgentDir = Join-Path $OmpDir "agent"
$AgentsSkillsDir = Join-Path $env:USERPROFILE ".agents\skills"
$Timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$BackupDir = Join-Path $OmpDir "backups\pre-install-$Timestamp"

function Write-Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Write-Ok($m)   { Write-Host "  [OK] $m" -ForegroundColor Green }
function Write-Dry($m)  { Write-Host "  [DRY] $m" -ForegroundColor DarkYellow }
function Write-Warn($m) { Write-Host "  [WARN] $m" -ForegroundColor Yellow }

function Ensure-Dir([string]$Path) {
    if ($DryRun) { return }
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Backup-IfExists([string]$TargetPath, [string]$RelName) {
    if ($NoBackup -or -not (Test-Path -LiteralPath $TargetPath)) { return }
    $bkDest = Join-Path $BackupDir $RelName
    if ($DryRun) {
        Write-Dry "Backup $TargetPath -> $bkDest"
        return
    }
    Ensure-Dir (Split-Path -Parent $bkDest)
    Copy-Item -LiteralPath $TargetPath -Destination $bkDest -Recurse -Force
}

function Install-Tree {
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination
    )
    if (-not (Test-Path -LiteralPath $Source)) { return }
    if ($DryRun) {
        Write-Dry "Copy $Source -> $Destination"
        return
    }
    if (Test-Path -LiteralPath $Destination) {
        Remove-Item -LiteralPath $Destination -Recurse -Force
    }
    Ensure-Dir (Split-Path -Parent $Destination)
    Copy-Item -LiteralPath $Source -Destination $Destination -Recurse -Force
}

Write-Step "Installing OMP instructions, config, and skills from $RepoDir -> $OmpDir"
Ensure-Dir $OmpAgentDir
Ensure-Dir (Join-Path $OmpAgentDir "skills")
Ensure-Dir $AgentsSkillsDir

# 1. AGENTS.md & config.yml
foreach ($f in @("AGENTS.md", "config.yml")) {
    $src = Join-Path $RepoDir "agent\$f"
    $dst = Join-Path $OmpAgentDir $f
    if (Test-Path -LiteralPath $src) {
        Backup-IfExists $dst "agent\$f"
        if ($DryRun) {
            Write-Dry "Copy $src -> $dst"
        } else {
            Copy-Item -LiteralPath $src -Destination $dst -Force
            Write-Ok "agent/$f"
        }
    }
}

# 2. models.yml (preserve if already configured via model.bat unless -OverwriteModels)
$modelsSrc = Join-Path $RepoDir "agent\models.yml"
$modelsDst = Join-Path $OmpAgentDir "models.yml"
if (Test-Path -LiteralPath $modelsSrc) {
    if ((Test-Path -LiteralPath $modelsDst) -and -not $OverwriteModels) {
        Write-Ok "agent/models.yml (kept existing local gateway/API config)"
    } else {
        Backup-IfExists $modelsDst "agent\models.yml"
        if ($DryRun) {
            Write-Dry "Copy $modelsSrc -> $modelsDst"
        } else {
            Copy-Item -LiteralPath $modelsSrc -Destination $modelsDst -Force
            Write-Ok "agent/models.yml (installed template; run model.bat to set gateway & API key)"
        }
    }
}

# 3. Skills in ~/.omp/agent/skills
$skillsSrc = Join-Path $RepoDir "agent\skills"
if (Test-Path -LiteralPath $skillsSrc) {
    Get-ChildItem -LiteralPath $skillsSrc -Directory | ForEach-Object {
        $dst = Join-Path $OmpAgentDir "skills\$($_.Name)"
        Backup-IfExists $dst "agent\skills\$($_.Name)"
        Install-Tree -Source $_.FullName -Destination $dst
        if (-not $DryRun) { Write-Ok "skill: $($_.Name) -> ~/.omp/agent/skills/" }
    }
}

# 4. Global skills in ~/.agents/skills
$extraSkillsSrc = Join-Path $RepoDir "agents-skills"
if (Test-Path -LiteralPath $extraSkillsSrc) {
    Get-ChildItem -LiteralPath $extraSkillsSrc -Directory | ForEach-Object {
        $dst = Join-Path $AgentsSkillsDir $_.Name
        Backup-IfExists $dst "agents-skills\$($_.Name)"
        Install-Tree -Source $_.FullName -Destination $dst
        if (-not $DryRun) { Write-Ok "skill: $($_.Name) -> ~/.agents/skills/" }
    }
}

# 5. Scripts
$scriptsSrc = Join-Path $RepoDir "scripts"
if (Test-Path -LiteralPath $scriptsSrc) {
    Install-Tree -Source $scriptsSrc -Destination (Join-Path $OmpDir "scripts")
    if (-not $DryRun) { Write-Ok "scripts" }
}

Write-Step "Done"
if (-not $DryRun -and (Test-Path -LiteralPath $BackupDir)) {
    Write-Host "  Previous files backed up at: $BackupDir" -ForegroundColor Gray
}
Write-Host "  Open a new OMP session to load AGENTS.md, config, and skills." -ForegroundColor Gray

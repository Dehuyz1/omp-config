#!/usr/bin/env bash
# install.sh - Install OMP AGENTS.md, config.yml, skills, and scripts on Linux/macOS
# Preserves existing ~/.omp/agent/models.yml and .env if already configured.
#
# Usage:
#   bash install.sh
#   bash install.sh --dry-run
#   bash install.sh --overwrite-models

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OMP_DIR="$HOME/.omp"
OMP_AGENT_DIR="$OMP_DIR/agent"
AGENTS_SKILLS_DIR="$HOME/.agents/skills"
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$OMP_DIR/backups/pre-install-$TIMESTAMP"

DRY_RUN=0
OVERWRITE_MODELS=0
NO_BACKUP=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run|-n) DRY_RUN=1; shift ;;
    --overwrite-models) OVERWRITE_MODELS=1; shift ;;
    --no-backup) NO_BACKUP=1; shift ;;
    -h|--help)
      sed -n '2,9p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

log_step() { echo "==> $*"; }
log_ok()   { echo "  [OK] $*"; }
log_dry()  { echo "  [DRY] $*"; }

backup_if_exists() {
  local target="$1"
  local rel="$2"
  [[ "$NO_BACKUP" -eq 1 || ! -e "$target" ]] && return 0
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_dry "Backup $target -> $BACKUP_DIR/$rel"
    return 0
  fi
  mkdir -p "$(dirname "$BACKUP_DIR/$rel")"
  cp -a "$target" "$BACKUP_DIR/$rel"
}

log_step "Installing OMP instructions, config, and skills from $REPO_DIR -> $OMP_DIR"
if [[ "$DRY_RUN" -eq 0 ]]; then
  mkdir -p "$OMP_AGENT_DIR/skills" "$AGENTS_SKILLS_DIR" "$OMP_DIR/scripts"
fi

# 1. AGENTS.md
if [[ -f "$REPO_DIR/agent/AGENTS.md" ]]; then
  backup_if_exists "$OMP_AGENT_DIR/AGENTS.md" "agent/AGENTS.md"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_dry "Copy agent/AGENTS.md -> $OMP_AGENT_DIR/AGENTS.md"
  else
    cp -f "$REPO_DIR/agent/AGENTS.md" "$OMP_AGENT_DIR/AGENTS.md"
    log_ok "agent/AGENTS.md"
  fi
fi

# 2. config.yml (strip Windows-specific shellPath on Linux/macOS)
if [[ -f "$REPO_DIR/agent/config.yml" ]]; then
  backup_if_exists "$OMP_AGENT_DIR/config.yml" "agent/config.yml"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_dry "Install agent/config.yml (stripping Windows shellPath)"
  else
    grep -v '^shellPath: C:\\' "$REPO_DIR/agent/config.yml" > "$OMP_AGENT_DIR/config.yml"
    log_ok "agent/config.yml (adapted for POSIX)"
  fi
fi

# 3. models.yml (preserve existing unless --overwrite-models)
if [[ -f "$REPO_DIR/agent/models.yml" ]]; then
  if [[ -f "$OMP_AGENT_DIR/models.yml" && "$OVERWRITE_MODELS" -eq 0 ]]; then
    log_ok "agent/models.yml (kept existing local gateway/API config)"
  else
    backup_if_exists "$OMP_AGENT_DIR/models.yml" "agent/models.yml"
    if [[ "$DRY_RUN" -eq 1 ]]; then
      log_dry "Copy agent/models.yml -> $OMP_AGENT_DIR/models.yml"
    else
      cp -f "$REPO_DIR/agent/models.yml" "$OMP_AGENT_DIR/models.yml"
      log_ok "agent/models.yml (template installed)"
    fi
  fi
fi

# 4. Skills in ~/.omp/agent/skills
if [[ -d "$REPO_DIR/agent/skills" ]]; then
  for dir in "$REPO_DIR/agent/skills"/*/; do
    [[ -d "$dir" ]] || continue
    name="$(basename "$dir")"
    backup_if_exists "$OMP_AGENT_DIR/skills/$name" "agent/skills/$name"
    if [[ "$DRY_RUN" -eq 1 ]]; then
      log_dry "Install skill $name -> $OMP_AGENT_DIR/skills/$name"
    else
      rm -rf "$OMP_AGENT_DIR/skills/$name"
      cp -a "$dir" "$OMP_AGENT_DIR/skills/$name"
      log_ok "skill: $name -> ~/.omp/agent/skills/"
    fi
  done
fi

# 5. Global skills in ~/.agents/skills
if [[ -d "$REPO_DIR/agents-skills" ]]; then
  for dir in "$REPO_DIR/agents-skills"/*/; do
    [[ -d "$dir" ]] || continue
    name="$(basename "$dir")"
    backup_if_exists "$AGENTS_SKILLS_DIR/$name" "agents-skills/$name"
    if [[ "$DRY_RUN" -eq 1 ]]; then
      log_dry "Install skill $name -> $AGENTS_SKILLS_DIR/$name"
    else
      rm -rf "$AGENTS_SKILLS_DIR/$name"
      cp -a "$dir" "$AGENTS_SKILLS_DIR/$name"
      log_ok "skill: $name -> ~/.agents/skills/"
    fi
  done
fi

# 6. scripts
if [[ -d "$REPO_DIR/scripts" ]]; then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_dry "Copy scripts -> $OMP_DIR/scripts"
  else
    cp -a "$REPO_DIR/scripts/." "$OMP_DIR/scripts/"
    log_ok "scripts"
  fi
fi

log_step "Done"
if [[ "$DRY_RUN" -eq 0 && -d "$BACKUP_DIR" ]]; then
  echo "  Previous files backed up at: $BACKUP_DIR"
fi
echo "  Open a new OMP session to load AGENTS.md, config, and skills."

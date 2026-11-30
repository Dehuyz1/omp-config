# omp-config

Public OMP (`oh-my-pi`) setup repository: model templates (`9router` / `inferhub`), `AGENTS.md` instructions, `config.yml`, and skills.

## Contents

- `model.bat` / `model.ps1` — Interactive setup to pick provider (`9router`, `inferhub`, or `both`) and input Gateway URL + API key
- `agent/providers/9router.yml` & `agent/providers/inferhub.yml` — Per-provider model templates (no secrets, no private IPs)
- `agent/models.yml` — Combined sanitized model catalog
- `agent/AGENTS.md` — Global agent instructions
- `agent/config.yml` — Model roles, thinking defaults, browser relay, agent overrides
- `agent/skills/` — `impeccable`, `reverse-engineer-anything`, `ui-ux-pro-max`
- `agents-skills/` — `archify` (installed to `~/.agents/skills/`)
- `scripts/` — `inferhub-sync/sync_models.py`, `update-omp-manual.ps1`

## Setup Workflow on a New PC

### Step 1: Configure Model Gateway & API Key first

After installing `omp` yourself, run `model.bat` (inside cloned repo) or run `model.ps1` directly from GitHub:

```powershell
# Option A: Clone & run model.bat
git clone https://github.com/Dehuyz1/omp-config.git "$env:USERPROFILE\omp-config"
.\omp-config\model.bat

# Option B: One-liner (downloads only model template for the chosen provider)
irm https://raw.githubusercontent.com/Dehuyz1/omp-config/main/model.ps1 | iex
```

Non-interactive example:

```powershell
powershell -ExecutionPolicy Bypass -File "$env:USERPROFILE\omp-config\model.ps1" -Provider 9router -NineRouterUrl "http://127.0.0.1:20128/v1" -NineRouterKey "<KEY>" -NonInteractive
powershell -ExecutionPolicy Bypass -File "$env:USERPROFILE\omp-config\model.ps1" -Provider inferhub -InferhubKey "<KEY>" -NonInteractive
```

### Step 2: Install `AGENTS.md`, `config.yml`, and all Skills

Start `omp` and paste `https://github.com/Dehuyz1/omp-config`, or run directly:

- Windows:
  ```powershell
  powershell -ExecutionPolicy Bypass -File "$env:USERPROFILE\omp-config\install.ps1"
  ```
- Linux / macOS:
  ```bash
  git clone https://github.com/Dehuyz1/omp-config.git "$HOME/omp-config"
  bash "$HOME/omp-config/install.sh"
  ```

Existing `~/.omp/agent/models.yml` and `.env` configured in Step 1 are preserved automatically unless `-OverwriteModels` / `--overwrite-models` is passed.

## Notes for AI Agents (OMP)

When the user shares `https://github.com/Dehuyz1/omp-config` on a machine that already has `omp` + models configured:

1. Clone `https://github.com/Dehuyz1/omp-config.git` (if not already cloned).
2. Run `install.ps1` (Windows) or `install.sh` (Linux/macOS) — this installs `AGENTS.md`, `config.yml`, all skills (`~/.omp/agent/skills/*` and `~/.agents/skills/*`), and `scripts/` without overwriting existing `models.yml` / `.env`.
3. Tell the user to open a new OMP session so `AGENTS.md`, `config.yml`, and skills load.

## Sync Updates from Primary PC

```powershell
powershell -ExecutionPolicy Bypass -File "$env:USERPROFILE\omp-config\sync.ps1" -Push
```

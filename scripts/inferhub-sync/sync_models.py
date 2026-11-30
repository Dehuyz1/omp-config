#!/usr/bin/env python3
"""Auto-discover inferhub models and regenerate the `inferhub` provider block in models.yml.

omp does not auto-discover models from a provider endpoint; it only reads the static
models.yml. This script fetches {baseUrl}/models from the inferhub provider defined in
models.yml, maps the API fields to omp's schema, and rewrites ONLY the inferhub models
list. All other providers (e.g. 9router) are preserved byte-for-byte.

Note: omp loads models.yml at session start, so run this BEFORE launching a new session.

Field mapping (inferhub /v1/models -> omp):
  id                -> id
  input_token_limit -> contextWindow   (fallback DEFAULT_CTX)
  max_output_tokens -> maxTokens        (fallback DEFAULT_MAXTOK, clamped <= contextWindow)
  modality          -> input            ("text,image" -> [text, image]; fallback [text])
  reasoning_levels  -> reasoning: true  (only when present/non-empty)

Usage:
  python sync_models.py              # fetch + rewrite models.yml (makes a .bak)
  python sync_models.py --dry-run    # print diff summary, do not write
  python sync_models.py --yml PATH   # use a different models.yml
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import sys
import urllib.request
from datetime import datetime, timezone

DEFAULT_YML = os.path.join(os.path.dirname(__file__), "..", "..", "agent", "models.yml")
DEFAULT_CTX = 400000      # fallback when API omits input_token_limit
DEFAULT_MAXTOK = 32000    # fallback when API omits max_output_tokens
PROVIDER = "inferhub"
TIMEOUT = 60

PROVIDER_RE = re.compile(r"^  (\S[^:]*):\s*$")        # 2-space indent provider key
MODELS_RE = re.compile(r"^    models:\s*$")            # 4-space indent models key
KV_RE = re.compile(r"^\s*(\w+):\s*(.+?)\s*$")


def read_provider_config(text: str, provider: str) -> tuple[str, str]:
    """Pull baseUrl + apiKey for a provider straight from the yml text."""
    lines = text.splitlines()
    base_url = api_key = None
    in_block = False
    for ln in lines:
        m = PROVIDER_RE.match(ln)
        if m:
            in_block = m.group(1) == provider
            continue
        if in_block:
            if ln.startswith("    baseUrl:"):
                base_url = ln.split(":", 1)[1].strip()
            elif ln.startswith("    apiKey:"):
                api_key = ln.split(":", 1)[1].strip()
            elif ln and not ln.startswith(" "):
                break
    if not base_url or not api_key:
        sys.exit(f"ERROR: could not find baseUrl/apiKey for provider '{provider}' in yml")
    return base_url, api_key


def fetch_models(base_url: str, api_key: str) -> list[dict]:
    url = base_url.rstrip("/") + "/models"
    # apiKey may be an env var name (e.g. NINEROUTER_API_KEY) rather than a literal key
    key = os.environ.get(api_key, api_key)
    req = urllib.request.Request(url, headers={
        "Authorization": f"Bearer {key}",
        "Content-Type": "application/json",
    })
    last = None
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
                data = json.loads(r.read().decode("utf-8"))
            models = data.get("data") or data.get("models") or []
            if models:
                return models
        except Exception as e:  # noqa: BLE001 - transient network/API errors
            last = e
    sys.exit(f"ERROR: failed to fetch models from {url}: {last}")


def map_modality(raw: str | None) -> list[str]:
    if not raw:
        return ["text"]
    order = []
    for tok in str(raw).split(","):
        tok = tok.strip().lower()
        if tok in ("text", "image") and tok not in order:
            order.append(tok)
    # keep text first, then image
    return [t for t in ("text", "image") if t in order] or ["text"]


def model_to_yaml(m: dict) -> list[str]:
    mid = m["id"]
    ctx = int(m.get("input_token_limit") or DEFAULT_CTX)
    maxtok = int(m.get("max_output_tokens") or DEFAULT_MAXTOK)
    maxtok = min(maxtok, ctx)
    inp = map_modality(m.get("modality"))
    out = [
        f"      - id: {mid}",
        f"        contextWindow: {ctx}",
        f"        maxTokens: {maxtok}",
        f"        input: [{', '.join(inp)}]",
    ]
    if m.get("reasoning_levels"):
        out.append("        reasoning: true")
    return out


def build_block(models: list[dict]) -> list[str]:
    seen = set()
    uniq = []
    for m in sorted(models, key=lambda x: x["id"]):
        if m["id"] in seen:
            continue
        seen.add(m["id"])
        uniq.append(m)
    lines: list[str] = []
    for m in uniq:
        lines.extend(model_to_yaml(m))
    return lines, len(uniq)


def splice(text: str, new_block: list[str]) -> tuple[str, list[str]]:
    """Replace the inferhub provider's model entries, preserving everything else."""
    lines = text.splitlines()
    # locate inferhub provider
    prov_idx = None
    for i, ln in enumerate(lines):
        m = PROVIDER_RE.match(ln)
        if m and m.group(1) == PROVIDER:
            prov_idx = i
            break
    if prov_idx is None:
        sys.exit(f"ERROR: provider '{PROVIDER}' not found in yml")
    # locate its `models:` line
    models_idx = None
    for i in range(prov_idx + 1, len(lines)):
        if MODELS_RE.match(lines[i]):
            models_idx = i
            break
        if PROVIDER_RE.match(lines[i]):  # next provider before models -> malformed
            break
    if models_idx is None:
        sys.exit(f"ERROR: 'models:' key not found under provider '{PROVIDER}'")
    # model entries run until the next top-level provider (2-space) or EOF
    end_idx = len(lines)
    for i in range(models_idx + 1, len(lines)):
        if PROVIDER_RE.match(lines[i]):
            end_idx = i
            break
    old_block = lines[models_idx + 1:end_idx]
    head = lines[:models_idx + 1]
    tail = lines[end_idx:]
    result = head + new_block + tail
    return "\n".join(result) + "\n", old_block


def summarize(old_block: list[str], models: list[dict]) -> None:
    old_ids = {ln.split("id:", 1)[1].strip() for ln in old_block if "- id:" in ln}
    new_ids = {m["id"] for m in models}
    added = sorted(new_ids - old_ids)
    removed = sorted(old_ids - new_ids)
    print(f"live models : {len(new_ids)}")
    print(f"old in yml  : {len(old_ids)}")
    print(f"added  (+{len(added)}): " + (", ".join(added) if added else "-"))
    print(f"removed(-{len(removed)}): " + (", ".join(removed) if removed else "-"))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--yml", default=os.path.abspath(DEFAULT_YML))
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    yml_path = os.path.abspath(args.yml)
    with open(yml_path, "r", encoding="utf-8") as f:
        text = f.read()

    base_url, api_key = read_provider_config(text, PROVIDER)
    models = fetch_models(base_url, api_key)
    new_block, count = build_block(models)
    new_text, old_block = splice(text, new_block)

    summarize(old_block, models)

    if args.dry_run:
        print("\n[dry-run] no changes written")
        return

    if new_text == text:
        print("\nno changes; yml already up to date")
        return

    stamp = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
    backup = f"{yml_path}.{stamp}.bak"
    shutil.copy2(yml_path, backup)
    with open(yml_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(new_text)
    print(f"\nwrote {count} inferhub models -> {yml_path}")
    print(f"backup: {backup}")
    print("restart omp (new session) for changes to take effect")


if __name__ == "__main__":
    main()

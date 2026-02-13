#!/usr/bin/env python3
"""
Build a simplified "max threshold per NAF" JSON for Eco Energie Tertiaire (valeurs absolues).

Input:
  - data/seuils_valeurs_absolues.json (extracted thresholds by activity)

Output:
  - data/seuils_naf_max_h1a_lt400.json

Rule:
  For a given NAF token (exact code / prefix / division), keep the maximum "seuil_2030"
  among all activities that reference this token.

Notes:
  - We only target H1a / altitude <400m. If an activity doesn't have an altitude row,
    we fall back to a generic row (H1a + altitude nil, or zone nil/alt nil).
  - We intentionally do NOT expand naf_any=true to "all codes", because it would make
    almost every NAF code match everything (and defeat the purpose).
"""

from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, Optional, Tuple

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "data" / "seuils_valeurs_absolues.json"
OUT = ROOT / "data" / "seuils_naf_max_h1a_lt400.json"

ZONE = "H1a"
ALTITUDE = "<400m"


def pick_threshold_row(seuils_2030: list[dict[str, Any]]) -> Optional[dict[str, Any]]:
    """Pick the threshold row relevant for H1a/<400m with fallbacks."""

    # 1) Strict: H1a + <400m
    for row in seuils_2030:
        if row.get("zone_climatique") == ZONE and row.get("altitude") == ALTITUDE:
            return row

    # 2) H1a but no altitude variation
    for row in seuils_2030:
        if row.get("zone_climatique") == ZONE and row.get("altitude") is None:
            return row

    # 3) No climate/altitude (USE-only categories with no CVC table)
    for row in seuils_2030:
        if row.get("zone_climatique") is None and row.get("altitude") is None:
            return row

    return None


def update_max(
    dest: Dict[str, Dict[str, Any]],
    token: str,
    seuil: float,
    cle_activite: str,
    categorie: str,
    sous_categorie: str,
) -> None:
    current = dest.get(token)
    if current is None or float(seuil) > float(current.get("seuil_2030", 0)):
        dest[token] = {
            "seuil_2030": seuil,
            "source_cle_activite": cle_activite,
            "source_categorie_activite": categorie,
            "source_sous_categorie": sous_categorie,
        }


def main() -> None:
    if not SRC.exists():
        raise SystemExit(f"Source file not found: {SRC}")

    raw = json.loads(SRC.read_text(encoding="utf-8"))
    seuils: Dict[str, Dict[str, Any]] = raw.get("seuils", {})

    max_by_code: Dict[str, Dict[str, Any]] = {}
    max_by_prefix: Dict[str, Dict[str, Any]] = {}
    max_by_division: Dict[str, Dict[str, Any]] = {}

    for cle_activite, entry in seuils.items():
        seuils_2030 = entry.get("seuils_2030") or []
        if not isinstance(seuils_2030, list) or not seuils_2030:
            continue

        row = pick_threshold_row(seuils_2030)
        if not row:
            continue

        seuil = row.get("seuil_2030")
        if seuil is None:
            continue

        try:
            seuil_num = float(seuil)
        except (TypeError, ValueError):
            continue

        if seuil_num <= 0:
            continue
        if seuil_num.is_integer():
            seuil_num = int(seuil_num)

        categorie = str(entry.get("categorie_activite") or "")
        sous_categorie = str(entry.get("sous_categorie") or "")

        for naf_code in (entry.get("naf_codes") or []):
            token = str(naf_code)
            if token:
                update_max(max_by_code, token, seuil_num, cle_activite, categorie, sous_categorie)

        for naf_prefix in (entry.get("naf_prefixes") or []):
            token = str(naf_prefix)
            if token:
                update_max(max_by_prefix, token, seuil_num, cle_activite, categorie, sous_categorie)

        for naf_div in (entry.get("naf_divisions") or []):
            token = str(naf_div)
            if token:
                update_max(max_by_division, token, seuil_num, cle_activite, categorie, sous_categorie)

    payload = {
        "metadata": {
            "generated_at": datetime.now(timezone.utc).isoformat(),
            "source": str(SRC.relative_to(ROOT)),
            "zone_climatique": ZONE,
            "altitude": ALTITUDE,
            "rule": "max(seuil_2030) among activities matching the token (naf_codes / naf_prefixes / naf_divisions). naf_any is ignored.",
            "note": "Extraction best-effort; the NAF hints in the annex are indicative only.",
        },
        "naf_codes": dict(sorted(max_by_code.items())),
        "naf_prefixes": dict(sorted(max_by_prefix.items())),
        "naf_divisions": dict(sorted(max_by_division.items())),
    }

    OUT.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"Wrote: {OUT}")
    print(
        f"naf_codes={len(max_by_code)} naf_prefixes={len(max_by_prefix)} naf_divisions={len(max_by_division)}"
    )


if __name__ == "__main__":
    main()

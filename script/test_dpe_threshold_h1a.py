#!/usr/bin/env python3
"""Quick sanity-check: compare one DPE record to a VA (valeurs absolues) threshold.

This is a best-effort comparison:
- VA thresholds are energy final (kWhEF/m²/an).
- DPE CSV provides kWhEP/m²/an (primary) and also final energy totals per vector.
We compute an approximate kWhEF/m²/an as:
  (conso_ef_energie_n1 + conso_ef_energie_n2 + conso_ef_energie_n3) / surface_utile
Then compare to the VA threshold for H1a and a chosen altitude class.

Usage:
  python3 script/test_dpe_threshold_h1a.py --dpe-id 91 \
    --cle-activite bureaux_service_public_banque__bureaux_services_publics_banq_ues_valeur_par_defaut \
    --altitude '<400m'

Or: pick the activity from a NAF code (indicative mapping from the annex):
  python3 script/test_dpe_threshold_h1a.py --dpe-id 91 --naf 47.11D --altitude '<400m'

If no args are provided, it uses the first DPE row in the DB.
"""

from __future__ import annotations

import argparse
import json
import re
import sqlite3
import unicodedata
from pathlib import Path

APP_ROOT = Path(__file__).resolve().parents[1]
DB_PATH = APP_ROOT / "storage" / "development.sqlite3"
THRESHOLDS_PATH = APP_ROOT / "data" / "seuils_valeurs_absolues.json"


def parse_float(value: str | None) -> float | None:
    if value is None:
        return None
    s = str(value).strip()
    if not s:
        return None
    # Normalize comma decimals
    s = s.replace("\u202f", " ").replace(" ", "")
    s = s.replace(",", ".")
    try:
        return float(s)
    except ValueError:
        return None


def slugify(value: str) -> str:
    value = (value or "").strip().lower()
    value = unicodedata.normalize("NFKD", value)
    value = value.encode("ascii", "ignore").decode("ascii")
    value = value.replace("'", " ").replace("’", " ")
    value = re.sub(r"[^a-z0-9]+", "_", value)
    value = re.sub(r"_+", "_", value).strip("_")
    return value


def normalize_naf_code(code: str | None) -> str | None:
    s = re.sub(r"[^0-9A-Z]", "", (code or "").upper())
    return s or None


def load_thresholds_data() -> dict:
    with THRESHOLDS_PATH.open("r", encoding="utf-8") as f:
        return json.load(f)


def is_valeur_par_defaut(entry: dict) -> bool:
    return "valeur_par_defaut" in slugify(entry.get("sous_categorie") or "")


def naf_match_score(entry: dict, naf: str) -> tuple[float, str]:
    """Return a (score, match_type) pair for a given thresholds entry."""
    naf_codes = entry.get("naf_codes") or []
    naf_prefixes = entry.get("naf_prefixes") or []
    naf_divisions = entry.get("naf_divisions") or []

    if naf in naf_codes:
        return 3.0, "code"

    if len(naf) >= 4 and naf[:4] in naf_prefixes:
        return 2.0, "prefix"

    if len(naf) >= 2 and naf[:2] in naf_divisions:
        return 1.0, "division"

    if entry.get("naf_any"):
        # Used for categories like Bureaux, which can apply to any NAF.
        return 0.5, "any"

    return 0.0, "none"


def pick_cle_activite_for_naf(data: dict, naf_code: str) -> tuple[str | None, dict]:
    naf = normalize_naf_code(naf_code)
    if not naf:
        return None, {"naf": None, "match_type": "none", "score": 0.0, "candidates": []}

    candidates = []
    for cle, entry in (data.get("seuils") or {}).items():
        score, match_type = naf_match_score(entry, naf)
        if score <= 0:
            continue
        candidates.append({
            "cle_activite": cle,
            "score": score,
            "match_type": match_type,
            "valeur_par_defaut": is_valeur_par_defaut(entry),
            "categorie_activite": entry.get("categorie_activite"),
            "sous_categorie": entry.get("sous_categorie"),
        })

    candidates.sort(
        key=lambda c: (
            -float(c["score"]),
            -int(bool(c["valeur_par_defaut"])),
            str(c["cle_activite"]),
        )
    )

    best = candidates[0] if candidates else None
    return (
        (best["cle_activite"] if best else None),
        {
            "naf": naf,
            "match_type": (best["match_type"] if best else "none"),
            "score": (best["score"] if best else 0.0),
            "candidates": candidates[:10],
        },
    )


def load_threshold(data: dict, cle_activite: str, altitude: str) -> dict | None:
    entry = (data.get("seuils") or {}).get(cle_activite)
    if not entry:
        return None

    for s in entry.get("seuils_2030", []):
        if s.get("altitude") == altitude and s.get("zone_climatique") == "H1a":
            return {
                "categorie_activite": entry.get("categorie_activite"),
                "sous_categorie": entry.get("sous_categorie"),
                "seuil_2030": s.get("seuil_2030"),
                "cvc": s.get("cvc"),
                "use_etalon": s.get("use_etalon"),
            }

    # For no-CVC entries, altitude can be None.
    if altitude in ("", None, "null"):
        s0 = (entry.get("seuils_2030") or [None])[0]
        if s0:
            return {
                "categorie_activite": entry.get("categorie_activite"),
                "sous_categorie": entry.get("sous_categorie"),
                "seuil_2030": s0.get("seuil_2030"),
                "cvc": s0.get("cvc"),
                "use_etalon": s0.get("use_etalon"),
            }

    return None


def fetch_dpe(dpe_id: int | None) -> dict | None:
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    cur = conn.cursor()

    if dpe_id is None:
        cur.execute(
            """
            select id, numero_dpe, date_etablissement_dpe, etiquette_dpe,
                   surface_utile, conso_kwhep_m2_an,
                   conso_ef_energie_n1, conso_ef_energie_n2, conso_ef_energie_n3,
                   adresse_ban, nom_commune_ban, code_postal_ban, code_departement_ban
            from dpe_tertiaires
            order by id asc
            limit 1
            """
        )
    else:
        cur.execute(
            """
            select id, numero_dpe, date_etablissement_dpe, etiquette_dpe,
                   surface_utile, conso_kwhep_m2_an,
                   conso_ef_energie_n1, conso_ef_energie_n2, conso_ef_energie_n3,
                   adresse_ban, nom_commune_ban, code_postal_ban, code_departement_ban
            from dpe_tertiaires
            where id = ?
            limit 1
            """,
            (dpe_id,),
        )

    row = cur.fetchone()
    conn.close()
    return dict(row) if row else None


def compute_kwh_ef_per_m2(dpe: dict) -> float | None:
    surface = parse_float(dpe.get("surface_utile"))
    if not surface or surface <= 0:
        return None

    ef1 = parse_float(dpe.get("conso_ef_energie_n1")) or 0.0
    ef2 = parse_float(dpe.get("conso_ef_energie_n2")) or 0.0
    ef3 = parse_float(dpe.get("conso_ef_energie_n3")) or 0.0
    total = ef1 + ef2 + ef3
    if total <= 0:
        return None

    return total / surface


def main() -> None:
    if not DB_PATH.exists():
        raise SystemExit(f"DB not found: {DB_PATH}")
    if not THRESHOLDS_PATH.exists():
        raise SystemExit(f"Thresholds JSON not found: {THRESHOLDS_PATH}")

    parser = argparse.ArgumentParser()
    parser.add_argument("--dpe-id", type=int, default=None)
    parser.add_argument("--naf", type=str, default=None, help="Code NAF (ex: 47.11D ou 4711D)")
    parser.add_argument(
        "--cle-activite",
        type=str,
        default="bureaux_service_public_banque__bureaux_services_publics_banq_ues_valeur_par_defaut",
        help="Clé activité (ignore si --naf est fourni)",
    )
    parser.add_argument("--altitude", type=str, default="<400m")
    args = parser.parse_args()

    data = load_thresholds_data()

    dpe = fetch_dpe(args.dpe_id)
    if not dpe:
        raise SystemExit("DPE record not found")

    cle_activite = args.cle_activite
    naf_debug = None
    if args.naf:
        cle_activite, naf_debug = pick_cle_activite_for_naf(data, args.naf)
        if not cle_activite:
            raise SystemExit("Impossible de déterminer une clé activité depuis ce code NAF.")

    threshold = load_threshold(data, cle_activite, args.altitude)
    if not threshold:
        raise SystemExit("Threshold not found for given cle_activite/altitude")

    kwh_ef_m2 = compute_kwh_ef_per_m2(dpe)
    kwh_ep_m2 = parse_float(dpe.get("conso_kwhep_m2_an"))

    print("=" * 80)
    print("DPE")
    print("- id:", dpe.get("id"))
    print("- numero_dpe:", dpe.get("numero_dpe"))
    print("- date_etablissement_dpe:", dpe.get("date_etablissement_dpe"))
    print("- etiquette_dpe:", dpe.get("etiquette_dpe"))
    print("- adresse:", dpe.get("adresse_ban"))
    print("- commune:", dpe.get("nom_commune_ban"))
    print("- dept:", dpe.get("code_departement_ban"))
    print("- surface_utile:", dpe.get("surface_utile"))
    print("- conso_kwhep_m2_an (kWhEP/m²/an):", dpe.get("conso_kwhep_m2_an"))
    print(
        "- conso_ef_energie_n1..n3 (kWhEF/an):",
        dpe.get("conso_ef_energie_n1"),
        dpe.get("conso_ef_energie_n2"),
        dpe.get("conso_ef_energie_n3"),
    )
    print("- approx conso EF (kWhEF/m²/an):", f"{kwh_ef_m2:.1f}" if kwh_ef_m2 else "N/A")

    print("\n" + "=" * 80)
    print("Seuil VA (H1a)")
    if args.naf and naf_debug:
        print("- NAF:", naf_debug.get("naf"), f"(match: {naf_debug.get('match_type')}, score={naf_debug.get('score')})")
        if len(naf_debug.get("candidates") or []) > 1:
            print(f"- candidats (top {len(naf_debug.get('candidates') or [])}):")
            for c in naf_debug.get("candidates") or []:
                label = f"{c.get('categorie_activite')} / {c.get('sous_categorie')}"
                vpd = " (valeur par défaut)" if c.get("valeur_par_defaut") else ""
                print(f"  - {c.get('cle_activite')}  [{c.get('match_type')} score={c.get('score')}] {label}{vpd}")
    print("- cle_activite:", cle_activite)
    print("- categorie:", threshold.get("categorie_activite"))
    print("- sous_categorie:", threshold.get("sous_categorie"))
    print("- altitude:", args.altitude)
    print("- seuil_2030 (kWhEF/m²/an):", threshold.get("seuil_2030"))
    print("  (CVC:", threshold.get("cvc"), "+ USE:", threshold.get("use_etalon"), ")")

    print("\n" + "=" * 80)
    if kwh_ef_m2 is None:
        print("Résultat: impossible de comparer (conso EF par m² indisponible).")
        if kwh_ep_m2 is not None:
            print("Note: on a conso_kwhep_m2_an (kWhEP/m²/an) mais les seuils VA sont en énergie finale.")
        return

    ok = kwh_ef_m2 <= float(threshold.get("seuil_2030"))
    print("Comparaison (approx):", f"{kwh_ef_m2:.1f}", "<=", threshold.get("seuil_2030"), "?", "OK" if ok else "NON")
    print("Hypothèses: zone climatique = H1a, altitude =", args.altitude)
    print("Avertissement: la conso EF est estimée depuis conso_ef_energie_n1..n3 / surface_utile.")


if __name__ == "__main__":
    main()

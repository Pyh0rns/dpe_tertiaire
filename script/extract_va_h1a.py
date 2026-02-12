#!/usr/bin/env python3
# Extract Eco Energie Tertiaire "valeurs absolues" (Annexe I) thresholds for zone H1a only
# from the raw-line CSV export.

import csv
import json
import re
import unicodedata
from datetime import datetime, timezone
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "db" / "data" / "seuils_decret_tertiaire_annexe_i.csv"
OUT = Path(__file__).resolve().parents[1] / "data" / "seuils_valeurs_absolues.json"

REFERENCE_ARRETE = "Arrêté Valeurs absolues VI (Annexe I, 01/08/2025)"
ZONE = "H1a"

ALT_PATTERNS = [
    (re.compile(r"^Altitude\s*<\s*400\s*m", re.I), "<400m"),
    (re.compile(r"^400\s*m\s*≤\s*Altitude\s*<\s*800\s*m", re.I), "400-800m"),
    (re.compile(r"^800\s*m\s*≤\s*Altitude\s*<\s*1200\s*m", re.I), "800-1200m"),
    (re.compile(r"^1200\s*m\s*≤\s*Altitude\s*<\s*1600\s*m", re.I), "1200-1600m"),
    (re.compile(r"^Altitude\s*≥\s*1600\s*m", re.I), ">=1600m"),
]

CATEGORY_RE = re.compile(r"^(\d{1,3})\)\s+(.+)$")
# NAF codes are often written like "82.11Z" but PDF extraction can introduce spaces like "6 3.11Z" or "63.11 Z".
NAF_CODE_RE = re.compile(r"\b(\d\s*\d\s*\.\s*\d\s*\d)\s*([A-Z])?\b(?!\.)")
NAF_RANGE_RE = re.compile(r"\b(\d{2})\s*-\s*xx\b", re.I)
NAF_ALL_DIVISIONS_RE = re.compile(r"tous\s+les\s+codes\s+naf.*divisions\s+0?1\s*[àa]\s*96", re.I)


def clean(s: str) -> str:
    return re.sub(r"\s+", " ", (s or "").strip())


def slugify(value: str) -> str:
    value = (value or "").strip().lower()
    value = unicodedata.normalize("NFKD", value)
    value = value.encode("ascii", "ignore").decode("ascii")
    value = value.replace("'", " ").replace("’", " ")
    value = re.sub(r"[^a-z0-9]+", "_", value)
    value = re.sub(r"_+", "_", value).strip("_")
    return value


def extract_category(line: str) -> str | None:
    m = CATEGORY_RE.match(line)
    if not m:
        return None
    num = int(m.group(1))
    if num > 200:
        return None
    return m.group(2)


def extract_subcategory(line: str) -> str | None:
    if "Sous-catégorie" not in line and "Sous categorie" not in line and "Sous-categorie" not in line:
        return None

    # Prefer smart quotes content
    m = re.search(r"“([^”]+)”,?", line)
    if m:
        return clean(m.group(1))

    # Fallback: opening smart quote without closing one
    m = re.search(r"“(.+)$", line)
    if m:
        return clean(m.group(1).strip('»"'))

    # Straight quotes fallback
    m = re.search(r"\"([^\"]+)\"", line)
    if m:
        return clean(m.group(1))

    return None


def altitude_class(line: str) -> str | None:
    for rx, label in ALT_PATTERNS:
        if rx.search(line):
            return label
    return None


def parse_h1a_from_altitude_line(line: str) -> int | None:
    # Typical pattern: "... Référence 100 m 57 66 62 ..."
    m = re.search(r"Référence\s+[0-9\s]+\s*m\s+(.*)$", line)
    if m:
        tail = clean(m.group(1))
    else:
        # Fallback: tail after last 'm'
        parts = line.split("m")
        tail = clean(parts[-1]) if len(parts) > 1 else ""

    m2 = re.search(r"(\d{1,4})", tail)
    return int(m2.group(1)) if m2 else None


def parse_use_etalon(line: str) -> int | None:
    m = re.search(r"USE\s+étalon\s*=\s*([0-9][0-9\s]*)\s*kWh/m²/an", line)
    if not m:
        return None
    return int(m.group(1).replace(" ", ""))


def parse_use_etalon_equals_line(line: str) -> int | None:
    m = re.search(r"=\s*([0-9][0-9\s]*)\s*kWh/m²/an", line)
    if not m:
        return None
    return int(m.group(1).replace(" ", ""))


def parse_part_use_variable(line: str) -> float | None:
    m = re.search(r"Part_USE_variable\s*=?\s*([0-9]+[\.,][0-9]+)", line)
    if not m:
        return None
    return float(m.group(1).replace(",", "."))


def looks_like_no_cvc(line: str) -> bool:
    # Handles split words like "composan te"
    l = line.lower()
    return ("pas" in l and "cvc" in l and "compos" in l)


def _normalize_naf_token(token: str) -> str:
    return re.sub(r"[^0-9A-Z]", "", (token or "").upper())


def parse_naf_hints(line: str) -> tuple[list[str], list[str], list[str]]:
    """Extract indicative NAF hints from a raw line.

    Returns:
      - naf_codes: full codes like 82.11Z -> 8211Z
      - naf_prefixes: 4-digit prefixes like 96.01 -> 9601
      - naf_divisions: 2-digit divisions from patterns like 46-xx
    """
    naf_codes: set[str] = set()
    naf_prefixes: set[str] = set()
    naf_divisions: set[str] = set()

    for m in NAF_CODE_RE.finditer(line):
        base = (m.group(1) or "").replace(" ", "")
        letter = (m.group(2) or "").upper()
        normalized = _normalize_naf_token(f"{base}{letter}")
        if len(normalized) == 5 and normalized[-1].isalpha():
            naf_codes.add(normalized)
        elif len(normalized) == 4 and normalized.isdigit():
            naf_prefixes.add(normalized)

    for m in NAF_RANGE_RE.finditer(line):
        div = _normalize_naf_token(m.group(1))
        if len(div) == 2 and div.isdigit():
            naf_divisions.add(div)

    return sorted(naf_codes), sorted(naf_prefixes), sorted(naf_divisions)


def apply_naf_hints(target: dict, line: str) -> None:
    if NAF_ALL_DIVISIONS_RE.search(line):
        target["naf_any"] = True

    codes, prefixes, divisions = parse_naf_hints(line)
    target["naf_codes"].update(codes)
    target["naf_prefixes"].update(prefixes)
    target["naf_divisions"].update(divisions)


def main() -> None:
    if not SRC.exists():
        raise SystemExit(f"Source file not found: {SRC}")

    # Read all cleaned lines in order
    lines: list[str] = []
    with SRC.open("r", encoding="utf-8", errors="ignore", newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            line = clean(row.get("raw_line", ""))
            if line:
                lines.append(line)

    records: list[dict] = []
    current_category: str | None = None
    current: dict | None = None
    category_hints: dict[str, dict] = {}
    pending_use = False

    for line in lines:
        cat = extract_category(line)
        if cat:
            if current:
                records.append(current)
                current = None
            current_category = cat
            category_hints.setdefault(
                current_category,
                {
                    "naf_codes": set(),
                    "naf_prefixes": set(),
                    "naf_divisions": set(),
                    "naf_any": False,
                },
            )
            pending_use = False
            continue

        sub = extract_subcategory(line)
        if sub:
            if current:
                records.append(current)

            hints = category_hints.get(current_category or "") or {
                "naf_codes": set(),
                "naf_prefixes": set(),
                "naf_divisions": set(),
                "naf_any": False,
            }

            current = {
                "categorie_activite": current_category,
                "sous_categorie": sub,
                "zone_climatique": ZONE,
                "cvc_h1a": {},
                "use_etalon": None,
                "part_use_variable": None,
                "no_cvc": False,
                "formule_de_modulation": None,
                # NAF hints are indicative only (annex says they are non exhaustive).
                "naf_codes": set(hints["naf_codes"]),
                "naf_prefixes": set(hints["naf_prefixes"]),
                "naf_divisions": set(hints["naf_divisions"]),
                "naf_any": bool(hints.get("naf_any")),
            }
            pending_use = False
            continue

        if current is None:
            # Collect category-level NAF hints (some categories list codes before the first sub-category).
            if current_category:
                hints = category_hints.setdefault(
                    current_category,
                    {
                        "naf_codes": set(),
                        "naf_prefixes": set(),
                        "naf_divisions": set(),
                        "naf_any": False,
                    },
                )
                apply_naf_hints(hints, line)
            continue

        # Collect subcategory-level NAF hints.
        apply_naf_hints(current, line)

        if looks_like_no_cvc(line):
            current["no_cvc"] = True

        alt = altitude_class(line)
        if alt:
            val = parse_h1a_from_altitude_line(line)
            if val is not None:
                current["cvc_h1a"][alt] = val
            continue

        # USE etalon (normal or split across lines)
        if current["use_etalon"] is None:
            use_val = parse_use_etalon(line)
            if use_val is not None:
                current["use_etalon"] = use_val
                pending_use = False
            else:
                # remember that next line may contain "= 68 kWh/m²/an"
                if "USE étalon" in line and "kWh/m²/an" not in line:
                    pending_use = True
                elif pending_use and "kWh/m²/an" in line:
                    use_val2 = parse_use_etalon_equals_line(line)
                    if use_val2 is not None:
                        current["use_etalon"] = use_val2
                        pending_use = False

        if current["part_use_variable"] is None:
            pv = parse_part_use_variable(line)
            if pv is not None:
                current["part_use_variable"] = pv

        if current["formule_de_modulation"] is None and "USE modul" in line and "=" in line:
            current["formule_de_modulation"] = line

    if current:
        records.append(current)

    # Build JSON structure
    out: dict[str, dict] = {}

    for rec in records:
        cat = rec.get("categorie_activite") or ""
        sub = rec.get("sous_categorie") or ""
        cle = f"{slugify(cat)}__{slugify(sub)}"

        use_etalon = rec.get("use_etalon")
        cvc = rec.get("cvc_h1a") or {}
        no_cvc = bool(rec.get("no_cvc"))
        naf_codes = sorted(list(rec.get("naf_codes") or []))
        naf_prefixes = sorted(list(rec.get("naf_prefixes") or []))
        naf_divisions = sorted(list(rec.get("naf_divisions") or []))
        naf_any = bool(rec.get("naf_any"))

        seuils = []
        if isinstance(use_etalon, int):
            if cvc:
                for alt, cvc_val in cvc.items():
                    seuils.append({
                        "zone_climatique": ZONE,
                        "altitude": alt,
                        "cvc": cvc_val,
                        "use_etalon": use_etalon,
                        "seuil_2030": cvc_val + use_etalon,
                    })
            else:
                # No CVC table found; if explicitly noted, treat CVC as 0.
                seuils.append({
                    "zone_climatique": None if no_cvc else ZONE,
                    "altitude": None,
                    "cvc": 0 if no_cvc else None,
                    "use_etalon": use_etalon,
                    "seuil_2030": use_etalon,
                })

        comment_parts = []
        if no_cvc:
            comment_parts.append("Pas de composante CVC (consommation 100% USE)")
        else:
            comment_parts.append("Seuil Cabs (étalon) = CVC(zone/altitude) + USE étalon")
            comment_parts.append("USE modulable selon les indicateurs d’intensité d’usage (OPERAT)")

        out[cle] = {
            "categorie_activite": cat,
            "sous_categorie": sub,
            "seuils_2030": seuils,
            "reference_arrete": REFERENCE_ARRETE,
            "commentaire": "; ".join(comment_parts),
            "cle_activite": cle,
            "type_calcul": "CVC + USE" if not no_cvc else "USE",
            "formule_de_modulation": rec.get("formule_de_modulation"),
            "naf_codes": naf_codes,
            "naf_prefixes": naf_prefixes,
            "naf_divisions": naf_divisions,
            "naf_any": naf_any,
        }

    payload = {
        "metadata": {
            "generated_at": datetime.now(timezone.utc).isoformat(),
            "source": str(SRC.relative_to(Path(__file__).resolve().parents[1])),
            "zone_climatique": ZONE,
            "reference_arrete": REFERENCE_ARRETE,
            "note": "Extraction best-effort depuis un export ligne-à-ligne du PDF. Les valeurs couvrent uniquement la zone H1a; d’autres zones/climats ne sont pas extraites ici.",
        },
        "seuils": out,
    }

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")

    print(f"Wrote: {OUT}")
    print(f"Records: {len(records)}  Keys: {len(out)}")


if __name__ == "__main__":
    main()

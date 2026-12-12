#!/usr/bin/env python3
"""
Read the locked .set files you saved in MT5 and merge their values into tools/locked.json (market -> preset -> pass).
Then run  python tools\\make_sets.py --market <m> --mt5 <folder>  to generate the next pass's range sets.

Usage (repo root):
    python tools\\import_locked.py --market US500 --mt5 "C:\\Users\\RBTG V2\\AppData\\Roaming\\MetaQuotes\\Terminal\\FED78DF8B446D48AE2B18D6F2CB285A6\\MQL5\\Profiles\\Tester\\S03_FBX9_FractalBreakout"

Expected files:  <profile>\\<market>\\PASS_n\\Locked\\P#_passN_locked.set
"""
import argparse
import json
import pathlib
import re

import fbx9_common as c

root = c.root
KEYS = {1: {"InpSideMode": "side", "InpOvrRight": "right", "InpOvrLeft": "left"},
        2: {"InpMulSL": "sl", "InpMulTP": "tp", "InpMulBE": "be", "InpMulSalvage": "salv"},
        3: {"InpMulOffset": "off", "InpMulExpiry": "exp", "InpSessionStartHour": "sess"},
        4: {"InpMulSL": "sl", "InpMulSalvage": "salv", "InpMulTrail": "trail", "InpMaxHoldHours": "hold"}}


def read_set(path):
    raw = path.read_bytes()
    text = ""
    for enc in ("utf-16", "utf-8-sig", "cp1252"):
        try:
            text = raw.decode(enc)
            if "Inp" in text:
                break
        except UnicodeDecodeError:
            continue
    d, optimized = {}, []
    for line in text.splitlines():
        if "=" not in line:
            continue
        name, rest = line.split("=", 1)
        parts = rest.split("||")
        d[name.strip()] = parts[0].strip()
        if len(parts) >= 5 and parts[4].strip().upper() == "Y":
            optimized.append(name.strip())
    return d, optimized


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--market", required=True, help="market key from tools/markets.json")
    ap.add_argument("--mt5", required=True)
    a = ap.parse_args()
    if "<" in a.mt5 or ">" in a.mt5:
        raise SystemExit("ERROR: replace the <placeholder> with your real folder path.")
    mk = c.get_market(a.market)
    base = pathlib.Path(a.mt5) / a.market
    if not base.exists():
        raise SystemExit(f"ERROR: folder not found: {base}")
    found = 0
    lj = root / "tools" / "locked.json"
    allm = json.loads(lj.read_text()) if lj.exists() else {}
    locked = allm.setdefault(a.market, {})
    for ps in (1, 2, 3, 4):
        folder = base / f"PASS_{ps}" / "Locked"
        if not folder.exists():
            continue
        for f in sorted(folder.glob(f"P*_pass{ps}_locked.set")):
            m = re.match(r"P(\d)_pass\d_locked\.set", f.name)
            if not m:
                continue
            p = m.group(1)
            vals, opt = read_set(f)
            warns = []
            ons = [i for i in range(1, 10) if vals.get(f"InpUseP{i}", "false").lower() == "true"]
            if ons != [int(p)]:
                warns.append(f"enabled presets are {ons}, expected only [{p}]")
            if opt:
                warns.append("optimization ticks still set on: " + ", ".join(opt))
            if vals.get("InpExportCSV", "false").lower() == "true":
                warns.append("InpExportCSV is true")
            if vals.get("InpAssetID") and int(float(vals["InpAssetID"])) != mk["asset"]:
                warns.append(f"InpAssetID {vals['InpAssetID']} does not match market {a.market} (asset {mk['asset']})")
            es = vals.get("InpExpectedSymbol", "")
            if es and es.upper() != mk["symbol"].upper():
                warns.append(f"InpExpectedSymbol '{es}' does not match market symbol '{mk['symbol']}'")
            out = {}
            for name, key in KEYS[ps].items():
                if name not in vals:
                    warns.append(f"{name} missing")
                    continue
                v = float(vals[name])
                out[key] = int(round(v)) if key in c.INTS else v
            found += 1
            locked.setdefault(p, {})[f"pass{ps}"] = out
            print(f"{a.market} P{p} pass{ps}: {out}" + ("   WARN: " + "; ".join(warns) if warns else ""))
    if found == 0:
        raise SystemExit(f"ERROR: no P#_passN_locked.set files found under {base}\\PASS_n\\Locked.")
    lj.write_text(json.dumps(allm, indent=2) + "\n")
    print(f"updated {lj} ({a.market}) from {found} locked sets")


if __name__ == "__main__":
    main()

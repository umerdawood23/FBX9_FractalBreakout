#!/usr/bin/env python3
"""
Read the locked .set files you saved in MT5 and merge their values into tools/locked.json.
Then run  python tools\\make_sets.py --mt5 <folder>  to generate the next pass's range sets.

Usage (repo root):
    python tools\\import_locked.py --mt5 "C:\\Users\\<you>\\AppData\\Roaming\\MetaQuotes\\Terminal\\<id>\\MQL5\\Profiles\\Tester\\S03_FBX9_FractalBreakout"

Expected files:  PASS_1\\Locked\\P#_pass1_locked.set, PASS_2\\Locked\\P#_pass2_locked.set, PASS_3\\Locked\\P#_pass3_locked.set
"""
import argparse, json, pathlib, re

root = pathlib.Path(__file__).resolve().parents[1]
KEYS = {1: {"InpSideMode": "side", "InpOvrRight": "right", "InpOvrLeft": "left"},
        2: {"InpMulSL": "sl", "InpMulTP": "tp", "InpMulBE": "be", "InpMulSalvage": "salv"},
        3: {"InpMulOffset": "off", "InpMulExpiry": "exp", "InpSessionStartHour": "sess"},
        4: {"InpMulSL": "sl", "InpMulSalvage": "salv", "InpMulTrail": "trail", "InpMaxHoldHours": "hold"}}
INTS = {"side", "right", "left", "sess", "hold"}


def read_set(path):
    raw = path.read_bytes()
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
    ap.add_argument("--mt5", required=True)
    a = ap.parse_args()
    if "<" in a.mt5 or ">" in a.mt5:
        raise SystemExit("ERROR: replace the <placeholder> with your real folder path.")
    base = pathlib.Path(a.mt5)
    if not base.exists():
        raise SystemExit(f"ERROR: folder not found: {base}")
    found = 0
    lj = root / "tools" / "locked.json"
    locked = json.loads(lj.read_text()) if lj.exists() else {}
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
            out = {}
            for name, key in KEYS[ps].items():
                if name not in vals:
                    warns.append(f"{name} missing")
                    continue
                v = float(vals[name])
                out[key] = int(round(v)) if key in INTS else v
            found += 1
            locked.setdefault(p, {})[f"pass{ps}"] = out
            print(f"P{p} pass{ps}: {out}" + ("   WARN: " + "; ".join(warns) if warns else ""))
    if found == 0:
        raise SystemExit("ERROR: no P#_passN_locked.set files found under PASS_n\\Locked in that folder.")
    lj.write_text(json.dumps(locked, indent=2))
    print(f"updated {lj} from {found} locked sets")


if __name__ == "__main__":
    main()

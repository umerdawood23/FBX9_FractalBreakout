#!/usr/bin/env python3
"""
Generate MT5 .set files for every optimization pass, straight from the EA's input list.

Usage (repo root):
    python tools\\make_sets.py
    python tools\\make_sets.py --mt5 "C:\\Users\\<you>\\AppData\\Roaming\\MetaQuotes\\Terminal\\<id>\\MQL5\\Profiles\\Tester\\S03_FBX9_FractalBreakout"

Passes (3 optimized inputs each, coarse grids):
    1  side, Right, Left                      (OHLC is fine - shape only)
    2  exit core: TP, BE + (SL or Salvage)    (REAL TICKS)   live pair chosen per preset: if salvage trigger < SL then salvage is
                                                              the loss control and SL is inert, so SL is tested in Pass 4 instead
    3  entry: offset, expiry, session start   (REAL TICKS)
    4  the left-over of Pass 2 + trail + max hold hours (REAL TICKS)
Layout: PASS_n\\Ranges\\passN_P#_range.set and PASS_n\\Locked\\P#_passN_locked.set
Edit tools/locked.json (or run tools\\import_locked.py) after each pass, then re-run this script.
"""
import argparse, json, re, shutil, pathlib

root = pathlib.Path(__file__).resolve().parents[1]
src = (root / "mql5" / "FBX9_FractalBreakout.mq5").read_text(encoding="utf-8")

enums = {}
for m in re.finditer(r"enum\s+(\w+)\s*\{(.*?)\};", src, re.S):
    body = re.sub(r"//.*", "", m.group(2))
    nxt, d = 0, {}
    for item in [x.strip() for x in body.split(",") if x.strip()]:
        if "=" in item:
            k, v = [t.strip() for t in item.split("=")]
            nxt = int(v)
        else:
            k = item
        d[k] = nxt
        nxt += 1
    enums[m.group(1)] = d
TF = {"PERIOD_M1": 1, "PERIOD_M5": 5, "PERIOD_M15": 15, "PERIOD_M30": 30, "PERIOD_H1": 16385,
      "PERIOD_H4": 16388, "PERIOD_D1": 16408}

inputs = []
for m in re.finditer(r"input\s+(?!group)(\w+)\s+(\w+)\s*=\s*([^;]+);", src):
    typ, name, val = m.group(1), m.group(2), m.group(3).strip()
    if typ in enums:
        val = str(enums[typ][val])
    elif typ == "ENUM_TIMEFRAMES":
        val = str(TF[val])
    elif val.startswith('"'):
        val = val.strip('"')
    inputs.append((typ, name, val))

NAME = {"side": "InpSideMode", "right": "InpOvrRight", "left": "InpOvrLeft",
        "sl": "InpMulSL", "tp": "InpMulTP", "be": "InpMulBE", "salv": "InpMulSalvage", "trail": "InpMulTrail",
        "off": "InpMulOffset", "exp": "InpMulExpiry", "sess": "InpSessionStartHour", "hold": "InpMaxHoldHours"}
DEFAULT = {"sl": 1.0, "tp": 1.0, "be": 1.0, "salv": 1.0, "trail": 1.0, "off": 1.0, "exp": 1.0, "sess": 0, "hold": 0}
M = (0.6, 0.4, 1.4)
RANGES = {"sl": M, "tp": M, "be": M, "salv": M, "trail": M,
          "off": (0.5, 0.5, 1.5), "exp": (0.5, 0.5, 1.5), "sess": (0, 2, 4), "hold": (0, 48, 96)}

# Source preset stop-loss % and salvage-trigger % (decide which one is the live loss control)
SL_PCT = {1: 3.00, 2: 0.50, 3: 0.30, 4: 0.44, 5: 2.00, 6: 4.20, 7: 0.87, 8: 0.68, 9: 2.00}
SALV_PCT = {1: 0.80, 2: 0.80, 3: 0.50, 4: 0.90, 5: 0.70, 6: 0.80, 7: 1.10, 8: 0.70, 9: 1.00}

# Pass 1 ranges per preset: (Right start/step/stop, Left start/step/stop, source R, source L)
P1 = {1: ((1, 1, 5), (17, 4, 33), 3, 25), 2: ((1, 1, 5), (9, 3, 21), 3, 15), 3: ((1, 1, 3), (3, 2, 11), 2, 7),
      4: ((4, 2, 12), (6, 3, 18), 8, 12), 5: ((11, 4, 27), (22, 4, 38), 19, 30), 6: ((17, 4, 33), (17, 4, 33), 25, 25),
      7: ((15, 4, 31), (17, 4, 33), 23, 25), 8: ((12, 4, 28), (17, 4, 33), 20, 25), 9: ((3, 2, 11), (3, 2, 11), 5, 5)}


def pass_keys(p, ps):
    live = ["tp", "be", "salv"] if SALV_PCT[p] < SL_PCT[p] else ["sl", "tp", "be"]
    other = "sl" if "salv" in live else "salv"
    return {2: live, 3: ["off", "exp", "sess"], 4: [other, "trail", "hold"]}[ps]


def write_set(path, preset, values, optim):
    """values: {input name: value}; optim: {input name: (start, step, stop)}"""
    lines = []
    for typ, nm, val in inputs:
        v = val
        if nm.startswith("InpUseP") and len(nm) == 8:
            v = "true" if int(nm[-1]) == preset else "false"
        elif nm in ("InpShowPanel", "InpExportCSV"):
            v = "false"
        elif nm == "InpExtraCommissionPerLot":
            v = "7.0"
        if nm in values:
            v = str(values[nm])
        lines.append(f"{nm}={v}||{optim[nm][0]}||{optim[nm][1]}||{optim[nm][2]}||Y" if nm in optim else f"{nm}={v}")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(("\r\n".join(lines) + "\r\n").encode("utf-16"))   # UTF-16 LE + BOM, as MT5 writes


def locked_values(cfg, upto):
    vals = {}
    for k in range(1, upto + 1):
        for key, v in cfg.get(f"pass{k}", {}).items():
            vals[NAME[key]] = v
    return vals


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mt5", default=None, help="MT5 Tester profile folder to copy the PASS_* tree into")
    ap.add_argument("--overwrite-locked", action="store_true",
                    help="also overwrite existing Locked files in the MT5 folder (default: keep your saved ones)")
    a = ap.parse_args()
    if a.mt5 and ("<" in a.mt5 or ">" in a.mt5):
        raise SystemExit("ERROR: replace the <placeholder> with your real folder path.")
    out = root / "sets"
    for old in out.rglob("*.set"):
        old.unlink()
    locked = json.loads((root / "tools" / "locked.json").read_text())
    n = 0

    for p, (rr, ll, cr, cl) in P1.items():
        vals = {"InpOvrRight": cr, "InpOvrLeft": cl}
        opt = {"InpSideMode": (0, 1, 2), "InpOvrRight": rr, "InpOvrLeft": ll}
        write_set(out / "PASS_1" / "Ranges" / f"pass1_P{p}_range.set", p, vals, opt); n += 1

    for k, cfg in locked.items():
        p = int(k)
        for ps in (1, 2, 3, 4):
            if f"pass{ps}" not in cfg:
                continue
            vals = locked_values(cfg, ps)
            write_set(out / f"PASS_{ps}" / "Locked" / f"P{p}_pass{ps}_locked.set", p, vals, {}); n += 1
            nxt = ps + 1
            if nxt <= 4:
                keys = pass_keys(p, nxt)
                base = dict(vals)
                for key in keys:
                    base.setdefault(NAME[key], DEFAULT[key])
                opt = {NAME[key]: RANGES[key] for key in keys}
                write_set(out / f"PASS_{nxt}" / "Ranges" / f"pass{nxt}_P{p}_range.set", p, base, opt); n += 1
    print(f"wrote {n} set files under {out}")

    if a.mt5:
        dst = pathlib.Path(a.mt5)
        kept = 0
        for f in sorted(out.glob("PASS_*/*/*.set")):
            target = dst / f.relative_to(out)
            if target.exists() and f.parent.name == "Locked" and not a.overwrite_locked:
                kept += 1
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(f, target)
        print(f"copied sets to {dst} (kept {kept} existing Locked files; use --overwrite-locked to replace them)")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""
Generate MT5 .set files for every optimization pass of ONE market, straight from the EA's input list.

Usage (repo root):
    python tools\\make_sets.py --market US500
    python tools\\make_sets.py --market US500 --mt5 "C:\\Users\\RBTG V2\\AppData\\Roaming\\MetaQuotes\\Terminal\\FED78DF8B446D48AE2B18D6F2CB285A6\\MQL5\\Profiles\\Tester\\S03_FBX9_FractalBreakout"

Passes (3 optimized inputs each, coarse grids; CFG_GLOBAL, ONE preset at a time):
    1  side, Right, Left                      (OHLC is fine - shape only)
    2  exit core: TP, BE + (SL or Salvage)    (REAL TICKS)   live pair chosen per preset: if salvage trigger < SL then salvage is
                                                              the loss control and SL is inert, so SL is tested in Pass 4 instead
    3  entry: offset, expiry, session start   (REAL TICKS)
    4  the left-over of Pass 2 + trail + max hold hours (REAL TICKS)
Layout: sets\\<market>\\PASS_n\\Ranges\\passN_P#_range.set and sets\\<market>\\PASS_n\\Locked\\P#_passN_locked.set
(copied to <MT5 profile>\\<market>\\PASS_n\\...). Every set carries the market's asset id, lot, spread cap, cost buffer and
the expected-symbol guard from tools\\markets.json.
Edit tools/locked.json (or run tools\\import_locked.py --market <m>) after each pass, then re-run this script.
"""
import argparse
import json
import pathlib
import shutil

import fbx9_common as c

root = c.root

RANGES_M = (0.6, 0.4, 1.4)
RANGES = {"sl": RANGES_M, "tp": RANGES_M, "be": RANGES_M, "salv": RANGES_M, "trail": RANGES_M,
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


def locked_values(cfg, upto):
    vals = {}
    for k in range(1, upto + 1):
        for key, v in cfg.get(f"pass{k}", {}).items():
            vals[c.NAME[key]] = v
    return vals


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--market", required=True, help="market key from tools/markets.json (e.g. XAUUSD, US500)")
    ap.add_argument("--mt5", default=None, help="MT5 Tester profile folder to copy sets\\<market>\\PASS_* into")
    ap.add_argument("--sss", type=int, default=101, help="strategy id for tests (default 101)")
    ap.add_argument("--overwrite-locked", action="store_true",
                    help="also overwrite existing Locked files in the MT5 folder (default: keep your saved ones)")
    a = ap.parse_args()
    if a.mt5 and ("<" in a.mt5 or ">" in a.mt5):
        raise SystemExit("ERROR: replace the <placeholder> with your real folder path.")
    mk = c.get_market(a.market)
    inputs = c.parse_source()
    base_vals = c.market_values(mk, a.sss)
    out = root / "sets" / a.market
    if out.exists():
        for old in out.rglob("*.set"):
            old.unlink()
    locked = c.load_locked(a.market)
    n = 0

    for p, (rr, ll, cr, cl) in P1.items():
        ov = mk.get("p1_ranges", {}).get(str(p))     # per-market Pass 1 range override [[R start,step,stop],[L start,step,stop]]
        if ov:
            rr, ll = tuple(ov[0]), tuple(ov[1])
        vals = dict(base_vals, InpOvrRight=cr, InpOvrLeft=cl)
        opt = {"InpSideMode": (0, 1, 2), "InpOvrRight": rr, "InpOvrLeft": ll}
        c.write_set(out / "PASS_1" / "Ranges" / f"pass1_P{p}_range.set", inputs, vals, opt, enabled={p}); n += 1

    for k, cfg in locked.items():
        p = int(k)
        for ps in (1, 2, 3, 4):
            if f"pass{ps}" not in cfg:
                continue
            vals = dict(base_vals, **locked_values(cfg, ps))
            c.write_set(out / f"PASS_{ps}" / "Locked" / f"P{p}_pass{ps}_locked.set", inputs, vals, {}, enabled={p}); n += 1
            nxt = ps + 1
            if nxt <= 4:
                keys = pass_keys(p, nxt)
                base = dict(vals)
                for key in keys:
                    base.setdefault(c.NAME[key], c.DEFAULT[key])
                opt = {c.NAME[key]: RANGES[key] for key in keys}
                c.write_set(out / f"PASS_{nxt}" / "Ranges" / f"pass{nxt}_P{p}_range.set", inputs, base, opt, enabled={p}); n += 1
    print(f"{a.market}: wrote {n} set files under {out}")

    if a.mt5:
        dst = pathlib.Path(a.mt5) / a.market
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

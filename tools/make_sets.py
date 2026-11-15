#!/usr/bin/env python3
"""Generate MT5 .set files for optimization passes from the EA's own input list.
Run from the repo root:  python tools/make_sets.py   ->  sets/pass1_P1.set ... pass1_P9.set
"""
import re, pathlib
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

# preset: (Right start/step/stop, Left start/step/stop, centre R, centre L)
P = {1: ((1, 1, 5), (17, 4, 33), 3, 25), 2: ((1, 1, 5), (9, 3, 21), 3, 15), 3: ((1, 1, 3), (3, 2, 11), 2, 7),
     4: ((4, 2, 12), (6, 3, 18), 8, 12), 5: ((11, 4, 27), (22, 4, 38), 19, 30), 6: ((17, 4, 33), (17, 4, 33), 25, 25),
     7: ((15, 4, 31), (17, 4, 33), 23, 25), 8: ((12, 4, 28), (17, 4, 33), 20, 25), 9: ((3, 2, 11), (3, 2, 11), 5, 5)}

for p, (rr, ll, cr, cl) in P.items():
    lines = []
    for typ, name, val in inputs:
        v, opt = val, None
        if name.startswith("InpUseP") and len(name) == 8:
            v = "true" if int(name[-1]) == p else "false"
        elif name in ("InpShowPanel", "InpExportCSV"):
            v = "false"
        elif name == "InpExtraCommissionPerLot":
            v = "7.0"
        elif name == "InpSideMode":
            opt = (0, 1, 2)
        elif name == "InpOvrRight":
            v, opt = str(cr), rr
        elif name == "InpOvrLeft":
            v, opt = str(cl), ll
        lines.append(f"{name}={v}||{opt[0]}||{opt[1]}||{opt[2]}||Y" if opt else f"{name}={v}")
    out = root / "sets" / f"pass1_P{p}.set"
    out.write_bytes(("\r\n".join(lines) + "\r\n").encode("utf-16"))   # UTF-16 LE + BOM, as MT5 writes
    print("wrote", out.name, len(lines), "inputs")

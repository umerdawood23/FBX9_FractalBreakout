#!/usr/bin/env python3
"""
Shared helpers for make_sets.py, make_portfolio.py and import_locked.py.

- parses the EA source (enums + every `input` with its default),
- loads tools/markets.json and tools/locked.json (locked.json is keyed market -> preset -> pass),
- writes MT5 .set files (UTF-16 LE with BOM, as MT5 writes them).
"""
import json
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parents[1]
DEFAULT_EA = root / "mql5" / "FBX9_FractalBreakout_v0.13.mq5"

TF = {"PERIOD_M1": 1, "PERIOD_M5": 5, "PERIOD_M15": 15, "PERIOD_M30": 30, "PERIOD_H1": 16385,
      "PERIOD_H4": 16388, "PERIOD_D1": 16408}

# pass key -> global input name (CFG_GLOBAL workflow; unchanged since v0.11)
NAME = {"side": "InpSideMode", "right": "InpOvrRight", "left": "InpOvrLeft",
        "sl": "InpMulSL", "tp": "InpMulTP", "be": "InpMulBE", "salv": "InpMulSalvage", "trail": "InpMulTrail",
        "off": "InpMulOffset", "exp": "InpMulExpiry", "sess": "InpSessionStartHour", "hold": "InpMaxHoldHours"}
DEFAULT = {"side": 0, "right": 0, "left": 0, "sl": 1.0, "tp": 1.0, "be": 1.0, "salv": 1.0, "trail": 1.0,
           "off": 1.0, "exp": 1.0, "sess": 0, "hold": 0}
# pass key -> suffix of the per-preset slot input (InpP<n>_<suffix>), v0.13
SLOT = {"side": "Side", "right": "Right", "left": "Left", "sl": "SL", "tp": "TP", "be": "BE", "salv": "Salv",
        "off": "Off", "exp": "Exp", "sess": "Sess", "trail": "Trail", "hold": "Hold"}
INTS = {"side", "right", "left", "sess", "hold"}


def load_markets():
    return json.loads((root / "tools" / "markets.json").read_text())


def get_market(name):
    mk = load_markets()
    if name not in mk:
        sys.exit(f"ERROR: market '{name}' is not in tools/markets.json (known: {', '.join(mk)}). Add it there first.")
    return mk[name]


def load_locked(market):
    path = root / "tools" / "locked.json"
    data = json.loads(path.read_text()) if path.exists() else {}
    if data and all(k.isdigit() for k in data):
        sys.exit("ERROR: tools/locked.json is still in the old flat format (preset -> pass). "
                 'Wrap it as {"XAUUSD": {...}} (market -> preset -> pass).')
    return data.get(market, {})


def parse_source(ea_path=None):
    src = pathlib.Path(ea_path or DEFAULT_EA).read_text(encoding="utf-8")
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
    return inputs


def market_values(mk, sss=None):
    """Input overrides that depend on the market (asset id, symbol guard, lot, costs)."""
    v = {"InpAssetID": mk["asset"], "InpExpectedSymbol": mk["symbol"], "InpFixedLot": mk["lot"],
         "InpMaxSpreadPoints": mk["max_spread"], "InpExtraCommissionPerLot": mk["extra_commission"]}
    if sss is not None:
        v["InpStrategyID"] = sss
    return v


def write_set(path, inputs, values, optim=None, enabled=None, csv=False):
    """values: {input name: value}; optim: {input name: (start, step, stop)}; enabled: preset numbers whose
    InpUseP# is true (others false)."""
    optim = optim or {}
    lines = []
    for typ, nm, val in inputs:
        v = val
        if nm.startswith("InpUseP") and len(nm) == 8:
            v = "true" if int(nm[-1]) in enabled else "false"
        elif nm == "InpShowPanel":
            v = "false"
        elif nm == "InpExportCSV":
            v = "true" if csv else "false"
        if nm in values:
            v = str(values[nm])
        lines.append(f"{nm}={v}||{optim[nm][0]}||{optim[nm][1]}||{optim[nm][2]}||Y" if nm in optim else f"{nm}={v}")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(("\r\n".join(lines) + "\r\n").encode("utf-16"))   # UTF-16 LE + BOM, as MT5 writes

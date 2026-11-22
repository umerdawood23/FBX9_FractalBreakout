# FBX9 Fractal Breakout (MQL5)

Nine-preset swing-high/low pending-stop breakout EA for XAUUSD (Exness MT5), built to the Universal Quant Strategy Factory Blueprint.

## Layout
| Folder | Contents |
|---|---|
| `mql5/` | EA source (`.mq5`) and a `.cpp` mirror (reference only - do NOT compile or run it) |
| `sets/` | Generated MT5 sets: `PASS_n\Ranges`, `PASS_n\Locked` |
| `tools/` | `make_sets.py` (+ `locked.json`, your chosen plateau values per preset per pass) |
| `python/` | `fbx9_analyze.py` (trade-CSV analysis, cost stress, Monte Carlo) |
| `data/` | Trade CSVs (git-ignored) |
| `reports/`, `results/` | Analyzer output / optimization screenshots (git-ignored) |
| `docs/` | `ROADMAP.md`, `CHANGELOG.md` |

## Commands (PowerShell, repo root)
```powershell
python tools\make_sets.py --mt5 "C:\Users\RBTG V2\AppData\Roaming\MetaQuotes\Terminal\FED78DF8B446D48AE2B18D6F2CB285A6\MQL5\Profiles\Tester\S03_FBX9_FractalBreakout"
python tools\import_locked.py --mt5 "C:\Users\RBTG V2\AppData\Roaming\MetaQuotes\Terminal\FED78DF8B446D48AE2B18D6F2CB285A6\MQL5\Profiles\Tester\S03_FBX9_FractalBreakout"
python python\fbx9_analyze.py data\<trade_csv>.csv --out reports\<name>
git add . ; git commit -m "message" ; git push
```
Use the terminal for these. The VS Code Run button on `.py` / `.cpp` files runs Linux or g++ commands that do not work here.

Order after each pass: save your locked sets in MT5 -> `import_locked.py` (reads them into `tools\locked.json`) -> `make_sets.py --mt5` (writes the next pass's range sets; your saved Locked files are kept).

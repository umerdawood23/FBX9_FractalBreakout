# FBX9 Fractal Breakout (MQL5)

Nine-preset swing-high/low pending-stop breakout EA for XAUUSD (Exness MT5), built to the Universal Quant Strategy Factory Blueprint.

## Layout
| Folder | Contents |
|---|---|
| `mql5/` | EA source (`.mq5`) and `.cpp` mirror. Copy the `.mq5` to `MQL5\Experts\` and compile in MetaEditor |
| `sets/` | MT5 `.set` files (`pass1_P1..P9.set`, later `pass2_*`, `locked_*`) |
| `python/` | `fbx9_analyze.py` (trade-CSV analysis, cost stress, Monte Carlo) |
| `tools/` | `make_sets.py` regenerates `.set` files from the EA inputs |
| `data/` | Trade CSVs from the tester (git-ignored) |
| `reports/` | Analyzer output (git-ignored) |
| `results/` | Optimization screenshots / XML per pass (git-ignored) |
| `docs/` | Changelog, blueprint change log, specification |

## Workflow
1. Baseline CSV run (`InpExportCSV=true`, single run) -> copy CSV to `data/` -> `python python\fbx9_analyze.py data\<file>.csv`
2. Pass 1 per preset: load `sets\pass1_P#.set`, optimize, save results to `results\pass1_P#\`
3. Pass 2, Pass 3, locked set, real-tick verification, Monte Carlo

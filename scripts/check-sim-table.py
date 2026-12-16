#!/usr/bin/env python3
"""Checks the gas table of RESULTS.md section 1 against the saved simulations.

Every saved run under results/sim/ must be one of the three networks below, each network must have exactly one run,
and every cell of the table must equal the gas_used that `simulate.py --check` rebuilds into that run's summary.tsv.
It also recomputes the DERIVED values of section 1 from the saved runs and requires each one in the text, and requires
the Hoodi and Sepolia runs to agree on every transaction.
Run from the repository root: python3 -I scripts/check-sim-table.py [RESULTS.md]
"""
import glob
import json
import os
import sys

NETWORKS = {11155111: "Sepolia, Glamsterdam", 560048: "Hoodi, Glamsterdam", 1: "Mainnet, Osaka"}
ROWS = {
    "WHIR `open` (proof in calldata, 116,868 B)": "whir-open",
    "WHIR matrix stage 1": "whir-stage1",
    "WHIR matrix stage 2": "whir-stage2",
    "WHIR matrix stage 3 (record done)": "whir-stage3",
    "UltraHonk `verify` alone (8,708 B calldata)": "ultrahonk-alone",
    "Groth16/BLS12-381 `verify` alone (1,220 B)": "groth16-alone",
    "WHIR record read alone (740 B)": "whir-record-alone",
    "**Gate, UltraHonk + WHIR record, 18 shared words** (8,900 B)": "gate-uh-whir",
    "Gate, the same with word 9 flipped": "gate-uh-whir-flipped",
    "**Gate, UltraHonk + Groth16, 36-word statement (two views)** (9,956 B)": "gate-uh-g16",
    "Gate, the same with word 27 (a Groth16 word) flipped": "gate-uh-g16-flipped",
    "Create: WHIR openings contract": "whir-create-openings",
    "Create: WHIR staged verifier": "whir-create-staged",
    "Create: Groth16 verifier": "create-groth16",
    "Create: gate with two legs (5,526 B runtime)": "create-gate-uh-whir",
}


def runs():
    out, problems = {}, []
    for d in sorted(glob.glob("results/sim/*/")):
        with open(os.path.join(d, "summary.tsv")) as f:
            meta = json.loads(f.readline()[2:])
            f.readline()
            gas = {ln.split("\t")[0]: int(ln.split("\t")[3]) for ln in f if ln.strip()}
        name = NETWORKS.get(meta["chainId"])
        if name is None:
            problems.append(f"{d}: chain id {meta['chainId']} is not one of the tabled networks")
        elif name in out:
            problems.append(f"{d}: a second run for {name}")
        else:
            out[name] = (d, gas)
    for name in NETWORKS.values():
        if name not in out:
            problems.append(f"no saved run for {name}")
    return out, problems


def table(path):
    lines = open(path).read().split("\n## 2.")[0].splitlines()
    head = next(i for i, ln in enumerate(lines) if ln.startswith("| Transaction |"))
    cols = [c.strip() for c in lines[head].strip("|").split("|")]
    rows = {}
    for ln in lines[head + 2:]:
        if not ln.startswith("|"):
            break
        cells = [c.strip() for c in ln.strip("|").split("|")]
        rows[cells[0]] = dict(zip(cols, cells))
    return cols, rows


def derived(saved):
    """The DERIVED expressions of section 1, rebuilt from the saved gas values."""
    glam, osaka = saved["Sepolia, Glamsterdam"][1], saved["Mainnet, Osaka"][1]
    whir = ["whir-open", "whir-stage1", "whir-stage2", "whir-stage3"]
    out = []
    for name, g in (("Glamsterdam", glam), ("Osaka", osaka)):
        parts = [g[k] for k in whir + ["gate-uh-whir"]]
        total = sum(parts)
        out.append(" + ".join(f"{v:,}" for v in parts) + f" = **{total:,}** ({name})")
        out.append(f"{100 * sum(parts[:4]) / total:.1f}% ({name})")
    pair = glam["ultrahonk-alone"] + glam["groth16-alone"]
    out.append(f"{glam['ultrahonk-alone']:,} + {glam['groth16-alone']:,} = {pair:,} (Glamsterdam)")
    out.append(f"costs {glam['gate-uh-g16'] - pair:,} more")
    for name, g in (("Glamsterdam", glam), ("Osaka", osaka)):
        out.append(f"{g['gate-uh-whir']:,} - {g['ultrahonk-alone']:,} = {g['gate-uh-whir'] - g['ultrahonk-alone']:,}")
    out.append(f"{glam['whir-create-openings'] / osaka['whir-create-openings']:.2f}")
    out.append(f"{glam['create-gate-uh-whir'] / osaka['create-gate-uh-whir']:.2f}")
    return out


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "RESULTS.md"
    saved, problems = runs()
    cols, rows = table(path)
    equal = 0
    for name, (d, gas) in saved.items():
        if name not in cols:
            problems.append(f"{path}: no column '{name}' for {d}")
            continue
        for text, label in ROWS.items():
            if text not in rows:
                problems.append(f"{path}: no row '{text}'")
                continue
            cell = rows[text][name].strip("*").replace(",", "")
            if not cell.isdigit() or int(cell) != gas[label]:
                problems.append(f"{path}: '{text}' / {name} is {rows[text][name]}, {d} has {gas[label]:,}")
            else:
                equal += 1
    print(f"sim table {path}: {len(saved)} networks, {equal} of {len(ROWS) * len(NETWORKS)} cells equal their saved "
          f"run")
    found = 0
    if len(saved) == len(NETWORKS):
        hoodi, sepolia = saved["Hoodi, Glamsterdam"][1], saved["Sepolia, Glamsterdam"][1]
        same = sum(hoodi.get(k) == v for k, v in sepolia.items())
        if same != len(sepolia) or len(hoodi) != len(sepolia):
            problems.append(f"Hoodi and Sepolia agree on {same} of {len(sepolia)} transactions")
        print(f"Hoodi and Sepolia: {same} of {len(sepolia)} transactions use the same gas")
        text = " ".join(open(path).read().split("\n## 2.")[0].split())
        exprs = derived(saved)
        for e in exprs:
            if e in text:
                found += 1
            else:
                problems.append(f"{path}: DERIVED value '{e}' is not in section 1")
        print(f"derived: {found} of {len(exprs)} values recomputed from the saved runs are in section 1")
    print(f"{len(problems)} problems")
    for p in problems:
        print("  " + p)
    return 1 if problems or equal != len(ROWS) * len(NETWORKS) else 0


if __name__ == "__main__":
    sys.exit(main())

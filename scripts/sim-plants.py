#!/usr/bin/env python3
"""Plants one change at a time in the saved Hoodi simulation or in the RESULTS.md gas table, runs the offline check
that must catch it, and restores the file byte for byte.

A plant passes when its check exits non-zero and prints the expected problem; after the restore every touched file's
sha256 must equal the original, and the checks must pass again. Run from the repository root after
`forge script script/ExportSim.s.sol`: python3 -I scripts/sim-plants.py
"""
import glob
import gzip
import hashlib
import json
import os
import subprocess
import sys

RUN = sorted(glob.glob("results/sim/*-hoodi"))[-1]


def sha(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def edit_gz(path, change):
    with gzip.open(path, "rt") as f:
        doc = json.load(f)
    change(doc)
    with gzip.open(path, "wt") as f:
        json.dump(doc, f)


def edit_text(path, old, new):
    with open(path) as f:
        text = f.read()
    if text.count(old) != 1:
        raise SystemExit(f"{path}: plant text found {text.count(old)} times, expected 1")
    with open(path, "w") as f:
        f.write(text.replace(old, new, 1))


def gas_up(doc):
    c = doc["result"][2]["calls"][0]
    c["gasUsed"] = hex(int(c["gasUsed"], 16) + 1)


def probe_bal(doc):
    doc[1]["response"]["result"]["blockAccessListHash"] = "0x" + "0" * 64


def meta_bal(doc):
    doc["meta"]["blockAccessListHash"] = None


def two_probes(doc):
    del doc[2]


def target_balance(doc):
    doc[0]["response"]["result"] = "0x1"


def derived_sum():
    edit_text("RESULTS.md", "= **51,361,145** (Glamsterdam)", "= **51,361,146** (Glamsterdam)")


def remove(path):
    os.remove(path)


def hoodi_cell():
    with open("RESULTS.md") as f:
        line = next(ln for ln in f if ln.startswith("| UltraHonk `verify` alone"))
    edit_text("RESULTS.md", line, line.replace("| 818,175 | 818,175 |", "| 818,175 | 818,176 |"))


def hide_run():
    os.rename(RUN, os.path.join(os.path.dirname(RUN), "." + os.path.basename(RUN)))


def unhide_run():
    os.rename(os.path.join(os.path.dirname(RUN), "." + os.path.basename(RUN)), RUN)


CHECK = ["python3", "-I", "scripts/simulate.py", "--check", RUN]
TABLE = ["python3", "-I", "scripts/check-sim-table.py"]
PLANTS = [
    ("response-gas-changed", [f"{RUN}/response.json.gz"], lambda: edit_gz(f"{RUN}/response.json.gz", gas_up), None,
     CHECK, "summary.tsv differs from the one rebuilt"),
    ("summary-gas-changed", [f"{RUN}/summary.tsv"],
     lambda: edit_text(f"{RUN}/summary.tsv", "\t13091141\t", "\t13091140\t"), None, CHECK,
     "summary.tsv differs from the one rebuilt"),
    ("probe-access-list-hash-changed", [f"{RUN}/probes.json.gz"],
     lambda: edit_gz(f"{RUN}/probes.json.gz", probe_bal), None, CHECK, "blockAccessListHash differs"),
    ("pinned-block-without-access-list", [f"{RUN}/request.json.gz"],
     lambda: edit_gz(f"{RUN}/request.json.gz", meta_bal), None, CHECK, "pinned block carries no blockAccessListHash"),
    ("probes-file-removed", [f"{RUN}/probes.json.gz"], lambda: remove(f"{RUN}/probes.json.gz"), None, CHECK,
     "pinned run without probes.json.gz"),
    ("probes-cut-to-two", [f"{RUN}/probes.json.gz"], lambda: edit_gz(f"{RUN}/probes.json.gz", two_probes), None, CHECK,
     "probes from 2 distinct endpoints, fewer than 3"),
    ("create-targets-removed", [f"{RUN}/create-targets.json.gz"], lambda: remove(f"{RUN}/create-targets.json.gz"), None,
     CHECK, "no create-targets.json.gz"),
    ("create-target-with-balance", [f"{RUN}/create-targets.json.gz"],
     lambda: edit_gz(f"{RUN}/create-targets.json.gz", target_balance), None, CHECK, "eth_getBalance is 0x1, not empty"),
    ("results-hoodi-cell-changed", ["RESULTS.md"], hoodi_cell, None, TABLE,
     ("Hoodi, Glamsterdam is 818,176", "44 of 45 cells equal")),
    ("results-derived-sum-changed", ["RESULTS.md"], derived_sum, None, TABLE,
     "DERIVED value '13,091,141 + 15,725,079 + 16,410,426 + 5,288,295 + 846,204 = **51,361,145** (Glamsterdam)'"),
    ("hoodi-run-missing", sorted(glob.glob(f"{RUN}/*")), hide_run, unhide_run, TABLE,
     "no saved run for Hoodi, Glamsterdam"),
]


def run(cmd, log):
    r = subprocess.run(cmd, capture_output=True, text=True)
    with open(log, "w") as f:
        f.write(r.stdout + r.stderr)
    return r.returncode, r.stdout + r.stderr


def main():
    os.makedirs("runs/sim-plants", exist_ok=True)
    bad = caught = 0
    for name, files, plant, unplant, cmd, expect in PLANTS:
        before = {p: open(p, "rb").read() for p in files}
        try:
            plant()
            rc, out = run(cmd, f"runs/sim-plants/{name}.log")
        finally:
            if unplant:
                unplant()
            for p, data in before.items():
                with open(p, "wb") as f:
                    f.write(data)
        red = rc != 0 and all(e in out for e in ((expect,) if isinstance(expect, str) else expect))
        restored = all(sha(p) == hashlib.sha256(data).hexdigest() for p, data in before.items())
        bad += (not red) + (not restored)
        caught += red
        print(f"{name}\t{'red' if red else 'NOT CAUGHT'}\trestored={'yes' if restored else 'NO'}\t"
              f"{' '.join(sha(p)[:16] for p in files)}")
    green = all(run(c, f"runs/sim-plants/final-green-{i}.log")[0] == 0
                for i, c in enumerate([CHECK, TABLE]))
    print(f"checks after restores: {'green' if green else 'RED'}")
    bad += not green
    print(f"saved-run plants caught: {caught} of {len(PLANTS)}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())

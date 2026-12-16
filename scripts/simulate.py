#!/usr/bin/env python3
"""Read-only eth_simulateV1 of the dual-verified Howl withdraw on a public chain.

Sends the transactions of runs/sim/calls.txt (written by `forge script script/ExportSim.s.sol`) as one simulated
chain, one transaction per block, validation on (nonce, fees, the network's per-transaction rules), from 0x...dEaD.
State overrides: the WHIR matrix data contracts (runs/whir-withdraw/accounts.txt), Howl's UltraHonk withdraw verifier
runtime at 0x...A11CE0001, and the sender's balance. Every verifier and gate the calls name is created inside the
simulation, so the network's code-size rule applies. Nothing is signed or sent.

Usage:
  simulate.py --rpc <public keyless RPC> --out <dir> [--block N] [--probe <RPC>]...
                                                          live: writes request.json.gz, response.json.gz, summary.tsv;
                                                          --block pins the run to block N (default: latest); each
                                                          --probe reads block N on another endpoint and saves the
                                                          requests and responses in probes.json.gz
  simulate.py --targets <dir> --rpc <RPC>                 live: reads balance, nonce and code of every address the
                                                          run's creates deploy to, at the run's block, and saves the
                                                          requests and responses in DIR/create-targets.json.gz
  simulate.py --check <dir>                               offline: rebuilds summary.tsv from the saved response and
                                                          compares the saved request with runs/sim/calls.txt (required);
                                                          a pinned run needs probes from MIN_PROBES distinct endpoints,
                                                          and a run on a TARGET_CHAINS network needs its create targets
                                                          read empty
"""
import argparse
import gzip
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request

SENDER = "0x000000000000000000000000000000000000dEaD"
UH = "0x0000000000000000000000000000000A11CE0001"
GAS = int(os.environ.get("SIM_GAS", "60000000"))
CALLS = "runs/sim/calls.txt"
MIN_PROBES = 3
TARGET_CHAINS = (11155111, 560048)
EXPECT_FAIL = {"gate-uh-whir-flipped": "0x3d2d064c" + "0" * 64, "gate-uh-g16-flipped": "0x3d2d064c" + "0" * 63 + "1"}


def rpc(url, method, params):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    req = urllib.request.Request(url, data=body, headers={"content-type": "application/json", "user-agent": "sim"})
    for attempt in range(6):
        try:
            return json.load(urllib.request.urlopen(req, timeout=900))
        except urllib.error.HTTPError as e:
            if e.code != 429 or attempt == 5:
                raise
            time.sleep(20 * (attempt + 1))


def calls_of(path):
    out = []
    for ln in open(path):
        if ln.strip():
            label, to, data = ln.split()
            out.append((label, to, data))
    return out


def printable(text):
    """Escapes bytes outside printable ASCII, so raw revert data in a node's error message stays out of the TSV."""
    return "".join(ch if 32 <= ord(ch) < 127 else f"\\x{ord(ch):02x}" for ch in text)


def summarize(labels, response):
    rows = []
    for (label, cd_bytes), b in zip(labels, response["result"]):
        c = b["calls"][0]
        ok = c["status"] == "0x1"
        ret = c.get("returnData") or "0x"
        rows.append({
            "label": label, "block": int(b["number"], 16), "calldataBytes": cd_bytes, "gasUsed": int(c["gasUsed"], 16),
            "status": c["status"], "returnData": ret if len(ret) <= 200 else ret[:200] + "...",
            "error": printable((c.get("error") or {}).get("message", "")),
            "errorData": (c.get("error") or {}).get("data", ""),
        })
    return rows


def verdict(rows):
    bad = []
    for r in rows:
        want_fail = r["label"] in EXPECT_FAIL
        if want_fail and (r["status"] == "0x1" or r["errorData"] != EXPECT_FAIL[r["label"]]):
            bad.append(f"{r['label']}: expected the revert {EXPECT_FAIL[r['label']]} (LegRejected)")
        if not want_fail and r["status"] != "0x1":
            bad.append(f"{r['label']}: reverted ({r['error']})")
        if r["label"].endswith("-alone") and int(r["returnData"], 16) != 1:
            bad.append(f"{r['label']}: did not return true")
    return bad


def write_summary(d, rows, meta):
    with open(os.path.join(d, "summary.tsv"), "w") as f:
        f.write(f"# {json.dumps(meta)}\n")
        f.write("label\tblock\tcalldata_bytes\tgas_used\tstatus\terror\terror_data\n")
        for r in rows:
            f.write(f"{r['label']}\t{r['block']}\t{r['calldataBytes']}\t{r['gasUsed']}\t{r['status']}\t{r['error']}\t{r['errorData']}\n")


def block_req(tag):
    return {"jsonrpc": "2.0", "id": 1, "method": "eth_getBlockByNumber", "params": [tag, False]}


def probe(urls, tag):
    """Reads one block on several endpoints; check() then confirms they agree on its hash and access list hash."""
    out = []
    for u in urls:
        q = block_req(tag)
        out.append({"rpc": u, "request": q, "response": rpc(u, q["method"], q["params"])})
    return out


def check_probes(d, meta):
    p = os.path.join(d, "probes.json.gz")
    if "blockHash" not in meta and not os.path.exists(p):
        return []
    if not os.path.exists(p):
        return [f"pinned run without probes.json.gz (needs {MIN_PROBES} distinct endpoints)"]
    with gzip.open(p, "rt") as f:
        probes = json.load(f)
    problems = [] if meta.get("blockAccessListHash") else ["pinned block carries no blockAccessListHash"]
    endpoints = {x["rpc"] for x in probes}
    if len(endpoints) < MIN_PROBES:
        problems.append(f"probes from {len(endpoints)} distinct endpoints, fewer than {MIN_PROBES}")
    for x in probes:
        b = (x["response"] or {}).get("result") or {}
        where = x["rpc"]
        if x["request"] != block_req(hex(meta["block"])):
            problems.append(f"probe {where}: request is not eth_getBlockByNumber of block {meta['block']}")
        if int(b.get("number", "0x0"), 16) != meta["block"] or b.get("hash") != meta.get("blockHash"):
            problems.append(f"probe {where}: block number or hash differs from the pinned block")
        if b.get("blockAccessListHash") != meta.get("blockAccessListHash"):
            problems.append(f"probe {where}: blockAccessListHash differs from the pinned block's")
    print(f"probes {d}: {len(endpoints)} distinct endpoints ({len(endpoints - {meta['rpc']})} other than the simulation's) "
          f"read block {meta['block']} (hash {meta.get('blockHash')}, blockAccessListHash "
          f"{meta.get('blockAccessListHash')}); {len(problems)} problems")
    return problems


def create_targets(q):
    """Addresses the run's creates deploy to: the sender's address at each create's nonce."""
    out = []
    for b in q["params"][0]["blockStateCalls"]:
        c = b["calls"][0]
        if "to" not in c:
            n = int(c["nonce"], 16)
            r = subprocess.run(["cast", "compute-address", c["from"], "--nonce", str(n)], capture_output=True,
                               text=True, check=True)
            out.append((n, r.stdout.split()[-1].lower()))
    return out


def target_reqs(addr, tag):
    return [{"jsonrpc": "2.0", "id": 1, "method": m, "params": [addr, tag]}
            for m in ("eth_getBalance", "eth_getTransactionCount", "eth_getCode")]


def read_targets(d, url):
    with gzip.open(os.path.join(d, "request.json.gz"), "rt") as f:
        q = json.load(f)
    tag = hex(q["meta"]["block"])
    out = []
    for n, a in create_targets(q):
        for r in target_reqs(a, tag):
            out.append({"rpc": url, "nonce": n, "request": r, "response": rpc(url, r["method"], r["params"])})
    with gzip.open(os.path.join(d, "create-targets.json.gz"), "wt") as f:
        json.dump(out, f)
    problems = check_targets(d, q)
    for p in problems:
        print("  " + p)
    return 1 if problems else 0


def check_targets(d, q):
    meta = q["meta"]
    p = os.path.join(d, "create-targets.json.gz")
    if not os.path.exists(p):
        return [f"no create-targets.json.gz (required on chain {meta['chainId']})"] \
            if meta["chainId"] in TARGET_CHAINS else []
    with gzip.open(p, "rt") as f:
        saved = json.load(f)
    tag = hex(meta["block"])
    want = [r for _, a in create_targets(q) for r in target_reqs(a, tag)]
    problems = []
    if [x["request"] for x in saved] != want:
        problems.append(f"create-targets.json.gz does not read the {len(want) // 3} create targets at block {meta['block']}")
    empty = 0
    for x in saved:
        res = (x["response"] or {}).get("result")
        a = x["request"]["params"][0]
        if res is None or (res != "0x" and int(res, 16) != 0):
            problems.append(f"create target {a} (nonce {x['nonce']}): {x['request']['method']} is {res}, not empty")
        else:
            empty += 1
    print(f"create targets {d}: {len(want) // 3} addresses at block {meta['block']}, {empty} of {len(saved)} reads "
          f"empty (balance 0, nonce 0, no code); {len(problems)} problems")
    return problems


def live(url, out, block=None, probes=()):
    os.makedirs(out, exist_ok=True)
    acc = {}
    for ln in open("runs/whir-withdraw/accounts.txt"):
        if ln.strip():
            a, c = ln.split()
            acc[a] = {"code": c}
    with open("fixtures/legs/ultrahonk-withdraw/verifier.runtime.hex") as f:
        acc[UH] = {"code": f.read().strip()}
    acc[SENDER] = {"balance": hex(10**24), "nonce": "0x0"}
    head = rpc(url, "eth_getBlockByNumber", [hex(block) if block is not None else "latest", False])["result"]
    chain = int(rpc(url, "eth_chainId", [])["result"], 16)
    base = int(head["baseFeePerGas"], 16)
    blocks, labels = [], []
    nonce = 0
    for label, to, data in calls_of(CALLS):
        c = {"from": SENDER, "data": data, "gas": hex(GAS), "maxFeePerGas": hex(base * 4 + 10**9),
             "maxPriorityFeePerGas": hex(10**9), "nonce": hex(nonce)}
        if to != "-":
            c["to"] = to
        nonce += 1
        b = {"calls": [c]}
        if not blocks:
            b["stateOverrides"] = acc
        blocks.append(b)
        labels.append((label, (len(data) - 2) // 2))
    req = {"blockStateCalls": blocks, "validation": True}
    tag = hex(int(head["number"], 16))
    meta = {"chainId": chain, "block": int(head["number"], 16), "timestamp": int(head["timestamp"], 16),
            "utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "rpc": url}
    if block is not None:
        meta.update({"blockHash": head["hash"], "baseFeePerGas": int(head["baseFeePerGas"], 16),
                     "blockAccessListHash": head.get("blockAccessListHash")})
    if probes:
        with gzip.open(os.path.join(out, "probes.json.gz"), "wt") as f:
            json.dump(probe(probes, tag), f)
    r = rpc(url, "eth_simulateV1", [req, tag])
    with gzip.open(os.path.join(out, "request.json.gz"), "wt") as f:
        json.dump({"jsonrpc": "2.0", "id": 1, "method": "eth_simulateV1", "params": [req, tag], "meta": meta}, f)
    with gzip.open(os.path.join(out, "response.json.gz"), "wt") as f:
        json.dump(r, f)
    with open(os.path.join(out, "labels.json"), "w") as f:
        json.dump(labels, f)
    if "error" in r:
        print(json.dumps(r["error"]))
        return 1
    rows = summarize(labels, r)
    write_summary(out, rows, meta)
    return report(rows)


def resummarize(d):
    with gzip.open(os.path.join(d, "response.json.gz"), "rt") as f:
        r = json.load(f)
    with gzip.open(os.path.join(d, "request.json.gz"), "rt") as f:
        q = json.load(f)
    labels = [tuple(x) for x in json.load(open(os.path.join(d, "labels.json")))]
    write_summary(d, summarize(labels, r), q["meta"])


def check(d):
    with gzip.open(os.path.join(d, "response.json.gz"), "rt") as f:
        r = json.load(f)
    with gzip.open(os.path.join(d, "request.json.gz"), "rt") as f:
        q = json.load(f)
    labels = [tuple(x) for x in json.load(open(os.path.join(d, "labels.json")))]
    sent = [c["calls"][0]["data"] for c in q["params"][0]["blockStateCalls"]]
    want = [data for _, _, data in calls_of(CALLS)] if os.path.exists(CALLS) else None
    rows = summarize(labels, r)
    with open(os.path.join(d, "summary.tsv")) as f:
        stored = f.read()
    tmp = os.path.join(d, ".summary.check")
    os.makedirs(tmp, exist_ok=True)
    write_summary(tmp, rows, q["meta"])
    with open(os.path.join(tmp, "summary.tsv")) as f:
        rebuilt = f.read()
    os.remove(os.path.join(tmp, "summary.tsv"))
    os.rmdir(tmp)
    problems = check_probes(d, q["meta"]) + check_targets(d, q)
    if rebuilt != stored:
        problems.append("summary.tsv differs from the one rebuilt from the saved response")
    if want is None:
        problems.append(f"{CALLS} is missing: run `forge script script/ExportSim.s.sol` first")
    elif want != sent:
        problems.append(f"saved request does not carry the {len(want)} transactions of {CALLS}")
    exported = "missing" if want is None else f"{len(want)} exported transactions, {sum(a == b for a, b in zip(want, sent))} of {len(sent)} equal"
    print(f"check {d}: {len(rows)} transactions rebuilt; request against {CALLS}: {exported}; {len(problems)} problems")
    for p in problems:
        print("  " + p)
    return report(rows) or (1 if problems else 0)


def report(rows):
    g = {r["label"]: r["gasUsed"] for r in rows}
    for r in rows:
        print(f"{r['label']:40} {r['gasUsed']:>12,}  {r['status']}  {r['error']}")
    whir_flow = sum(v for k, v in g.items() if k.startswith("whir-") and not k.startswith("whir-create")
                    and k != "whir-record-alone")
    print(f"whir open + stages (transactions): {whir_flow:,}")
    print(f"dual withdraw, ultrahonk + whir: whir open + stages + gate transaction = {whir_flow + g.get('gate-uh-whir', 0):,}")
    print(f"dual withdraw, ultrahonk + groth16: one gate transaction = {g.get('gate-uh-g16', 0):,}")
    bad = verdict(rows)
    for b in bad:
        print("  FAIL " + b)
    return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--rpc")
    ap.add_argument("--out")
    ap.add_argument("--check")
    ap.add_argument("--block", type=int, help="pin the live run to this block number")
    ap.add_argument("--probe", action="append", default=[], help="another RPC that reads the pinned block")
    ap.add_argument("--targets", help="read the create targets of the saved run in DIR (needs --rpc)")
    ap.add_argument("--resummarize", help="rewrite DIR/summary.tsv from its saved response")
    a = ap.parse_args()
    if a.resummarize:
        resummarize(a.resummarize)
        return 0
    if a.check:
        return check(a.check)
    if a.targets:
        if not a.rpc:
            ap.error("--targets needs --rpc")
        return read_targets(a.targets, a.rpc)
    if not (a.rpc and a.out):
        ap.error("--rpc and --out, or --check")
    if a.probe and a.block is None:
        ap.error("--probe needs --block")
    if a.block is not None and len(set(a.probe)) < MIN_PROBES:
        ap.error(f"--block needs --probe on {MIN_PROBES} distinct endpoints")
    return live(a.rpc, a.out, a.block, a.probe)


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env bash
# forge-std at a pinned commit into lib/forge-std (ignored by git).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
D=$ROOT/lib/forge-std
REV=77041d2ce690e692d6e03cc812b57d1ddaa4d505 # v1.9.7
if [ "$(git -C "$D" rev-parse -q --verify HEAD 2>/dev/null || true)" != "$REV" ]; then
  rm -rf "$D"; mkdir -p "$D"
  git -C "$D" init -q
  git -C "$D" remote add origin https://github.com/foundry-rs/forge-std.git
  git -C "$D" fetch -q --depth 1 origin "$REV"
  git -C "$D" checkout -q --detach "$REV"
fi
echo "forge-std $(git -C "$D" rev-parse HEAD)"

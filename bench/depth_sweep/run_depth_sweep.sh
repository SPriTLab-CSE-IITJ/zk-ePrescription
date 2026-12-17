#!/usr/bin/env bash
# Host wrapper: runs the registry-depth sweep inside the zkep image.
#   bash run_depth_sweep.sh <label> [depths]     e.g. bash run_depth_sweep.sh desktop "2 4 8 12 16 20"
set -euo pipefail
LABEL="${1:?label, e.g. desktop}"; DEPTHS="${2:-2 4 8 12 16 20}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="${REPO:-$(cd "$HERE/../.." && pwd)}"   # repository root (override with REPO=...)
OUT="$REPO/results/depth_sweep_${LABEL}_$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$OUT"
git -C "$REPO" rev-parse HEAD > "$OUT/commit.txt"
docker image inspect zkep >/dev/null 2>&1 || { echo "build the image first: cd $REPO && docker build -t zkep ."; exit 1; }
{ uname -a; nproc; lscpu | grep -E "Model name|MHz"; free -h; } > "$OUT/platform.txt" 2>&1 || true
docker run --rm -v "$HERE:/sweep:ro" -v "$OUT:/out" -e DEPTHS="$DEPTHS" -e REPS="${REPS:-5}" \
  --entrypoint bash zkep /sweep/depth_sweep_in_container.sh | tee "$OUT/console.log"
docker run --rm -v "$OUT:/out" --entrypoint chown zkep -R "$(id -u):$(id -g)" /out >/dev/null 2>&1 || true
find "$OUT" -name "*.ptau" -o -name "*.zkey" | xargs -r rm -f
tar -czf "$OUT.tgz" -C "$(dirname "$OUT")" "$(basename "$OUT")"
echo "Result: $OUT.tgz"

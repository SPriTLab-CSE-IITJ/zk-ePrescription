#!/usr/bin/env bash
# Registry-depth sweep of the zk-Rx redemption circuit (both backends).
# Runs INSIDE the zkep image; the source tree is the image's /workspace.
# For each depth D: compile both circuits with the registry depth set to D,
# record constraint/gate counts, and time witness, prove and verify
# (1 warm-up + REPS measured runs). Only the registry depth changes; every
# other input is the canonical fixture TV-001.
set -uo pipefail
WS=/workspace; OUT=/out; SW=/sweep
DEPTHS="${DEPTHS:-2 4 8 12 16 20}"; REPS="${REPS:-5}"
RAW="$OUT/raw_runs.csv"; COUNTS="$OUT/counts.csv"; LOG="$OUT/sweep.log"
mkdir -p "$OUT"; : > "$LOG"
echo "depth,backend,stage,run,wall_s,max_rss_kb" > "$RAW"
echo "depth,r1cs_constraints,acir_opcodes,bb_gates,groth16_proof_bytes,ultrahonk_proof_bytes,root" > "$COUNTS"
die() { echo "FAIL: $*"; exit 1; }
# run LABEL... -- cmd : times one run with GNU time, appends to raw_runs.csv
run() {
  local d="$1" be="$2" st="$3" r="$4"; shift 5
  local t0 t1 rc rss
  t0=$(date +%s%N)
  /usr/bin/time -f "%M" -o /tmp/rss "$@" >> "$LOG" 2>&1; rc=$?
  t1=$(date +%s%N)
  [ $rc -eq 0 ] || die "$be/$st depth $d run $r exited $rc (see sweep.log)"
  rss=$(tail -1 /tmp/rss)
  echo "$d,$be,$st,$r,$(awk -v a=$t0 -v b=$t1 'BEGIN{printf "%.6f",(b-a)/1e9}'),$rss" >> "$RAW"
}
reps() { local d="$1" be="$2" st="$3"; shift 4; local i
  run "$d" "$be" "$st" warmup -- "$@"
  for i in $(seq 1 "$REPS"); do run "$d" "$be" "$st" "$i" -- "$@"; done; }

echo "== toolchain: $(circom --version) | snarkjs $(snarkjs --version 2>&1 | head -1) | $(nargo --version | head -1) | bb $(bb --version)"
echo "== commit of the image: $(cat $WS/.git_commit 2>/dev/null || echo 'see host')"
echo "== depths: $DEPTHS, $REPS measured runs after 1 warm-up"

# ---- 1. fixtures and circuit sizes for every depth (no timing) ----------
declare -A R1CS
for D in $DEPTHS; do
  W="$OUT/d$D"; mkdir -p "$W/circom"
  node "$SW/depth_fixture.js" "$WS" "$D" "$W" >> "$LOG" 2>&1 || die "fixture depth $D"
  cp "$WS/circom/circuits/redemption.circom" "$WS/circom/circuits/redemption_d$D.circom"
  sed -i "s/= EPrescriptionMain(2);/= EPrescriptionMain($D);/" "$WS/circom/circuits/redemption_d$D.circom"
  grep -q "EPrescriptionMain($D);" "$WS/circom/circuits/redemption_d$D.circom" || die "circom depth edit $D"
  circom "$WS/circom/circuits/redemption_d$D.circom" --r1cs --wasm -o "$W/circom" >> "$LOG" 2>&1 || die "circom compile depth $D"
  snarkjs r1cs info "$W/circom/redemption_d$D.r1cs" > "$W/r1cs_info.txt" 2>&1 || die "r1cs info $D"
  R1CS[$D]=$(sed -n 's/.*# of Constraints: *\([0-9]*\).*/\1/p' "$W/r1cs_info.txt")
  echo "   depth $D: ${R1CS[$D]} R1CS constraints"
done

# ---- 2. one Powers-of-Tau file large enough for the largest circuit -----
MAX=0; for D in $DEPTHS; do [ "${R1CS[$D]}" -gt "$MAX" ] && MAX=${R1CS[$D]}; done
P=15; while [ $((1<<P)) -lt $((MAX+64)) ]; do P=$((P+1)); done
echo "== Powers of Tau 2^$P (largest circuit $MAX constraints; setup, not measured)"
PT="$OUT/ptau"; mkdir -p "$PT"
snarkjs powersoftau new bn128 $P "$PT/p0.ptau" >> "$LOG" 2>&1 || die "ptau new"
snarkjs powersoftau contribute "$PT/p0.ptau" "$PT/p1.ptau" --name=sweep -e=zkep-depth-sweep >> "$LOG" 2>&1 || die "ptau contribute"
snarkjs powersoftau prepare phase2 "$PT/p1.ptau" "$PT/final.ptau" >> "$LOG" 2>&1 || die "ptau phase2"

REF=""   # C, N, D of the first depth; must be identical at every depth
for D in $DEPTHS; do
  W="$OUT/d$D"; C="$W/circom"; ROOT=$(cat "$W/root.txt")
  echo "== depth $D"
  # ---- Circom / Groth16 ----
  GEN="$C/redemption_d${D}_js/generate_witness.js"; WASM="$C/redemption_d${D}_js/redemption_d$D.wasm"
  reps "$D" circom witness -- node "$GEN" "$WASM" "$W/input.json" "$C/w.wtns"
  snarkjs groth16 setup "$C/redemption_d$D.r1cs" "$PT/final.ptau" "$C/k0.zkey" >> "$LOG" 2>&1 || die "groth16 setup $D"
  snarkjs zkey contribute "$C/k0.zkey" "$C/k.zkey" --name=sweep -e=zkep-depth-sweep-zkey >> "$LOG" 2>&1 || die "zkey contribute $D"
  snarkjs zkey export verificationkey "$C/k.zkey" "$C/vk.json" >> "$LOG" 2>&1 || die "vk export $D"
  reps "$D" circom prove -- snarkjs groth16 prove "$C/k.zkey" "$C/w.wtns" "$C/proof.json" "$C/public.json"
  reps "$D" circom verify -- snarkjs groth16 verify "$C/vk.json" "$C/public.json" "$C/proof.json"
  node -e '
    const p=require(process.argv[1]); const h=x=>"0x"+BigInt(x).toString(16).padStart(64,"0");
    if (h(p[4])!==process.argv[2]) { console.error("root in public.json != fixture root"); process.exit(1); }
    console.log(p.slice(0,3).map(h).join(","));' "$C/public.json" "$ROOT" > "$W/cnd_circom.txt" || die "circom public values depth $D"
  # ---- Noir / UltraHonk ----
  PKG="$WS/noir/redemption_d$D"; rm -rf "$PKG"; cp -r "$WS/noir/redemption" "$PKG"
  sed -i "s/^global REGISTRY_DEPTH: u32 = 2;/global REGISTRY_DEPTH: u32 = $D;/" "$PKG/src/main.nr"
  grep -q "REGISTRY_DEPTH: u32 = $D;" "$PKG/src/main.nr" || die "noir depth edit $D"
  cp "$W/Prover.toml" "$PKG/Prover.toml"
  ( cd "$PKG" && nargo compile --force >> "$LOG" 2>&1 && nargo info > "$W/nargo_info.txt" 2>&1 ) || die "nargo compile depth $D"
  J="$PKG/target/redemption.json"
  bb gates -b "$J" > "$W/bb_gates.txt" 2>&1 || die "bb gates $D"
  ACIR=$(sed -n 's/^| *redemption *| *main *| *\([0-9]*\) *|.*/\1/p' "$W/nargo_info.txt" | head -1)
  GATES=$(sed -n 's/.*"circuit_size": *\([0-9]*\).*/\1/p' "$W/bb_gates.txt" | head -1)
  ( cd "$PKG" && reps "$D" noir execute -- nargo execute w ) || die "nargo execute depth $D"
  ( cd "$PKG" && nargo execute w 2>&1 | grep "Circuit output" ) > "$W/noir_output.txt"
  bb write_vk -t noir-recursive -b "$J" -o "$W/vk" >> "$LOG" 2>&1 || die "bb write_vk $D"
  reps "$D" noir prove -- bb prove -t noir-recursive -b "$J" -w "$PKG/target/w.gz" -k "$W/vk/vk" -o "$W/proof"
  reps "$D" noir verify -- bb verify -t noir-recursive -k "$W/vk/vk" -p "$W/proof/proof" -i "$W/proof/public_inputs"
  # ---- consistency: same C, N, D at every depth and in both backends ----
  CND=$(cat "$W/cnd_circom.txt")
  for x in ${CND//,/ }; do grep -qi "${x#0x}" "$W/noir_output.txt" || grep -qi "$(node -e "console.log(BigInt('$x').toString(16))")" "$W/noir_output.txt" || die "Noir output differs from Circom at depth $D"; done
  [ -z "$REF" ] && REF="$CND"; [ "$CND" = "$REF" ] || die "C, N, D changed with depth $D"
  echo "$D,${R1CS[$D]},$ACIR,$GATES,$(stat -c %s "$C/proof.json"),$(stat -c %s "$W/proof/proof"),$ROOT" >> "$COUNTS"
  echo "   depth $D: ${R1CS[$D]} constraints, $ACIR ACIR opcodes, $GATES gates; both backends agree on C, N, D"
  rm -rf "$PKG" "$C/k0.zkey"
done

# ---- summary: medians ----
node - "$RAW" "$COUNTS" > "$OUT/summary.txt" <<'JS'
const fs=require("fs"); const [raw,counts]=process.argv.slice(2);
const rows=fs.readFileSync(raw,"utf8").trim().split("\n").slice(1).map(l=>l.split(","));
const med=a=>{a=[...a].sort((x,y)=>x-y);const m=a.length>>1;return a.length%2?a[m]:(a[m-1]+a[m])/2;};
const c=Object.fromEntries(fs.readFileSync(counts,"utf8").trim().split("\n").slice(1).map(l=>{const f=l.split(",");return [f[0],f];}));
const g={}; for(const [d,be,st,r,w,rss] of rows){ if(r==="warmup")continue; const k=d+"|"+be+"|"+st; (g[k]=g[k]||{w:[],m:[]}); g[k].w.push(+w); g[k].m.push(+rss); }
const v=(d,be,st,f)=>{const x=g[d+"|"+be+"|"+st]; return x?(f==="w"?med(x.w).toFixed(3):(med(x.m)/1024).toFixed(0)):"-";};
console.log("depth | R1CS   | gates  | G16 wit/prove/verify (s) | UH wit/prove/verify (s) | RSS prove G16/UH (MiB)");
for(const d of Object.keys(c).sort((a,b)=>a-b)){ const f=c[d];
  console.log(`${d.padStart(5)} | ${f[1].padStart(6)} | ${f[3].padStart(6)} | ${v(d,"circom","witness","w")} / ${v(d,"circom","prove","w")} / ${v(d,"circom","verify","w")} | ${v(d,"noir","execute","w")} / ${v(d,"noir","prove","w")} / ${v(d,"noir","verify","w")} | ${v(d,"circom","prove","m")} / ${v(d,"noir","prove","m")}`); }
JS
cat "$OUT/summary.txt"
echo "DEPTH SWEEP COMPLETE"

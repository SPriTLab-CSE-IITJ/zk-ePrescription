# Benchmark Results

Protocol **v3** (medication-list digest `D`) with the v3.1 redemption service,
measured with `bench/run_device.sh` in the pinned `zkep` Docker image. Raw
per-run archives, the medians CSV, and the `verify_benchmarks.py` checker are in
release
[`bench-v3-2026-11-13`](https://github.com/SPriTLab-CSE-IITJ/zk-ePrescription/releases/tag/bench-v3-2026-11-13).

All numbers are **medians of 5 measured runs** (compile: 3) after one warm-up,
wall-clock time and peak resident memory from GNU `time -v`. Every run passed the
full regression suite and all **47** benchmark validation checks; the compiled
circuits are byte-identical to the v3 reference build.

## Platforms

| ID | Machine | CPU | Logical CPUs | RAM | OS | Power / clocks |
|----|---------|-----|-------------:|-----|----|----------------|
| P1 | Laptop | Intel i5-11400H | 12 | 7.62 GiB | Ubuntu 24.04 (WSL2) | default |
| P2 | Desktop | Intel i7-14700 | 8 | 11.68 GiB | Ubuntu 26.04 (WSL2) | default |
| P3 | Jetson Orin Nano | 6× A78AE @ 1.51 GHz | 6 | 7.31 GiB | Jetson Linux R39.2 | 15 W, clocks locked |
| P4 | Server | AMD EPYC 9754 | 256 | 125 GiB | Ubuntu 24.04 | shared with other workloads |
| P5 | Raspberry Pi 5 | 4× A76 @ 2.4 GHz | 4 | 7.87 GiB | Debian 13 (Pi OS) | `performance`, throttled |

The server figures are the run taken while the server was **shared with other
workloads** (`server-v3`), the one reported in the paper. A second run with the
server idle (`server-v3b`) is also in the release; see *Server note* below.

## Circuit sizes (depth-2 registry)

| Backend | Metric | Value |
|---------|--------|-------|
| Circom / Groth16 | R1CS constraints | 12,648 |
| Noir / UltraHonk | ACIR opcodes | 16,687 |
| Noir / UltraHonk | gate count | 22,261 |

## Per-redemption prover time (seconds)

Witness/execute + proof generation — what a patient's device pays per redemption.

| Platform | G16 witness | G16 prove | **G16 total** | UH execute | UH prove | **UH total** |
|----------|------------:|----------:|--------------:|-----------:|---------:|-------------:|
| P1 Laptop | 0.063 | 0.925 | **0.99** | 0.313 | 0.478 | **0.79** |
| P2 Desktop | 0.048 | 0.786 | **0.83** | 0.254 | 0.293 | **0.55** |
| P4 Server | 0.075 | 1.142 | **1.22** | 0.413 | 0.384 | **0.80** |
| P3 Jetson | 0.177 | 2.456 | **2.63** | 0.761 | 0.723 | **1.48** |
| P5 Pi 5 | 0.131 | 2.811 | **2.94** | 0.561 | 1.461 | **2.02** |

![Prover time](figures/benchmark_prove_time.svg)

## Verification time (milliseconds)

| Platform | Groth16 | UltraHonk |
|----------|--------:|----------:|
| P1 Laptop | 373 | 11 |
| P2 Desktop | 267 | 7 |
| P4 Server | 675 | 17 |
| P3 Jetson | 844 | 22 |
| P5 Pi 5 | 613 | 26 |

## Peak proving memory (MiB, max RSS)

| Platform | Groth16 | UltraHonk |
|----------|--------:|----------:|
| P1 Laptop | 579 | 68 |
| P2 Desktop | 440 | 60 |
| P4 Server | 1,100 | 62 |
| P3 Jetson | 350 | 55 |
| P5 Pi 5 | 269 | 51 |

![Peak proving memory](figures/benchmark_prove_memory.svg)

## Proof size

| Backend | Proof size |
|---------|-----------|
| Groth16 | 805–808 B as JSON (128 B in compressed binary form) |
| UltraHonk | 14,656 B |

## One-time setup

Setup is paid once per circuit version, not per redemption. The dominant step is
the Powers-of-Tau phase-2 preparation:

| Platform | ptau phase-2 prep (s) | Groth16 key setup (s) |
|----------|----------------------:|----------------------:|
| P1 Laptop | 186.7 | 5.8 |
| P2 Desktop | 134.6 | 4.8 |
| P4 Server† | 31.8 | 8.3 |
| P3 Jetson | 837.8 | 22.1 |
| P5 Pi 5 | 1152.4 | 21.1 |

†Server setup times are from the idle run (`server-v3b`); in the shared run the
phase-2 preparation took about 33 s.

UltraHonk needs no circuit-specific trusted setup; `write_vk` takes well under a
second on every platform.

## Registry-size scaling

The tables above use a four-doctor registry (Merkle depth 2). Redemption cost
grows only with the **depth** of the registry, by one Poseidon2 node hash and one
direction bit per level: **+719 R1CS constraints and +151 UltraHonk gates per
level**. Scaling to a national registry of ~1,000,000 doctors (depth 20) adds:

| Backend | Proving-time increase |
|---------|----------------------|
| Groth16 | +43% on P1 (0.89 → 1.27 s), +53% on Jetson (2.46 → 3.77 s) |
| UltraHonk | +7% on P1 (→ 0.50 s), +10% on Jetson (→ 0.78 s), ≤ 72 MiB |

Scripts and raw data: `bench/depth_sweep/` and the depth-sweep archives in the
release.

## Observations

- **UltraHonk proves 1.9×–3.4× faster than Groth16** (Laptop 1.9×, Desktop 2.7×,
  Server 3.0×, Jetson 3.4×, Pi 5 1.9×, proof generation only).
- **UltraHonk uses 5×–18× less peak proving memory** (Pi 5 5.3× up to Server
  18×), which matters most on the constrained boards.
- **UltraHonk verification is 24×–40× faster** (7–26 ms vs 267–844 ms) and needs
  no per-circuit trusted setup, at the cost of a larger proof (14,656 B vs
  805–808 B as JSON, or 128 B compressed).
- **More cores do not speed a single proof.** The 128-core server proves
  Groth16 more slowly than the laptop (1.14 s vs 0.93 s), because
  per-redemption proving depends mainly on per-core clock (up to 3.1 GHz on the
  server against 4.5–5.4 GHz on the PCs), and the server was shared with other
  workloads during the run. Cores help only the one-time setup.
- The Groth16 trusted setup here is a **local single-contributor development
  ceremony with test keys only** — not a production ceremony.

### Server note

The reported server numbers (`server-v3`) were taken while the machine was
**shared with other workloads** (load 15–25). A second run (`server-v3b`) with
the machine **idle** (load 0.5 at start, CPU governor `performance`) proved
about 17% faster: 0.943 s for Groth16 and 0.319 s for UltraHonk (verification
557 ms and 15 ms, peak proving memory 1,102 MiB and 58 MiB). Both runs are
published in the release so the effect is reproducible.

### Raspberry Pi 5 note

The Pi 5 was thermally throttled during the benchmark (peak 85.9 °C; throttling
flags set in 430 of 640 monitor samples), so its times are upper bounds. Use
active cooling to avoid this.

## Toolchain

circom 2.2.3 · snarkjs 0.7.6 · Nargo 1.0.0-beta.24 · Barretenberg
5.0.0-nightly.20260522 · Node.js v18.20.8. Reference commit `9959998`
(depth-2 fixture); the laptop and shared-server archives were taken at the
functionally identical `9438d01` (one-digit Dockerfile SHA pin fix only).

# Registry-depth sweep (zk-Rx)

Measures both implementations with the registry (Merkle) depth set to
2, 4, 8, 12, 16 and 20 (4 to ~1M doctors). Only the depth changes; every other
input is the canonical fixture TV-001. Doctors occupy leaves 0-3, all other
leaves are the empty leaf 0. For each depth it records R1CS constraints, ACIR
opcodes, UltraHonk gates and proof sizes, and times witness generation,
proving and verification (1 warm-up + 5 measured runs, medians), and checks
that both backends output the same C, N and D at every depth.

Run on a machine that already has the `zkep` image built from commit 9959998:

    bash run_depth_sweep.sh desktop

Result: `results/depth_sweep_<label>_<UTC>.tgz` in the repository folder;
`summary.txt` inside it has the table.

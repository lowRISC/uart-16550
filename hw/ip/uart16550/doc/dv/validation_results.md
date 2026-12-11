# UART16550 validation results

Revision-specific execution history. This log is separate from the [DV overview](README.md)
and [smoke contract](smoke_contract.md). Passing runs are not full V1 sign-off.

## Smoke and initial CSR suite at `d9c00b2`

Validated on 2026-12-07 at commit `d9c00b225d40bd83da4ae7bb77a0e93d70887d5b`,
with a clean tracked tree, Xcelium 24.03-s007, DVSim 1.33.0 and FuseSoC 2.4.3.
The following options follow
`dvsim hw/ip/uart16550/dv/uart16550_sim_cfg.hjson -t xcelium --local --max-parallel 1`.

| Run | Options | DVSim exit | Result |
|-|-|-|-|
| Smoke plus five CSR tests, three seeds | `-i nightly --seeds 1 2 3 --reseed 3 --waves shm` | 0 | 18/18 pass; zero UVM warnings, errors or fatals |
| Clean suite after both controls | `-i nightly --fixed-seed 1 --reseed 1` | 0 | 6/6 pass |
| Corrupted CSR readback | `-i uart16550_csr_rw --fixed-seed 1 --reseed 1 --run-opts +csr_fault=wrong_readback` | 1 | Common CSR checker reports SCR 0x5B versus expected 0x5A; one UVM error |
| RX framing-error control | `-i uart16550_smoke --fixed-seed 1 --reseed 1 --run-opts +smoke_fault=rx_frame_err` | 1 | LSR poll checks catch FE/LSR[7]; this revision also reports two RBR mismatches (four UVM errors total) |

The CSR tests execute common reset, read/write, bit-bash and aliasing sequences on the main
and divisor models, plus directed banking checks. At seed 1, bit-bash completes 504 RAL reads
and 504 writes; read/write completes eight of each. Banking also uses checked raw accesses
alongside five write-only/model writes. See [CSR tests](csr_tests.md) for exclusions.

Generated-artifact checking (including all three RAL packages and re-vendoring), the existing
RTL lint and pre-DV simulation, REUSE, and commit metadata checks pass. Earlier development
attempts exposed compile errors, model-lock ordering warnings and an invalid masked-write
opcode constraint; these were corrected before the clean committed qualification above.

These results do not measure coverage or establish full V1 sign-off. Random reset during CSR
traffic, full partial-access coverage, excluded functional behavior and the other criteria
listed in the [DV overview](README.md) remain outstanding. Historical results below retain
their original revisions; their exact failure signatures are not attributed to this revision.

## Results at `b424bde`

Xcelium 24.03 through DVSim. Each command below follows
`dvsim hw/ip/uart16550/dv/uart16550_sim_cfg.hjson -t xcelium`; negative controls add
`--run-opts +smoke_fault=<name>`. Expected values come from the [smoke contract](smoke_contract.md), not from the RTL.

| Run | Options | DVSim exit | Result |
|-|-|-|-|
| Clean smoke | `-i uart16550_smoke --fixed-seed 1` | 0 | Pass |
| Ten seeds | `-i nightly --seeds 1 2 3 4 5 6 7 8 9 10 --reseed 10` | 0 | 10 of 10 pass |
| `wrong_tx` | `-i uart16550_smoke --fixed-seed 1` | 1 | TX frame 1 is 0x54, expected 0x55 |
| `wrong_rx` | as above | 1 | RBR byte 0 is 0xAB, expected 0xAA |
| `missing_tx` | as above | 1 | Later frames mismatch in order, then only 3 of 4 frames within 100 us |
| `missing_rx` | as above | 1 | DR not set within 20 us. The resulting abort also leaves a TL-UL request outstanding, so `tlul_assert` reports it at the end; that is a consequence, not the primary failure. |
| `extra_tx` | as above | 1 | Unexpected fifth frame 0x3C, then 5 frames counted instead of 4 |
| `rx_frame_err` | as above | 1 | One error only: a poll read of 0xE8 has FE and LSR[7] set. RBR byte 0 (0xAA) and the end checks still pass. |
| Clean smoke after the controls | `-i smoke --fixed-seed 1` | 0 | Pass |

At the same commit, the existing lint and `pre_dv` flows pass, `reuse lint` passes, and the commit
metadata check passes for the branch. The tool-failure control in
[Negative controls](smoke_contract.md#negative-controls) was not run.

`rx_frame_err` is a check on the bench itself. An LSR read clears FE and LSR[7]
(datasheet Section 8.6.3), so an error seen only by an early poll read must fail the test. At
`15b14b1`, before every poll read was checked, the same control passed wrongly (DVSim exit 0).

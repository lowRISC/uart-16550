# UART16550 design verification

This bench exercises the UART16550 wrapper using OpenTitan agents and common CSR sequences.
It is an initial verification environment, not full V1 sign-off. Functional coverage closure,
random-reset CSR testing, asynchronous alert testing and the V2/V3 features remain outstanding.
Mocha scheduling is tracked separately in lowRISC/mocha#806; a local pass does not establish CI
integration.

- [Testplan](../../data/uart16550_testplan.hjson): implemented and planned testpoints.
- [Smoke contract](smoke_contract.md): authoritative sources, stimulus, expectations and limits.
- [CSR tests](csr_tests.md): generated models, exclusions, bank selection and checking.
- [Validation results](validation_results.md): execution results at their actual revisions.

## Environment

```mermaid
flowchart LR
  Smoke[Directed smoke] --> TL[TL-UL host agent]
  CSR[OpenTitan CSR sequences] --> RAL[Generated main / divisor RAL]
  RAL --> FD[Bounded frontdoor]
  FD --> TL
  TL --> DUT[UART16550]
  UART[UART agent] -->|RX frames| DUT
  DUT -->|TX frames| Check[UART monitor and ordered TX checker]
  Alert[Alert receiver agent] <--> DUT
  DUT --> Assertions[TL-UL and output assertions]
```

The environment is a plain `uvm_env`. It reuses the pinned OpenTitan TL, UART and alert agents,
`csr_utils`, and `dv_base_reg`, without importing the full CIP environment. The wrapper has no
`ALERT_TEST` register, which the standard CIP alert configuration expects.

The smoke runs at 50 MHz, approximately 1 Mbaud, 8N1, with interrupts disabled. It checks reset
setup and configuration, four ordered TX frames, four RX bytes, status on every polling read,
exact completion counts, an empty expected queue and a quiet window. All waits are bounded.

The alert receiver completes the initialization handshake after every reset and acknowledges
alerts. The checker distinguishes DUT alert-output failures from invalid agent-driven ack/ping
inputs. Pings are delayed beyond the test timeout. The agent shares the DUT clock; the DUT's
alert synchronizers remain enabled. This does not provide asynchronous alert qualification.

The two permanently disabled interrupt outputs are asserted low. RX-timeout is asserted low
only for the polled smoke, not for CSR tests that may enable interrupts. Other interrupt behavior
remains in the interrupt testpoint.

## Tests and checking

| Test | Check |
|---|---|
| `uart16550_smoke` | Source-backed TX/RX datapath smoke and global passive checks |
| `uart16550_csr_hw_reset` | Common write-before-reset and HJSON reset readback in each bank |
| `uart16550_csr_rw` | Common randomized register write/readback with access policies |
| `uart16550_csr_bit_bash` | Common bit walking on eligible register fields |
| `uart16550_csr_aliasing` | Common one-register write followed by all-register readback within each bank |
| `uart16550_csr_banking` | DLAB bank isolation, intentional read/write aliases, byte masks and address wrap |

The common sequences compare frontdoor reads against generated RAL expectations. The smoke uses
explicit expected data independently of the driver. TX monitoring is ordered; unexpected frames
and incomplete expected queues fail. No functional covergroups are added by this change; code
coverage and coverage closure are not claimed.

## Running

Use DVSim, FuseSoC and Xcelium 24.03 on PATH. Dependencies are under `vendor/opentitan`, pinned
by `vendor/opentitan.lock.hjson`. The project configuration searches both `hw` and `vendor`.

```sh
dvsim hw/ip/uart16550/dv/uart16550_sim_cfg.hjson -t xcelium -i smoke --fixed-seed 1 --reseed 1
dvsim hw/ip/uart16550/dv/uart16550_sim_cfg.hjson -t xcelium -i csr --fixed-seed 1 --reseed 1
dvsim hw/ip/uart16550/dv/uart16550_sim_cfg.hjson -t xcelium -i nightly
```

Use `--scratch-root <directory outside the repo>` for build outputs and `--waves shm` for debug.
`smoke` selects one datapath run; `csr` selects the five CSR tests; `nightly` selects all six with
ten seeds by default. A pass requires `UART16550_TEST_END_CHECKS_DONE`, the standard
`TEST PASSED CHECKS` report, and a successful DVSim status and exit code.

Smoke checker controls use `--run-opts +smoke_fault=wrong_rx` (other controls are documented in
the smoke contract). The CSR checker control uses the `uart16550_csr_rw` test with
`--run-opts +csr_fault=wrong_readback`; it corrupts returned SCR data without changing the RAL
expectation. Controls must fail, then the corresponding clean test must pass again.

Existing RTL checks remain:

```sh
fusesoc --cores-root=. run --target=lint lowrisc:ip:uart16550
fusesoc --cores-root=. run --target=sim lowrisc:dv:uart16550_tb
```

Generate/check committed RAL and other artifacts with `util/artefacts.py --check`, using the
repository's Python dependencies. Testbench implementation files are under `dv/env`, `dv/tests`
and `dv/tb`; generated models are under `dv/ral`.

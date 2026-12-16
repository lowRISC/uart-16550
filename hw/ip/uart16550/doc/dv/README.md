# UART16550 design verification

The [testplan](../../data/uart16550_testplan.hjson) describes the smoke and register checks,
their sources and exclusions, and the work remaining for V1 and later stages.
Mocha scheduling is tracked separately in lowRISC/mocha#806.

## Environment

```mermaid
flowchart LR
  Test[Test class] --> VSeq[Virtual sequence]
  VSeq --> RAL[Common CSR sequences and RAL]
  RAL --> FD[Register frontdoor]
  FD --> TL[Shared TL transport]
  VSeq --> TL
  TL --> Host[TL host agent]
  VSeq --> UART[UART agent]
  Host <--> DUT[UART16550]
  UART <--> DUT
  Alert[Alert agent] <--> DUT
  Host -->|Completed accesses| Predictor
  Predictor --> Scoreboard
  UART -->|RX and TX frames| Scoreboard
```

Each DVSim selection starts its own test class. The smoke overrides the sequence configuration
to fix the data in the main virtual sequence. Register tests use the three generated models
in the environment configuration. The frontdoor serializes accesses with directed traffic.
Common CSR sequences retain their own RAL comparisons and require read activity in each view.

The TL monitor pairs each response with its request. The predictor tracks successful writes,
including DLAB and the byte mask. Its state is independent of the common sequences' RAL mirrors.
The scoreboard checks reads, matches THR writes with transmitted frames and compares received
frames with RBR reads. The smoke reads LSR with four TX bytes outstanding and checks that
THRE and TEMT are low. A transmit FIFO reset discards queued bytes and preserves a frame
already on the wire. During the stop bit the next byte may have loaded before the monitor
publishes the current frame. The scoreboard keeps the current frame mandatory and allows
one possible successor until an idle read with the monitor idle. The banking test requires
both frames in the two stop-bit cases. Early TEMT is tracked in lowRISC/uart-16550#22.

After reset the sequence allows 1000 clocks for the alert monitor to observe initialization.
The environment accepts acknowledged ping responses and reports other alert events, including
ping timeouts. It also checks the receiver's differential encoding after initialization.

For passive reuse, depend on the `lowrisc:dv:uart16550_env` FuseSoC core and call
`cfg.set_passive()` before building the environment. Supply the clock, reset, TL, UART and
alert interfaces and drive them externally. No virtual sequencer or frontdoors are installed
in this mode. Leave the expected counts unset for variable traffic.

When observing another block bench, share its TL interface and use separate UART and alert
interfaces for the passive monitors. The UART monitor generates its own sampling clocks.
Copy RX procedurally, for example with `always @(src.uart_rx) tap.uart_rx = src.uart_rx;`.
A continuous assignment conflicts with the UART interface's clocking block in Xcelium.

The predictor currently covers polled 8N1 transfers and the initial CSR scenarios. Interrupt
priority, FIFO overflow, loopback, framing errors and reset during transfers need further work.

## Running

Use DVSim, FuseSoC and Xcelium 24.03 on PATH. Dependencies are under `vendor/opentitan`, pinned
by `vendor/opentitan.lock.hjson`. The project configuration searches both `hw` and `vendor`.

```sh
dvsim hw/ip/uart16550/dv/uart16550_sim_cfg.hjson -t xcelium -i smoke --fixed-seed 1
dvsim hw/ip/uart16550/dv/uart16550_sim_cfg.hjson -t xcelium -i csr --fixed-seed 1
dvsim hw/ip/uart16550/dv/uart16550_sim_cfg.hjson -t xcelium -i nightly
```

Use `--scratch-root <directory outside the repo>` for build outputs and `--waves shm` for debug.
`smoke` selects one datapath run, `csr` selects the five CSR tests and `nightly` runs the
datapath ten times and each CSR test once by default. The UART agent adds random glitches at the start of each RX bit, so
changing the seed changes the input waveform even though the smoke sends fixed byte values.

DVSim 1.33 shares the `--seeds` list across jobs and generates new seeds when the list runs out.
To run every test with the same three seeds, invoke the suite once per fixed seed.

```sh
for seed in 1 2 3; do
  dvsim hw/ip/uart16550/dv/uart16550_sim_cfg.hjson -t xcelium -i nightly \
    --fixed-seed "$seed" --branch "uart-seed-$seed" || exit 1
done
```

Check `SVSEED set from command line` in each Xcelium run log to verify the actual seed.
A pass requires the standard `TEST PASSED CHECKS` report and a successful DVSim status
and exit code. The base test reports an error if the sequence did not complete.

To debug a mismatch, compare the completed TL access with the serial frame and current DLAB.
For a checker test, apply a temporary RTL mutation in a separate checkout. Confirm that the
intended checker fires and DVSim exits with a failure, then rerun the unmodified suite.

Use the existing FuseSoC targets for RTL lint and pre-DV simulation.

```sh
fusesoc --cores-root=. run --target=lint lowrisc:ip:uart16550
fusesoc --cores-root=. run --target=sim lowrisc:dv:uart16550_tb
```

Generate/check committed RAL and other artifacts with `util/artefacts.py --check`, using the
repository's Python dependencies. Testbench files are under `dv/env`, `dv/seq_lib`, `dv/tests`
and `dv/tb`. Generated models are under `dv/ral`.

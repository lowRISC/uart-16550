# UART16550 CSR tests

## Contract and generation

Expected behavior comes from `data/uart16550_main.hjson`, `uart16550_dl.hjson`,
`uart16550_wo.hjson`, and [register documentation](../registers.md). The main view contains
RBR, IER, IIR, LCR, MCR, LSR, MSR and SCR; the divisor view contains DLL/DLM; the write-only
view contains THR/FCR. Main's HJSON specifies SCR/DLL/DLM reset values of zero.

`util/artefacts.py` generates the three UVM packages with the vendored regtool. They derive from
OpenTitan `dv_base_reg` classes. The wrapper is hand-written RTL, so the test removes reggen's
assumed `u_reg` backdoor paths and performs all checks through TL-UL. This is not an automatically
bound CSR assertion implementation.

## Common sequences

`uart16550_csr_test` runs the unmodified OpenTitan `csr_write_seq` / `csr_hw_reset_seq`,
`csr_rw_seq`, `csr_bit_bash_seq` and `csr_aliasing_seq` from revision `012fb0fe`.
Each test resets before each register view and explicitly selects DLAB for the divisor view.
The reset test writes the eligible CSRs, resets the DUT and model, then checks reset values;
selecting DLAB after reset provides access to DLL/DLM without modifying their contents.
The aliasing sequence checks every register in that view after each write.

A custom frontdoor supplies aligned Get/PutFullData, size=2, mask=0xF accesses using the same
bounded TL transport as the smoke. A semaphore serializes requests from concurrent common
sequences. The sequences predict writes and compare readbacks with no external scoreboard.
The frontdoor propagates TL errors to UVM status; a missing response is fatal after 1000 clocks.
All tests have the existing 1 ms whole-test timeout and a required completion marker.

## Exclusions and directed coverage

Inherited HJSON exclusions are preserved. Additional exclusions prevent read-only aliases from
being written as if they were ordinary RO storage and hold DLAB fixed throughout each view.

| Exclusion | Reason and coverage |
|---|---|
| Main RBR/IIR writes, all common tests | These write THR/FCR. Reset and aliasing still read RBR/IIR; the smoke and banking test check their intentional write/read behavior. |
| LCR.DLAB writes, including pre-reset writes | Random bank changes redirect later CSR accesses. The banking test writes different IER/DLM values, switches banks and checks preservation. |
| HJSON ETBEI, LOOP and FIFO_EN exclusions for non-reset tests | Side effects change IIR/MSR independently of their mirrored values. FIFO_EN is checked through IIR in smoke/banking. Full interrupt/loopback behavior remains explicitly planned under interrupts/line_config. |
| HJSON BREAK_CTRL write exclusion | Drives the serial output low; break behavior remains planned under line_config. |
| Write-only THR/FCR | Not readable through their own address view. Used for directed model writes in banking; observed through TX/RBR and IIR. They are not counted as passing generic readback tests. |

The directed banking test also checks the 32-byte address wrap, writes with byte lane zero
masked off, masked reads returning zero, and upper data bytes being ignored. It transmits a
byte through THR and checks DLL is unchanged. FIFO-clear behavior with queued data remains in
fifo_levels; IIR=0xC1 after FCR=7 only checks FIFO-enable indication and no pending interrupt.

These tests cover eligible full-word CSR behavior plus the listed directed cases. They do not
establish full V1 sign-off: all partial-access permutations, random resets during accesses,
automatically bound CSR assertions, outstanding functional exclusions, coverage and additional
sign-off criteria still need completion. The planned random-reset CSR test stays in V1 rather
than being silently deferred to V2. This block has no regwen-protected CSRs or mapped memories.

## Checker control

`+csr_fault=wrong_readback` flips one bit of the SCR data returned by the frontdoor. It does not
change the DUT, write stimulus or HJSON-derived expectation. Run it with `uart16550_csr_rw` and
confirm a data mismatch, failed DVSim job and nonzero exit; then rerun without the option.

// Copyright lowRISC and contributors (COSMIC project).
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Full-word frontdoor for this initial CSR suite. The test selects a stable DLAB bank before
// running each model's common sequence. Subword/masked accesses are checked separately.
class uart16550_reg_frontdoor extends uvm_reg_frontdoor;
  uart16550_env_cfg cfg;
  bit [31:0] addr;

  `uvm_object_utils(uart16550_reg_frontdoor)
  `uvm_object_new

  virtual task body();
    bit [31:0] rdata;
    bit error;
    cfg.tl_access(rw_info.kind == UVM_WRITE, addr, rw_info.value[0], rdata, error);
    if (rw_info.kind == UVM_READ) begin
      cfg.ral_reads++;
      // Checker QA: corrupt the returned SCR data, leaving the HJSON-derived expectation intact.
      if ($test$plusargs("csr_fault=wrong_readback") && addr == SCR) rdata ^= 1;
      rw_info.value[0] = rdata;
    end else begin
      cfg.ral_writes++;
    end
    rw_info.status = error ? UVM_NOT_OK : UVM_IS_OK;
  endtask
endclass

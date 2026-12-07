// Copyright lowRISC and contributors (COSMIC project).
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Reuse the OpenTitan CSR sequences with HJSON-generated models. Run one DLAB view at a time:
// random writes to DLAB would otherwise redirect unrelated accesses to another register.
class uart16550_csr_test extends uart16550_smoke_test;
  uart16550_main_reg_block main_ral;
  uart16550_dl_reg_block dl_ral;
  uart16550_wo_reg_block wo_ral;
  string csr_test;

  `uvm_component_utils(uart16550_csr_test)
  `uvm_component_new

  function void setup_model(dv_base_reg_block model);
    uvm_reg regs[$];
    model.build(0, null, 32, 32, 4);
    model.lock_model();
    model.get_registers(regs);
    // Reggen's default u_reg hierarchy does not describe this wrapper. Use frontdoor only.
    model.clear_hdl_path("ALL");
    foreach (regs[i]) begin
      uart16550_reg_frontdoor fd = uart16550_reg_frontdoor::type_id::create(
          {model.get_name(), "_", regs[i].get_name(), "_fd"});
      regs[i].clear_hdl_path("ALL");
      fd.cfg = cfg;
      fd.addr = regs[i].get_offset();
      fd.sequencer = cfg.tl_sequencer_h;
      regs[i].set_frontdoor(fd);
    end
    model.default_map.set_sequencer(cfg.tl_sequencer_h, null);
    model.reset();
  endfunction

  virtual task reset_dut();
    cfg.m_uart_agent_cfg.reset_asserted();
    cfg.m_uart_agent_cfg.vif.reset_uart_rx();
    csr_utils_pkg::reset_asserted();
    cfg.clk_rst_vif.apply_reset(.reset_width_clks(20));
    main_ral.reset();
    dl_ral.reset();
    wo_ral.reset();
    csr_utils_pkg::reset_deasserted();
    cfg.m_uart_agent_cfg.reset_deasserted();
    cfg.clk_rst_vif.wait_clks(1);
    // The environment checks the handshake and enforces its 1000-clock deadline on every reset.
    wait (env.alert_init_done);
  endtask

  virtual task run_common(csr_base_seq seq, dv_base_reg_block model);
    seq.models.push_back(model);
    seq.external_checker = 0;  // Common sequences predict writes and compare reads themselves.
    seq.start(null);
    csr_utils_pkg::wait_no_outstanding_access();
  endtask

  virtual task run_view(dv_base_reg_block model, bit divisor_bank);
    csr_base_seq seq;
    reset_dut();
    if (divisor_bank) csr_wr(LCR, 32'h83);
    case (csr_test)
      "hw_reset": begin
        csr_write_seq writes = csr_write_seq::type_id::create("writes_before_reset");
        run_common(writes, model);
        reset_dut();
        if (divisor_bank) csr_wr(LCR, 32'h83);
        seq = csr_hw_reset_seq::type_id::create("hw_reset");
      end
      "rw": seq = csr_rw_seq::type_id::create("rw");
      "bit_bash": seq = csr_bit_bash_seq::type_id::create("bit_bash");
      "aliasing": begin
        csr_aliasing_seq aliases = csr_aliasing_seq::type_id::create("aliasing");
        uvm_reg regs[$];
        model.get_registers(regs);
        // Check every register after EACH write, rather than a sampled chunk of registers.
        aliases.m_chunk_size = 1;
        aliases.m_reads_per_chunk = regs.size();
        seq = aliases;
      end
      default: `uvm_fatal(`gfn, $sformatf("Unknown CSR sequence: %s", csr_test))
    endcase
    `uvm_info(`gfn, $sformatf("Running common %s on %s", csr_test, model.get_name()), UVM_LOW)
    run_common(seq, model);
  endtask

  // Checks the intentional aliases that generic tests must not treat as decode bugs.
  // Values follow the three HJSON views and doc/registers.md, not the RTL implementation.
  virtual task check_banking_and_aliases();
    bit [31:0] rdata;
    bit error;
    uvm_status_e status;
    reset_dut();
    csr_wr(LCR, 32'h83);
    dl_ral.dll.write(status, 32'ha5);
    `DV_CHECK_EQ(status, UVM_IS_OK)
    dl_ral.dlm.write(status, 32'h5a);
    `DV_CHECK_EQ(status, UVM_IS_OK)
    csr_rd_check(DLL, 32'ha5, "DLL bank value");
    csr_rd_check(DLM, 32'h5a, "DLM bank value");

    csr_wr(LCR, 32'h03);
    csr_wr(IER, 32'h0d);  // ETBEI remains clear; no receive data or line error is present.
    csr_rd_check(IER, 32'h0d, "IER separate from DLM");
    csr_rd_check(RBR_THR, 0, "Empty RBR separate from DLL");
    csr_wr(SCR, 32'h3c);
    csr_rd_check(SCR + 32'h20, 32'h3c, "32-byte address wrap");

    // Non-low byte writes cannot change a register; masked reads have no register effect.
    cfg.tl_access(1, SCR, 32'hffffffa5, rdata, error, 4'he);
    csr_rd_check(SCR, 32'h3c, "SCR ignores writes without lane zero");
    cfg.tl_access(0, SCR, 0, rdata, error, 4'he);
    check_value(rdata, 0, "SCR read without lane zero");
    cfg.tl_access(1, SCR, 32'hffffff96, rdata, error, 4'hf);
    csr_rd_check(SCR, 32'h96, "SCR ignores upper data bytes");

    csr_wr(LCR, 32'h83);
    csr_rd_check(DLL, 32'ha5, "DLL survives main-bank accesses");
    csr_rd_check(DLM, 32'h5a, "DLM survives IER write");
    csr_wr(LCR, 32'h03);
    csr_rd_check(IER, 32'h0d, "IER survives bank switch");
    csr_wr(IER, 0);

    // FCR is write-only at the IIR read address. Check its observable enable indication.
    wo_ral.fcr.write(status, 32'h07);
    `DV_CHECK_EQ(status, UVM_IS_OK)
    csr_rd_check(IIR_FCR, 32'hc1, "FCR enable through IIR");
    wo_ral.fcr.write(status, 0);
    `DV_CHECK_EQ(status, UVM_IS_OK)
    csr_rd_check(IIR_FCR, 32'h01, "FCR disable through IIR");

    // THR writes must transmit rather than corrupt DLL; reads at that address still select RBR.
    env.exp_tx_q.push_back(8'h96);
    wo_ral.thr.write(status, 32'h96);
    `DV_CHECK_EQ(status, UVM_IS_OK)
    poll_lsr(8'h60, TxFramesTimeoutNs, rdata);
    #(QuietWindowNs * 1ns);
    `DV_CHECK_EQ(env.tx_frames_seen, 1)
    csr_rd_check(RBR_THR, 0, "THR write is not readable as RBR");
    csr_wr(LCR, 32'h83);
    csr_rd_check(DLL, 32'ha5, "THR did not change DLL");
    csr_rd_check(DLM, 32'h5a, "DLM unchanged");
    csr_wr(LCR, 32'h03);
  endtask

  virtual task run_smoke();
    csr_excl_item excl;
    string csr_fault;
    if (!$value$plusargs("csr_test=%s", csr_test) ||
        !(csr_test inside {"hw_reset", "rw", "bit_bash", "aliasing", "banking"})) begin
      `uvm_fatal(`gfn, "Select +csr_test=hw_reset,rw,bit_bash,aliasing or banking")
    end
    void'($value$plusargs("csr_fault=%s", csr_fault));
    if (!(csr_fault inside {"", "wrong_readback"}))
      `uvm_fatal(`gfn, $sformatf("Unknown CSR checker control: %s", csr_fault))
    if (fault != "") `uvm_fatal(`gfn, "smoke_fault controls require the smoke test")

    main_ral = uart16550_main_reg_block::type_id::create("main_ral");
    dl_ral = uart16550_dl_reg_block::type_id::create("dl_ral");
    wo_ral = uart16550_wo_reg_block::type_id::create("wo_ral");
    setup_model(main_ral);
    setup_model(dl_ral);
    setup_model(wo_ral);
    excl = main_ral.get_excl_item();
    // Reads use RBR/IIR, but writes at these addresses affect THR/FCR, not the RO register.
    excl.add_excl(main_ral.rbr.get_full_name(), CsrExclWrite, CsrAllTests);
    excl.add_excl(main_ral.iir.get_full_name(), CsrExclWrite, CsrAllTests);
    // Also hold DLAB during write-before-reset; otherwise later main-bank writes hit DLL/DLM.
    excl.add_excl(main_ral.lcr.dlab.get_full_name(), CsrExclWrite, CsrAllTests);
    cfg.clk_rst_vif.set_freq_mhz(50);
    if (csr_test == "banking") begin
      check_banking_and_aliases();
    end else begin
      run_view(main_ral, 0);
      run_view(dl_ral, 1);
    end
    `DV_CHECK_GT(cfg.ral_reads + cfg.ral_writes, 0, "No RAL transactions executed")
    `uvm_info(`gfn, $sformatf("CSR %s completed: %0d RAL reads, %0d RAL writes",
                            csr_test, cfg.ral_reads, cfg.ral_writes), UVM_LOW)
    end_checks_done = 1;
  endtask
endclass

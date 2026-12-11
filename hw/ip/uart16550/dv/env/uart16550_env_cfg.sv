// Copyright lowRISC and contributors (COSMIC project).
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class uart16550_env_cfg extends uvm_object;
  virtual clk_rst_if clk_rst_vif;

  tl_sequencer tl_sequencer_h;
  semaphore tl_lock = new(1);
  int unsigned ral_reads, ral_writes;

  tl_agent_cfg    m_tl_agent_cfg;
  uart_agent_cfg  m_uart_agent_cfg;
  alert_agent_cfg m_alert_agent_cfg;

  `uvm_object_utils(uart16550_env_cfg)

  function new(string name = "");
    super.new(name);

    m_tl_agent_cfg = tl_agent_cfg::type_id::create("m_tl_agent_cfg");
    m_tl_agent_cfg.if_mode = Host;
    m_tl_agent_cfg.en_cov  = 0;

    m_uart_agent_cfg = uart_agent_cfg::type_id::create("m_uart_agent_cfg");
    m_uart_agent_cfg.if_mode = Device;  // drives cio_rx_i, monitors cio_tx_o
    m_uart_agent_cfg.en_cov  = 0;

    // is_async selects the agent clock, not the DUT AlertAsyncOn synchronizers.
    // This smoke uses the DUT clock; asynchronous clock/skew testing is later work.
    // Alert receiver, synchronous to the DUT clock. It performs the documented initialization
    // handshake after reset and acks any alert. The default response sequence also starts a ping
    // sequence; push the ping delay (in clock cycles) far beyond the 1 ms whole-test limit so that
    // no ping is sent in V1.
    m_alert_agent_cfg = alert_agent_cfg::type_id::create("m_alert_agent_cfg");
    m_alert_agent_cfg.if_mode        = Device;
    m_alert_agent_cfg.is_async       = 0;
    m_alert_agent_cfg.en_cov         = 0;
    m_alert_agent_cfg.ping_delay_min = 1_000_000;
    m_alert_agent_cfg.ping_delay_max = 1_000_000;
  endfunction
  // Serialize raw and RAL traffic; every request has a bounded response wait.
  virtual task tl_access(bit write, bit [31:0] addr, bit [31:0] wdata,
                         output bit [31:0] rdata, output bit error,
                         input bit [3:0] byte_en = 4'hf);
    tl_host_single_seq#() seq = tl_host_single_seq#()::type_id::create("seq");
    tl_lock.get(1);
    seq.min_req_delay          = 0;
    seq.max_req_delay          = 0;
    seq.control_addr_alignment = 1;
    seq.control_rand_size      = 1;
    seq.control_rand_opcode    = 1;
    `DV_CHECK_RANDOMIZE_WITH_FATAL(seq,
        write  == local::write;
        addr   == local::addr;
        data   == local::wdata;
        mask   == local::byte_en;
        size   == 2;
        opcode == (!local::write ? tlul_pkg::Get :
                   (local::byte_en == 4'hf ? tlul_pkg::PutFullData : tlul_pkg::PutPartialData));)
    fork begin : isolation_fork
      fork
        seq.start(tl_sequencer_h);
        begin
          clk_rst_vif.wait_clks(1000);
          `uvm_fatal(`gfn, $sformatf("No TL-UL response within %0d clocks (addr 0x%02x)",
                                     1000, addr))
        end
      join_any
      disable fork;
    end join
    error = seq.rsp.d_error !== 1'b0;
    if (error) begin
      `uvm_error(`gfn, $sformatf("d_error on %s of addr 0x%02x", write ? "write" : "read", addr))
    end
    rdata = seq.rsp.d_data;
    tl_lock.put(1);
  endtask

endclass

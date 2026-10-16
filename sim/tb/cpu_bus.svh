// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// cpu_bus.svh -- `include inside a testbench module, after nubus_backplane.svh.
//
// The 68030 clock and bus nets, the MC68030 model, and nc30_core between that
// bus and the NuBus backplane. The CPU clock period comes from +cpu_period=<ns>
// (default 40, the IIci's 25 MHz).
//
// Control lines are tri1, as the pull-ups on a real board make them; three-state
// outputs of the core become drivers of these nets with their enables, open-
// collector ones pull low.

real cpu_period = 40.0;
logic clk_cpu = 1'b0;
initial begin
  if (!$value$plusargs("cpu_period=%f", cpu_period)) cpu_period = 40.0;
  // 40 us without a termination: past the 25.6 us NuBus timeout plus arbitration.
  u_cpu.watchdog = int'(40_000.0 / cpu_period);
  forever begin
    #(cpu_period / 2.0) clk_cpu = ~clk_cpu;
  end
end

tri   [31:0] cpu_a;
tri   [31:0] cpu_d;
tri   [2:0]  cpu_fc;
tri   [1:0]  cpu_siz;
tri1         cpu_rw;
tri1         cpu_as_n;
tri1         cpu_ds_n;
tri1         cpu_rmc_n;
tri1  [1:0]  cpu_dsack_n;
tri1         cpu_ciin_n;
tri1         cpu_berr_n;
tri1         cpu_halt_n;
tri1         cpu_br_n;
tri1         cpu_bgack_n;
tri1         cpu_sterm_n;
logic        cpu_bg_n;

m68030_bfm u_cpu (
    .clk(clk_cpu), .a(cpu_a), .fc(cpu_fc), .siz(cpu_siz), .rw(cpu_rw),
    .as_n(cpu_as_n), .ds_n(cpu_ds_n), .rmc_n(cpu_rmc_n), .d(cpu_d),
    .dsack_n(cpu_dsack_n), .berr_n(cpu_berr_n), .halt_n(cpu_halt_n), .ciin_n(cpu_ciin_n),
    .br_n(cpu_br_n), .bg_n(cpu_bg_n), .bgack_n(cpu_bgack_n));

// ---------------------------------------------------------------- the bridge
logic        rst_n = 1'b0;
logic [3:0]  dut_id_n = 4'hF;          // slot $0: the main logic board

logic [31:0] c_a_o, c_d_o;
logic [2:0]  c_fc_o;
logic [1:0]  c_siz_o, c_dsack_n_o;
logic        c_rw_o, c_as_n_o, c_ds_n_o, c_mst_oe, c_d_oe, c_ciin_n_o, c_dsack_oe;
logic        c_berr_n_o, c_halt_n_o, c_br_n_o, c_bgack_n_o;

logic [31:0] n_ad_n_o;
logic        n_ad_oe;
logic [1:0]  n_tm_n_o;
logic        n_tm_oe, n_start_n_o, n_start_oe, n_ack_n_o, n_ack_oe, n_rqst_n_o;
logic [3:0]  n_arb_n_o;

nc30_core #(.TIMEOUT_CYCLES(256)) u_dut (
    .rst_n(rst_n),
    .clk_cpu(clk_cpu),
    .a_i(cpu_a), .a_o(c_a_o), .fc_i(cpu_fc), .fc_o(c_fc_o), .siz_i(cpu_siz), .siz_o(c_siz_o),
    .rw_i(cpu_rw), .rw_o(c_rw_o), .as_n_i(cpu_as_n), .as_n_o(c_as_n_o),
    .ds_n_i(cpu_ds_n), .ds_n_o(c_ds_n_o), .mst_oe(c_mst_oe),
    .d_i(cpu_d), .d_o(c_d_o), .d_oe(c_d_oe), .rmc_n_i(cpu_rmc_n),
    .dsack_n_i(cpu_dsack_n), .dsack_n_o(c_dsack_n_o), .ciin_n_o(c_ciin_n_o), .dsack_oe(c_dsack_oe),
    .sterm_n_i(cpu_sterm_n), .berr_n_i(cpu_berr_n), .berr_n_o(c_berr_n_o),
    .halt_n_i(cpu_halt_n), .halt_n_o(c_halt_n_o), .br_n_o(c_br_n_o), .bg_n_i(cpu_bg_n),
    .bgack_n_i(cpu_bgack_n), .bgack_n_o(c_bgack_n_o),
    .nub_clk(nub_clk), .nub_reset_n_i(1'b1), .nub_id_n_i(dut_id_n),
    .nub_ad_n_i(ad_n), .nub_ad_n_o(n_ad_n_o), .nub_ad_oe(n_ad_oe),
    .nub_tm_n_i(tm_n), .nub_tm_n_o(n_tm_n_o), .nub_tm_oe(n_tm_oe),
    .nub_start_n_i(start_n), .nub_start_n_o(n_start_n_o), .nub_start_oe(n_start_oe),
    .nub_ack_n_i(ack_n), .nub_ack_n_o(n_ack_n_o), .nub_ack_oe(n_ack_oe),
    .nub_rqst_n_i(rqst_n), .nub_rqst_n_o(n_rqst_n_o),
    .nub_arb_n_i(arb_n), .nub_arb_n_o(n_arb_n_o));

// 68030 side
assign cpu_a       = c_mst_oe   ? c_a_o       : 'z;
assign cpu_fc      = c_mst_oe   ? c_fc_o      : 'z;
assign cpu_siz     = c_mst_oe   ? c_siz_o     : 'z;
assign cpu_rw      = c_mst_oe   ? c_rw_o      : 1'bz;
assign cpu_as_n    = c_mst_oe   ? c_as_n_o    : 1'bz;
assign cpu_ds_n    = c_mst_oe   ? c_ds_n_o    : 1'bz;
assign cpu_d       = c_d_oe     ? c_d_o       : 'z;
assign cpu_dsack_n = c_dsack_oe ? c_dsack_n_o : 'z;
assign cpu_ciin_n  = c_dsack_oe ? c_ciin_n_o  : 1'bz;
assign cpu_berr_n  = c_berr_n_o  ? 1'bz : 1'b0;
assign cpu_halt_n  = c_halt_n_o  ? 1'bz : 1'b0;
assign cpu_br_n    = c_br_n_o    ? 1'bz : 1'b0;
assign cpu_bgack_n = c_bgack_n_o ? 1'bz : 1'b0;

// NuBus side
assign ad_drv    = n_ad_oe    ? n_ad_n_o    : 'z;
assign tm_drv    = n_tm_oe    ? n_tm_n_o    : 'z;
assign start_drv = n_start_oe ? n_start_n_o : 1'bz;
assign ack_drv   = n_ack_oe   ? n_ack_n_o   : 1'bz;
assign rqst_n    = n_rqst_n_o ? 1'bz : 1'b0;
for (genvar k = 0; k < 4; k++) begin : g_dut_arb
  assign arb_n[k] = n_arb_n_o[k] ? 1'bz : 1'b0;
end

// Reset: both clocks run; release in the middle of a NuBus high phase.
task automatic reset_dut;
  rst_n = 1'b0;
  repeat (4) @(posedge nub_clk);
  #10 rst_n = 1'b1;
  repeat (2) @(posedge nub_clk);
  bp_check = 1;
endtask

// ---------------------------------------------------------------- 68030 checks
int cpu_errors = 0;

// UM 7.3.1 state 5: the slave removes DSACK within about one clock of seeing AS
// negated. Checked on the bridge's own pins: a clock after a rising edge that saw
// AS negated, its DSACK must be negated or released.
logic as_prev1 = 1'b1;
always @(posedge clk_cpu) begin
  if (rst_n && as_prev1 === 1'b1 && c_dsack_oe && c_dsack_n_o !== 2'b11) begin
    cpu_errors++;
    $display("  FAIL %0t: bridge DSACK still asserted a clock after AS negated", $time);
  end
  if (rst_n && c_dsack_oe && $isunknown(c_dsack_n_o)) begin
    cpu_errors++;
    $display("  FAIL %0t: bridge DSACK unknown", $time);
  end
  as_prev1 = cpu_as_n;
end

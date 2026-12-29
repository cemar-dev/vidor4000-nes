/*
 * PLL e uscita video del NES per Vidor 4000.
 */

// Da 48 MHz: 50 MHz (NES), 125 MHz (5 x pixel) e 25 MHz (pixel)
module nes_pll
(
    input  clk48,
    output clk50,
    output clk125,
    output clk25
);
    wire [4:0] clk;

    altpll #(
        .intended_device_family ("Cyclone 10 LP"),
        .lpm_type               ("altpll"),
        .operation_mode         ("NORMAL"),
        .compensate_clock       ("CLK0"),
        .inclk0_input_frequency (20833),
        .clk0_multiply_by       (25),
        .clk0_divide_by         (24),
        .clk0_duty_cycle        (50),
        .clk0_phase_shift       ("0"),
        .clk1_multiply_by       (125),
        .clk1_divide_by         (48),
        .clk1_duty_cycle        (50),
        .clk1_phase_shift       ("0"),
        .clk2_multiply_by       (25),
        .clk2_divide_by         (48),
        .clk2_duty_cycle        (50),
        .clk2_phase_shift       ("0"),
        .port_inclk0            ("PORT_USED"),
        .port_clk0              ("PORT_USED"),
        .port_clk1              ("PORT_USED"),
        .port_clk2              ("PORT_USED"),
        .width_clock            (5)
    ) altpll_component (
        .inclk ({1'b0, clk48}),
        .clk   (clk)
    );

    assign clk50  = clk[0];
    assign clk125 = clk[1];
    assign clk25  = clk[2];
endmodule

// Tre canali TMDS piu' il clock, serializzati a doppio fronte (solo video)
module video_out
(
    input        clk_pixel,
    input        clk_bit,          // 5 x clk_pixel, stesso PLL
    input  [7:0] r, g, b,
    input        hs, vs, de,
    output [2:0] tmds,
    output       tmds_clk
);
    wire [9:0] blue, green, red;

    TMDS_ENCODER enc_b (.iCLK(clk_pixel), .iRESET(1'b0), .iDATA(b),
                        .iCTRL({vs, hs}), .iDE(de), .oTMDS(blue));
    TMDS_ENCODER enc_g (.iCLK(clk_pixel), .iRESET(1'b0), .iDATA(g),
                        .iCTRL(2'b00), .iDE(de), .oTMDS(green));
    TMDS_ENCODER enc_r (.iCLK(clk_pixel), .iRESET(1'b0), .iDATA(r),
                        .iCTRL(2'b00), .iDE(de), .oTMDS(red));

    // un registro in piu' prima di passare al clock veloce
    reg [9:0] out0, out1, out2;

    always @(posedge clk_pixel)
    begin
        out0 <= blue;
        out1 <= green;
        out2 <= red;
    end

    // 10 bit per pixel = 5 cicli da 2 bit, bit 0 per primo
    reg [2:0] phase = 3'd0;
    reg       load  = 1'b0;
    reg [9:0] sh0, sh1, sh2, shc;

    always @(posedge clk_bit)
    begin
        phase <= (phase == 3'd4) ? 3'd0 : phase + 1'b1;
        load  <= (phase == 3'd4);

        sh0 <= load ? out0           : {2'b00, sh0[9:2]};
        sh1 <= load ? out1           : {2'b00, sh1[9:2]};
        sh2 <= load ? out2           : {2'b00, sh2[9:2]};
        shc <= load ? 10'b0000011111 : {2'b00, shc[9:2]};
    end

    altddio_out #(
        .width                  (4),
        .intended_device_family ("Cyclone 10 LP"),
        .lpm_type               ("altddio_out")
    ) ddio (
        .outclock (clk_bit),
        .datain_h ({shc[0], sh2[0], sh1[0], sh0[0]}),
        .datain_l ({shc[1], sh2[1], sh1[1], sh0[1]}),
        .dataout  ({tmds_clk, tmds})
    );
endmodule

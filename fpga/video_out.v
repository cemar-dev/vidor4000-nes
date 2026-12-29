/*
 * PLL e uscita video del NES per Vidor 4000.
 */

// Da 48 MHz: 50 MHz (NES), 125 MHz (5 x pixel), 25 MHz (pixel) e 75 MHz
// per la SDRAM, diretto e in opposizione di fase (piedino di clock)
module nes_pll
(
    input  clk48,
    output clk50,
    output clk125,
    output clk25,
    output clk75,
    output clk75n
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
        .clk3_multiply_by       (25),
        .clk3_divide_by         (16),
        .clk3_duty_cycle        (50),
        .clk3_phase_shift       ("0"),
        .clk4_multiply_by       (25),
        .clk4_divide_by         (16),
        .clk4_duty_cycle        (50),
        .clk4_phase_shift       ("6667"),
        .port_inclk0            ("PORT_USED"),
        .port_clk0              ("PORT_USED"),
        .port_clk1              ("PORT_USED"),
        .port_clk2              ("PORT_USED"),
        .port_clk3              ("PORT_USED"),
        .port_clk4              ("PORT_USED"),
        .width_clock            (5)
    ) altpll_component (
        .inclk ({1'b0, clk48}),
        .clk   (clk)
    );

    assign clk50  = clk[0];
    assign clk125 = clk[1];
    assign clk25  = clk[2];
    assign clk75  = clk[3];
    assign clk75n = clk[4];
endmodule

// HDMI 640x480 con audio a 48 kHz
module video_out
(
    input        clk_pixel,        // 25 MHz
    input        clk_bit,          // 5 x clk_pixel, stesso PLL
    input  [7:0] r, g, b,
    input        hs, vs, de,       // sincronismi attivi bassi
    input [15:0] audio,
    input        audio_t,          // cambia a ogni nuovo campione
    output [2:0] tmds,
    output       tmds_clk
);
    reg [3:0] start = 4'd0;
    always @(posedge clk_pixel)
        if (start != 4'd15)
            start <= start + 1'b1;

    HDMI_TX #(
        .SYNC      (1'b0),
        .AUDIO_NUM (12'd6),        // 48000 / 25000000
        .AUDIO_DEN (12'd3125),
        .CTS       (20'd25000)
    ) tx (
        .iCLK_PIXEL (clk_pixel), .iCLK_BIT (clk_bit), .iRESET (start != 4'd15),
        .iRED (r), .iGREEN (g), .iBLUE (b),
        .iHSYNC (hs), .iVSYNC (vs), .iDE (de),
        .iAUDIO (audio), .iAUDIO_TOGGLE (audio_t),
        .oTMDS (tmds), .oTMDS_CLK (tmds_clk)
    );
endmodule

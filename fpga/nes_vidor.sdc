create_clock -name CLOCK -period 20.833 [get_ports CLOCK]
derive_pll_clocks
derive_clock_uncertainty

# La CPU avanza una volta ogni 28 colpi di clock: i dati hanno molti cicli
# per arrivare. Il segnale di avanzamento CE resta vincolato a un ciclo.
set cpu [get_registers {*T65:cpu|*}]
set bus [get_registers {*nes_core:core|ad_q[*] *nes_core:core|do_q[*] *nes_core:core|w_q}]
set dati [get_registers {*nes_core:core|din_q[*] *nes_core:core|rdy_q *nes_core:core|nmi_n_q *nes_core:core|irq_n_q}]
set_multicycle_path -setup 8 -from $cpu -to $cpu
set_multicycle_path -hold  7 -from $cpu -to $cpu
set_multicycle_path -setup 8 -from $cpu -to $bus
set_multicycle_path -hold  7 -from $cpu -to $bus
set_multicycle_path -setup 8 -from $dati -to $cpu
set_multicycle_path -hold  7 -from $dati -to $cpu

# SPI lenta, risincronizzata nella FPGA
set_false_path -from [get_ports {SPI_*}]
set_false_path -to [get_ports {SPI_*}]
set_false_path -to [get_ports {HDMI_*}]

# SDRAM AS4C4M16SA-7: tAC 6.0 ns, tOH 2.5 ns, tIS 2.0 ns, tIH 1.0 ns
create_generated_clock -name SDRAM_CLK \
    -source [get_pins {pll|altpll_component|auto_generated|pll1|clk[4]}] \
    [get_ports {SDRAM_CLK}]
derive_clock_uncertainty
set sd_out [get_ports {SDRAM_ADDR[*] SDRAM_BA[*] SDRAM_CASN SDRAM_CKE SDRAM_CSN SDRAM_DQM[*] SDRAM_RASN SDRAM_WEN SDRAM_DQ[*]}]
set_output_delay -clock SDRAM_CLK -max  2.0 $sd_out
set_output_delay -clock SDRAM_CLK -min -1.0 $sd_out
set_input_delay -clock SDRAM_CLK -max 6.0 [get_ports {SDRAM_DQ[*]}]
set_input_delay -clock SDRAM_CLK -min 2.5 [get_ports {SDRAM_DQ[*]}]

# Fra console (50 MHz) e SDRAM (75 MHz): indirizzo e dati sono pronti un
# clock prima del turno, la risposta si legge un clock abbondante dopo
set verso [get_registers {*nes_core:core|sd_a[*] *nes_core:core|sd_d[*] *nes_core:core|sd_be[*] *nes_core:core|srd *nes_core:core|swr}]
set_multicycle_path -setup -start 2 -from $verso -to [get_registers {*SDRAM_SLOT:sdram|*}]
set_multicycle_path -hold  -start 1 -from $verso -to [get_registers {*SDRAM_SLOT:sdram|*}]
set_multicycle_path -setup -end 2 -from [get_registers {*SDRAM_SLOT:sdram|oDATA[*]}] -to [get_registers {*nes_core:core|*}]
set_multicycle_path -hold  -end 1 -from [get_registers {*SDRAM_SLOT:sdram|oDATA[*]}] -to [get_registers {*nes_core:core|*}]

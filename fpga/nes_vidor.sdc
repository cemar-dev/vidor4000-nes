create_clock -name CLOCK -period 20.833 [get_ports CLOCK]
derive_pll_clocks
derive_clock_uncertainty

# La CPU avanza una volta ogni 28 colpi di clock: i dati hanno molti cicli
# per arrivare. Il segnale di avanzamento CE resta vincolato a un ciclo.
set cpu [get_registers {*CPU_6502:cpu|*}]
set_multicycle_path -setup 8 -from $cpu -to $cpu
set_multicycle_path -hold  7 -from $cpu -to $cpu
set_multicycle_path -setup 8 -from $cpu -to [get_registers {*nes_core:core|pc_q[*] *nes_core:core|ad_q[*] *nes_core:core|do_q[*] *nes_core:core|w_q *nes_core:core|r_q}]
set_multicycle_path -hold  7 -from $cpu -to [get_registers {*nes_core:core|pc_q[*] *nes_core:core|ad_q[*] *nes_core:core|do_q[*] *nes_core:core|w_q *nes_core:core|r_q}]
set_multicycle_path -setup 8 -from [get_registers {*nes_core:core|din_q[*]}] -to $cpu
set_multicycle_path -hold  7 -from [get_registers {*nes_core:core|din_q[*]}] -to $cpu

# SPI lenta, risincronizzata nella FPGA
set_false_path -from [get_ports {SPI_*}]
set_false_path -to [get_ports {SPI_*}]
set_false_path -to [get_ports {HDMI_*}]

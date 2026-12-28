## =====================================
## ARTY A7-35T
## =====================================

## CLOCK 100 MHz
set_property -dict { PACKAGE_PIN E3 IOSTANDARD LVCMOS33 } [get_ports { CLK100MHZ }]
create_clock -add -name sys_clk_pin -period 10.00 -waveform {0 5} [get_ports { CLK100MHZ }]

## RESET - BTN0
set_property -dict { PACKAGE_PIN D9 IOSTANDARD LVCMOS33 } [get_ports { reset_btn }]

## LED (LD4..LD7)
set_property -dict { PACKAGE_PIN H5  IOSTANDARD LVCMOS33 } [get_ports { led[0] }]
set_property -dict { PACKAGE_PIN J5  IOSTANDARD LVCMOS33 } [get_ports { led[1] }]
set_property -dict { PACKAGE_PIN T9  IOSTANDARD LVCMOS33 } [get_ports { led[2] }]
set_property -dict { PACKAGE_PIN T10 IOSTANDARD LVCMOS33 } [get_ports { led[3] }]

## I2C - PMOD JA (internal pull-up enabled for open-drain I2C bus)
set_property -dict { PACKAGE_PIN G13 IOSTANDARD LVCMOS33 PULLUP true } [get_ports { i2c_scl }]
set_property -dict { PACKAGE_PIN B11 IOSTANDARD LVCMOS33 PULLUP true } [get_ports { i2c_sda }]

## USB-UART TX (FPGA -> PC, 115200 8N1)
set_property -dict { PACKAGE_PIN D10 IOSTANDARD LVCMOS33 } [get_ports { uart_tx }]

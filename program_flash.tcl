# Записывает в конфигурационную SPI flash платы (Micron, 16 МБ) битстрим с
# адреса 0 и программу (make_flash_image.ps1) с 0x40_0000, проверяет запись и
# перезагружает FPGA из flash (boot_hw_device — как кнопка PROG).
# СТИРАЕТ прежнее содержимое затрагиваемых секторов flash.
#   vivado -mode batch -source program_flash.tcl -tclargs <bit> <flash_app.bin>
if {[llength $argv] < 2} { error "usage: program_flash.tcl <bitfile> <flash_app.bin>" }
set bitfile [file normalize [lindex $argv 0]]
set appfile [file normalize [lindex $argv 1]]
set mcs     [file normalize "./flash.mcs"]
# адрес данных во flash: 0x400000 (boot.c, FreeRTOS) или 0x180000 (lboot.c, Linux)
# (не через expr: он превратил бы "0x00180000" в десятичное 1572864, а write_cfgmem
#  читает адрес как шестнадцатеричный)
set daddr   "0x00400000"
if {[llength $argv] > 2} { set daddr [lindex $argv 2] }

write_cfgmem -force -format mcs -size 16 -interface SPIx4 \
    -loadbit  "up 0x00000000 $bitfile" \
    -loaddata "up $daddr $appfile" \
    -file $mcs
puts "MCS_OK: $mcs"

open_hw_manager
connect_hw_server
open_hw_target
set dev [lindex [get_hw_devices xc7a35t*] 0]
current_hw_device $dev
refresh_hw_device -update_hw_probes false $dev

# JEDEC ID платы 20 BA 18 — Micron 128 Мбит; в разных версиях Vivado/ревизиях
# платы это mt25ql128 или n25q128 (одинаковый набор команд)
set part ""
foreach p {mt25ql128-spi-x1_x2_x4 n25q128-3.3v-spi-x1_x2_x4} {
    set c [get_cfgmem_parts -quiet $p]
    if {[llength $c]} { set part [lindex $c 0]; break }
}
if {$part eq ""} { error "не найден cfgmem part для Micron 128 Мбит" }
puts "CFGMEM_PART: $part"

create_hw_cfgmem -hw_device $dev -mem_dev $part
set cm [get_property PROGRAM.HW_CFGMEM $dev]
set_property PROGRAM.ADDRESS_RANGE          {use_file}  $cm
set_property PROGRAM.FILES                  [list $mcs] $cm
set_property PROGRAM.PRM_FILE               {}          $cm
set_property PROGRAM.UNUSED_PIN_TERMINATION {pull-none} $cm
set_property PROGRAM.BLANK_CHECK 0 $cm
set_property PROGRAM.ERASE       1 $cm
set_property PROGRAM.CFG_PROGRAM 1 $cm
set_property PROGRAM.VERIFY      1 $cm
set_property PROGRAM.CHECKSUM    0 $cm

# косвенная прошивка: в FPGA сначала грузится служебный дизайн Vivado
create_hw_bitstream -hw_device $dev [get_property PROGRAM.HW_CFGMEM_BITFILE $dev]
program_hw_devices $dev
refresh_hw_device $dev
program_hw_cfgmem -hw_cfgmem $cm
puts "FLASH_OK"

# перезагрузить FPGA из flash — как после включения питания
boot_hw_device $dev
puts "BOOT_FROM_FLASH"
close_hw_target
close_hw_manager

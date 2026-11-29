# Перезагрузить FPGA из flash (как кнопка PROG / включение питания), ничего не записывая.
#   vivado -mode batch -source reboot_from_flash.tcl
open_hw_manager
connect_hw_server
open_hw_target
set dev [lindex [get_hw_devices xc7a35t*] 0]
current_hw_device $dev
boot_hw_device $dev
puts "BOOT_FROM_FLASH"
close_hw_target
close_hw_manager

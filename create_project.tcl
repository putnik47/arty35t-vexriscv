# Запуск: vivado -mode batch -source create_project.tcl
set proj_name "vex_project"
create_project $proj_name ./$proj_name -part xc7a35ticsg324-1L -force
add_files -norecurse {
    ./third_party/vexriscv/VexRiscv.v
    ./src/simpleuart.v
    ./src/vex_top.v
}
set_property top vex_top [current_fileset]
# загрузчик (build_boot.ps1) зашивается в BRAM при синтезе
add_files -norecurse ./firmware/firmware.hex
set_property file_type "Memory Initialization Files" [get_files firmware.hex]
add_files -fileset constrs_1 -norecurse ./constraints/arty_a7_35t_vex.xdc
update_compile_order -fileset sources_1
puts "CREATE_PROJECT_OK"

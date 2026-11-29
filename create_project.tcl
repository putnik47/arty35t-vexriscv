# Запуск: vivado -mode batch -source create_project.tcl
# Пересоздаёт проект: VexRiscv SoC + MIG (ip/mig.prj, как в arty35t-picorv32).
set proj_name "vex_project"
set proj_dir  "./$proj_name"
create_project $proj_name $proj_dir -part xc7a35ticsg324-1L -force

create_ip -name mig_7series -vendor xilinx.com -library ip -module_name mig_7series_0
set_property CONFIG.XML_INPUT_FILE [file normalize "./ip/mig.prj"] [get_ips mig_7series_0]
generate_target {instantiation_template} [get_ips mig_7series_0]
generate_target all [get_ips mig_7series_0]
set ip_root [file normalize "$proj_dir/$proj_name.gen/sources_1/ip/mig_7series_0/mig_7series_0"]

add_files -norecurse {
    ./third_party/vexriscv/VexRiscv.v
    ./src/simpleuart.v
    ./src/ddr3_wb_bridge.v
    ./src/ddr3_arbiter.v
    ./src/ddr3_dma.v
    ./src/eth_periph.v
    ./src/mii_rx.v
    ./src/mii_tx.v
    ./src/mdio_ctrl.v
    ./src/clk_25m_gen.v
    ./src/reset_gen.v
    ./src/qspi_ctrl.v
    ./src/vex_soc.v
    ./src/vex_top.v
}
set_property top vex_top [current_fileset]

# загрузчик (build_boot.ps1) зашивается в BRAM при синтезе
add_files -norecurse ./firmware/firmware.hex
set_property file_type "Memory Initialization Files" [get_files firmware.hex]

add_files -fileset constrs_1 -norecurse ./constraints/arty_a7_35t_vex.xdc
add_files -fileset constrs_1 -norecurse "$ip_root/user_design/constraints/mig_7series_0.xdc"
update_compile_order -fileset sources_1
puts "CREATE_PROJECT_OK"

# Запуск: vivado -mode batch -source create_linux_project.tcl
# Проект linux_project: linux_top (VexRiscv SMP + DDR3 + LiteUART + QSPI) + MIG (ip/mig.prj).
set proj_name "linux_project"
set proj_dir  "./$proj_name"
create_project $proj_name $proj_dir -part xc7a35ticsg324-1L -force

create_ip -name mig_7series -vendor xilinx.com -library ip -module_name mig_7series_0
set_property CONFIG.XML_INPUT_FILE [file normalize "./ip/mig.prj"] [get_ips mig_7series_0]
generate_target {instantiation_template} [get_ips mig_7series_0]
generate_target all [get_ips mig_7series_0]
set ip_root [file normalize "$proj_dir/$proj_name.gen/sources_1/ip/mig_7series_0/mig_7series_0"]

add_files -norecurse {
    ./third_party/vexriscv_smp/VexRiscvLitexSmpCluster_Cc1_Iw32Is4096Iy1_Dw32Ds4096Dy1_ITs4DTs4_Ood_Wm.v
    ./third_party/vexriscv_smp/Ram_1w_1rs_Generic.v
    ./src/ddr3_wb_bridge.v
    ./src/ddr3_arbiter.v
    ./src/reset_gen.v
    ./src/qspi_ctrl.v
    ./src/linux/liteuart.v
    ./src/linux/linux_soc.v
    ./src/linux/linux_top.v
}
set_property top linux_top [current_fileset]

# загрузчик Linux (build_lboot.ps1) зашивается в BRAM при синтезе
add_files -norecurse ./firmware/lboot.hex
set_property file_type "Memory Initialization Files" [get_files lboot.hex]

add_files -fileset constrs_1 -norecurse ./constraints/arty_a7_35t_linux.xdc
add_files -fileset constrs_1 -norecurse "$ip_root/user_design/constraints/mig_7series_0.xdc"
update_compile_order -fileset sources_1
puts "CREATE_PROJECT_OK"

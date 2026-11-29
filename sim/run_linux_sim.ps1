# Симуляция linux_soc: lboot в BRAM, образ LNXB в модели flash.
#   powershell -File sim\run_linux_sim.ps1                       # smp_test.c вместо OpenSBI
#   powershell -File sim\run_linux_sim.ps1 -Image linux_flash.bin -TmaxUs 200000
param([string]$Image = "", [int]$TmaxUs = 20000)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$viv = "C:\Xilinx\Vivado\2024.2"
$tc = "C:\msys64-arm64\clangarm64\bin"
$env:PATH = "$viv\bin;$tc;$env:PATH"
$work = Join-Path $root "sim\xsim_linux"
New-Item -ItemType Directory -Force $work | Out-Null

Push-Location $root
try {
    powershell -NoProfile -ExecutionPolicy Bypass -File build_lboot.ps1
    if ($LASTEXITCODE -ne 0) { throw "build_lboot" }
    Copy-Item firmware\lboot.hex (Join-Path $work "lboot.hex")
    if (-not $Image) {
        $t = @("--target=riscv32-unknown-elf", "-march=rv32ima_zicsr_zifencei", "-mabi=ilp32")
        $o = Join-Path $work "smp_test"
        & clang @t -c firmware_c/linux/crt0_m.s -o "$o.crt0.o"
        & clang @t -nostdlib -ffreestanding -O2 -c firmware_c/linux/smp_test.c -o "$o.o"
        & riscv32-unknown-elf-ld --no-warn-rwx-segments -T firmware_c/linux/link_m.ld -o "$o.elf" "$o.crt0.o" "$o.o"
        & riscv32-unknown-elf-objcopy -O binary "$o.elf" "$o.bin"
        if ($LASTEXITCODE -ne 0) { throw "smp_test" }
        $Image = Join-Path $work "smp_flash.bin"
        python make_linux_image.py -o $Image --entry 0x40F00000 "$o.bin@0x40F00000"
        if ($LASTEXITCODE -ne 0) { throw "make_linux_image" }
    }
    $fb = [System.IO.File]::ReadAllBytes((Resolve-Path $Image))
    if ($fb.Length -gt 4194304) { throw "модель flash держит 4 МБ образа" }
    [System.IO.File]::WriteAllLines((Join-Path $work "flash.hex"), [string[]]($fb | ForEach-Object { "{0:x2}" -f $_ }))
} finally { Pop-Location }

$names = @(
    "third_party/vexriscv_smp/VexRiscvLitexSmpCluster_Cc1_Iw32Is4096Iy1_Dw32Ds4096Dy1_ITs4DTs4_Ood_Wm.v",
    "third_party/vexriscv_smp/Ram_1w_1rs_Generic.v",
    "src/ddr3_wb_bridge.v", "src/ddr3_arbiter.v", "src/qspi_ctrl.v",
    "src/linux/liteuart.v", "src/linux/linux_soc.v"
)
$lines = New-Object System.Collections.Generic.List[string]
foreach ($n in $names) { $lines.Add('verilog work "' + (($root -replace '\\', '/') + '/' + $n) + '"') }
$lines.Add('sv work "' + ($root -replace '\\', '/') + '/sim/mig_ui_model.v"')
$lines.Add('verilog work "' + ($root -replace '\\', '/') + '/sim/spi_flash_model.v"')
$lines.Add('sv work "' + ($root -replace '\\', '/') + '/sim/tb_linux.v"')
[System.IO.File]::WriteAllLines((Join-Path $work "files.prj"), $lines)

[System.IO.File]::WriteAllText((Join-Path $work "tmax.vh"), "``define TMAX_US $TmaxUs`n")
Push-Location $work
try {
    xvlog --nolog -d FLASH_IMAGE -i . -prj files.prj | Where-Object { $_ -match "ERROR" }
    if ($LASTEXITCODE -ne 0) { throw "xvlog" }
    xelab --nolog -timescale 1ps/1ps work.tb_linux -s linux_sim | Where-Object { $_ -match "ERROR" }
    if ($LASTEXITCODE -ne 0) { throw "xelab" }
    xsim --nolog linux_sim -R | Where-Object { $_ -match "UART|LED|END|NOTE|FATAL|ERROR" }
} finally { Pop-Location }

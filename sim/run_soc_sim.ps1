# Симуляция всего vex_soc с поведенческой моделью MIG и программой из firmware_c:
#   powershell -File sim\run_soc_sim.ps1 -Src firmware_c/ddr3_test.c
param([string]$Src = "firmware_c/ddr3_test.c", [switch]$NoBuild, [string]$DdrImage = "", [string]$FlashBoot = "")
# -FlashBoot <образ make_flash_image.ps1>: в BRAM настоящий boot.c, программа берётся из модели flash
# -NoBuild: взять готовый firmware_c/app.bin (например, от build_rtos.ps1)
# -DdrImage <bin>: программа линкована на 0x1000_0000 (link_ddr.ld) - кладётся прямо в память
#   модели MIG, а в BRAM только переход туда (проверка выборки команд из DDR3)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    if (-not $NoBuild) {
        powershell -NoProfile -File build_firmware.ps1 -Src $Src | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "build_firmware" }
    }
} finally { Pop-Location }

$viv = "C:\Xilinx\Vivado\2024.2"
$env:PATH = "$viv\bin;$env:PATH"
$work = Join-Path $root "sim\xsim_soc"
New-Item -ItemType Directory -Force $work | Out-Null

# образ BRAM: слово 0 = jal x0, 0x400; с 0x400 - app.bin (как кладёт загрузчик)
$bytes = [System.IO.File]::ReadAllBytes((Join-Path $root "firmware_c\app.bin"))
$img = New-Object 'uint32[]' 8192
$img[0] = 0x4000006F
for ($i = 0; $i -lt $bytes.Length; $i++) {
    $w = 0x100 + [int][Math]::Floor($i / 4)
    $img[$w] = $img[$w] -bor ([uint32]$bytes[$i] -shl (8 * ($i % 4)))
}
if ($DdrImage) {
    $img = New-Object 'uint32[]' 8192
    $img[0] = 0x100002B7   # lui  t0, 0x10000
    $img[1] = 0x00028067   # jalr zero, 0(t0)
    $d = [System.IO.File]::ReadAllBytes((Resolve-Path $DdrImage))
    $dw = New-Object 'uint32[]' ([Math]::Ceiling($d.Length / 4))
    for ($i = 0; $i -lt $d.Length; $i++) { $dw[[int][Math]::Floor($i / 4)] = $dw[[int][Math]::Floor($i / 4)] -bor ([uint32]$d[$i] -shl (8 * ($i % 4))) }
    Set-Content -Path (Join-Path $work "ddr.hex") -Value ($dw | ForEach-Object { "{0:x8}" -f $_ }) -Encoding ascii
}
if ($FlashBoot) {
    # настоящий загрузчик (boot.c), только с коротким ожиданием UART; образ -
    # в модели flash с 0x40_0000 (как его кладёт program_flash.tcl на плате)
    $tc = "C:\msys64-arm64\clangarm64\bin"
    $env:PATH = "$tc;$env:PATH"
    $t = @("--target=riscv32-unknown-elf", "-march=rv32i_zicsr", "-mabi=ilp32")
    $bo = Join-Path $work "boot_sim"
    & clang @t -c (Join-Path $root "firmware_c\crt0.s") -o "$bo.crt0.o"
    & clang @t -nostdlib -ffreestanding -Os "-I$root\firmware_c" -DWAIT_TICKS=20000u -DBOOT_EVERY=5000u `
        -c (Join-Path $root "firmware_c\boot.c") -o "$bo.o"
    & riscv32-unknown-elf-ld --no-warn-rwx-segments -T (Join-Path $root "firmware_c\link_boot.ld") -o "$bo.elf" "$bo.crt0.o" "$bo.o"
    & riscv32-unknown-elf-objcopy -O binary "$bo.elf" "$bo.bin"
    if ($LASTEXITCODE -ne 0) { throw "сборка boot для симуляции" }
    $bb = [System.IO.File]::ReadAllBytes("$bo.bin")
    $img = New-Object 'uint32[]' 8192
    for ($i = 0; $i -lt $bb.Length; $i++) { $w = [int][Math]::Floor($i / 4); $img[$w] = $img[$w] -bor ([uint32]$bb[$i] -shl (8 * ($i % 4))) }
    $fb = [System.IO.File]::ReadAllBytes((Resolve-Path $FlashBoot))
    Set-Content -Path (Join-Path $work "flash.hex") -Value ($fb | ForEach-Object { "{0:x2}" -f $_ }) -Encoding ascii
}
Set-Content -Path (Join-Path $work "prog.hex") -Value ($img | ForEach-Object { "{0:x8}" -f $_ }) -Encoding ascii

# список исходников - через .prj (иначе xvlog.bat получает его искажённым)
$names = @(
    "third_party/vexriscv/VexRiscv.v", "src/simpleuart.v", "src/ddr3_wb_bridge.v",
    "src/ddr3_arbiter.v", "src/ddr3_dma.v", "src/eth_periph.v", "src/mii_rx.v",
    "src/mii_tx.v", "src/mdio_ctrl.v", "src/clk_25m_gen.v", "src/reset_gen.v", "src/qspi_ctrl.v", "src/vex_soc.v"
)
$lines = New-Object System.Collections.Generic.List[string]
foreach ($n in $names) { $lines.Add('verilog work "' + (($root -replace '\\', '/') + '/' + $n) + '"') }
$lines.Add('verilog work "' + ($viv -replace '\\', '/') + '/data/verilog/src/glbl.v"')
$lines.Add('sv work "' + ($root -replace '\\', '/') + '/sim/mig_ui_model.v"')
$lines.Add('verilog work "' + ($root -replace '\\', '/') + '/sim/spi_flash_model.v"')
$lines.Add('sv work "' + ($root -replace '\\', '/') + '/sim/tb_soc.v"')
$prjFile = Join-Path $work "soc_files.prj"
[System.IO.File]::WriteAllLines($prjFile, $lines)

Push-Location $work
try {
    $def = @()
    if ($DdrImage)  { $def += @("-d", "DDR_IMAGE") }
    if ($FlashBoot) { $def += @("-d", "FLASH_IMAGE") }
    xvlog --nolog @def -prj soc_files.prj | Where-Object { $_ -match "ERROR" }
    if ($LASTEXITCODE -ne 0) { throw "xvlog" }
    xelab --nolog -L unisims_ver -timescale 1ps/1ps work.tb_soc work.glbl -s soc_sim | Where-Object { $_ -match "ERROR" }
    if ($LASTEXITCODE -ne 0) { throw "xelab" }
    xsim --nolog soc_sim -R | Where-Object { $_ -match "UART|GPIO|FATAL|ERROR" }
} finally { Pop-Location }

# Симуляция всего vex_soc с поведенческой моделью MIG и программой из firmware_c:
#   powershell -File sim\run_soc_sim.ps1 -Src firmware_c/ddr3_test.c
param([string]$Src = "firmware_c/ddr3_test.c", [switch]$NoBuild)   # -NoBuild: взять готовый firmware_c/app.bin (например, от build_rtos.ps1)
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

# образ BRAM: слово 0 = jal x0, 0x100; с 0x100 — app.bin
$bytes = [System.IO.File]::ReadAllBytes((Join-Path $root "firmware_c\app.bin"))
$img = New-Object 'uint32[]' 8192
$img[0] = 0x1000006F
for ($i = 0; $i -lt $bytes.Length; $i++) {
    $w = 0x40 + [int][Math]::Floor($i / 4)
    $img[$w] = $img[$w] -bor ([uint32]$bytes[$i] -shl (8 * ($i % 4)))
}
Set-Content -Path (Join-Path $work "prog.hex") -Value ($img | ForEach-Object { "{0:x8}" -f $_ }) -Encoding ascii

# список исходников — через .prj (иначе xvlog.bat получает его искажённым)
$names = @(
    "third_party/vexriscv/VexRiscv.v", "src/simpleuart.v", "src/ddr3_wb_bridge.v",
    "src/ddr3_arbiter.v", "src/ddr3_dma.v", "src/eth_periph.v", "src/mii_rx.v",
    "src/mii_tx.v", "src/mdio_ctrl.v", "src/clk_25m_gen.v", "src/reset_gen.v", "src/vex_soc.v"
)
$lines = New-Object System.Collections.Generic.List[string]
foreach ($n in $names) { $lines.Add('verilog work "' + (($root -replace '\\', '/') + '/' + $n) + '"') }
$lines.Add('verilog work "' + ($viv -replace '\\', '/') + '/data/verilog/src/glbl.v"')
$lines.Add('sv work "' + ($root -replace '\\', '/') + '/sim/mig_ui_model.v"')
$lines.Add('sv work "' + ($root -replace '\\', '/') + '/sim/tb_soc.v"')
$prjFile = Join-Path $work "soc_files.prj"
[System.IO.File]::WriteAllLines($prjFile, $lines)

Push-Location $work
try {
    xvlog --nolog -prj soc_files.prj | Where-Object { $_ -match "ERROR" }
    if ($LASTEXITCODE -ne 0) { throw "xvlog" }
    xelab --nolog -L unisims_ver -timescale 1ps/1ps work.tb_soc work.glbl -s soc_sim | Where-Object { $_ -match "ERROR" }
    if ($LASTEXITCODE -ne 0) { throw "xelab" }
    xsim --nolog soc_sim -R | Where-Object { $_ -match "UART|GPIO|FATAL|ERROR" }
} finally { Pop-Location }

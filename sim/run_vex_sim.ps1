# Симуляция прототипа VexRiscv с программой из firmware_c (по умолчанию
# core_test.c): powershell -File sim\run_vex_sim.ps1 [-Src firmware_c/bench.c]
param([string]$Src = "firmware_c/core_test.c")
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    powershell -NoProfile -File build_firmware.ps1 -Src $Src | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "build_firmware" }
} finally { Pop-Location }
$env:PATH = "C:\Xilinx\Vivado\2024.2\bin;$env:PATH"
$work = "$root\sim\xsim_vex"
New-Item -ItemType Directory -Force $work | Out-Null
$bytes = [System.IO.File]::ReadAllBytes("$root\firmware_c\app.bin")
$img = New-Object 'uint32[]' 8192
$img[0] = 0x1000006F   # jal x0, 0x100
for ($i = 0; $i -lt $bytes.Length; $i++) {
    $w = 0x40 + [int][Math]::Floor($i / 4)
    $img[$w] = $img[$w] -bor ([uint32]$bytes[$i] -shl (8 * ($i % 4)))
}
Set-Content -Path "$work\prog.hex" -Value ($img | ForEach-Object { "{0:x8}" -f $_ }) -Encoding ascii
Push-Location $work
try {
    xvlog --nolog "$root\third_party\vexriscv\VexRiscv.v" "$root\src\simpleuart.v" "$root\src\vex_top.v" "$root\sim\tb_vex.v" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "xvlog" }
    xelab --nolog work.tb_vex -s vex_sim | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "xelab" }
    xsim --nolog vex_sim -R | Where-Object { $_ -match "UART|GPIO|FATAL|ERROR" }
} finally { Pop-Location }

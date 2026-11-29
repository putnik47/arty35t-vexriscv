# Собирает загрузчик Linux (firmware_c/linux/lboot.c) в firmware/lboot.hex -
# содержимое BRAM linux_soc, зашивается в битстрим при синтезе (linux_project).
$ErrorActionPreference = "Stop"
Push-Location $PSScriptRoot
try {
    $env:PATH = "C:\msys64-arm64\clangarm64\bin;$env:PATH"
    $t = @("--target=riscv32-unknown-elf", "-march=rv32ima_zicsr_zifencei", "-mabi=ilp32")
    clang @t -c firmware_c/crt0.s -o lboot_crt0.o
    if ($LASTEXITCODE -ne 0) { throw "crt0.s" }
    clang @t -nostdlib -ffreestanding -Os -Wall -c firmware_c/linux/lboot.c -o lboot.o
    if ($LASTEXITCODE -ne 0) { throw "lboot.c" }
    riscv32-unknown-elf-ld --no-warn-rwx-segments -T firmware_c/linux/link_lboot.ld -o firmware_c/linux/lboot.elf lboot_crt0.o lboot.o
    if ($LASTEXITCODE -ne 0) { throw "ld" }
    Remove-Item lboot_crt0.o, lboot.o
    riscv32-unknown-elf-objcopy -O binary firmware_c/linux/lboot.elf firmware_c/linux/lboot.bin
    $b = [System.IO.File]::ReadAllBytes("firmware_c/linux/lboot.bin")
    if ($b.Length -gt 24576) { throw "lboot больше 24 КБ (стек нужен сверху): $($b.Length)" }
    $w = New-Object 'uint32[]' 8192
    for ($i = 0; $i -lt $b.Length; $i++) { $k = [int][Math]::Floor($i / 4); $w[$k] = $w[$k] -bor ([uint32]$b[$i] -shl (8 * ($i % 4))) }
    $lines = $w | ForEach-Object { "{0:x8}" -f $_ }
    [System.IO.File]::WriteAllLines((Join-Path $PSScriptRoot "firmware\lboot.hex"), [string[]]$lines)
    Write-Host "OK: lboot $($b.Length) bytes -> firmware/lboot.hex"
} finally { Pop-Location }

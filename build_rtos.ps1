# Собирает демо FreeRTOS (firmware_c/rtos/rtos_demo.c + third_party/freertos)
# в firmware_c/app.bin для заливки по UART (upload_firmware.ps1 / reset_and_upload.ps1).
#   powershell -File build_rtos.ps1
#   powershell -File build_rtos.ps1 -Defines "-DSTATS_MS=5","-DSTOP_AFTER=3"   # для симуляции
param([string[]]$Defines = @(), [string]$Ld = "firmware_c/link_app.ld")   # -Ld firmware_c/link_ddr.ld — собрать для DDR3
$ErrorActionPreference = "Stop"
$env:PATH = "C:\msys64-arm64\clangarm64\bin;$env:PATH"
Push-Location $PSScriptRoot
try {
    $fr  = "third_party/freertos"
    $out = "build_rtos"
    New-Item -ItemType Directory -Force $out | Out-Null

    $target = @("--target=riscv32-unknown-elf", "-march=rv32im_zicsr", "-mabi=ilp32")
    $inc = @("-Ifirmware_c/rtos", "-Ifirmware_c/rtos/libc", "-Ifirmware_c",
             "-I$fr/include", "-I$fr/portable/RISC-V")
    $cflags = $target + $inc + $Defines + @("-nostdlib", "-ffreestanding", "-Os", "-Wall",
              "-ffunction-sections", "-fdata-sections")

    $objs = New-Object System.Collections.Generic.List[string]
    function Build-Obj([string]$src, [string[]]$extra) {
        $o = Join-Path $out (([IO.Path]::GetFileNameWithoutExtension($src)) + ".o")
        # чистый ассемблер (.s) — только флаги цели: остальные дают предупреждения,
        # а PowerShell 5.1 при запуске в том же процессе считает их ошибкой
        if ($src.EndsWith(".s")) { clang @target @extra -c $src -o $o }
        else                     { clang @cflags @extra -c $src -o $o }
        if ($LASTEXITCODE -ne 0) { throw "компиляция $src" }
        $objs.Add($o)
    }

    Build-Obj "firmware_c/crt0.s" @("-integrated-as")
    foreach ($s in "tasks.c", "queue.c", "list.c", "timers.c") { Build-Obj "$fr/$s" @() }
    Build-Obj "$fr/portable/MemMang/heap_4.c" @()
    Build-Obj "$fr/portable/RISC-V/port.c" @()
    Build-Obj "$fr/portable/RISC-V/portASM.S" @()
    Build-Obj "firmware_c/rtos/libc/mini_libc.c" @("-fno-builtin")
    Build-Obj "firmware_c/rtos/rtos_demo.c" @()

    riscv32-unknown-elf-ld --gc-sections --no-warn-rwx-segments -T $Ld -o firmware_c/app.elf $objs
    if ($LASTEXITCODE -ne 0) { throw "линковка" }
    riscv32-unknown-elf-objcopy -O binary firmware_c/app.elf firmware_c/app.bin

    $bin = (Get-Item firmware_c/app.bin).Length
    $end = (riscv32-unknown-elf-nm firmware_c/app.elf | Select-String " _end$").ToString().Split(" ")[0]
    Write-Host ("OK: app.bin = {0} байт, конец .bss = 0x{1} (RAM до 0x7800)" -f $bin, $end)
} finally { Pop-Location }

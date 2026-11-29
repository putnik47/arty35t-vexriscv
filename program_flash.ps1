# Автономная загрузка: упаковывает программу, пишет во flash битстрим + программу,
# перезагружает FPGA из flash и показывает, что печатает плата.
#   powershell -File program_flash.ps1 -Bin firmware_c/rtos_ddr.bin -LoadAddr 0x10000000
# ВНИМАНИЕ: стирает прежнее содержимое flash (битстрим с адреса 0).
param(
    [string]$Bin      = "firmware_c/rtos_ddr.bin",
    [string]$LoadAddr = "0x10000000",
    [string]$BitFile  = "vex_project\vex_project.runs\impl_1\vex_top.bit",
    [string]$Port     = "COM4",
    [int]$Seconds     = 10
)
$ErrorActionPreference = "Stop"
Push-Location $PSScriptRoot
try {
    powershell -NoProfile -File make_flash_image.ps1 -Bin $Bin -LoadAddr $LoadAddr -Out flash_app.bin
    if ($LASTEXITCODE -ne 0) { throw "make_flash_image" }

    # порт открываем заранее: загрузка из flash и вывод платы начнутся сразу после boot_hw_device
    $sp = New-Object System.IO.Ports.SerialPort $Port, 115200, ([System.IO.Ports.Parity]::None), 8, ([System.IO.Ports.StopBits]::One)
    $sp.ReadTimeout = 100
    $sp.Open()
    try {
        & "C:\Xilinx\Vivado\2024.2\bin\vivado.bat" -mode batch -nolog -nojournal -source program_flash.tcl -tclargs $BitFile flash_app.bin |
            Where-Object { $_ -match "MCS_OK|CFGMEM_PART|FLASH_OK|BOOT_FROM_FLASH|ERROR|Verify|Erase|Program" }
        if ($LASTEXITCODE -ne 0) { throw "program_flash.tcl завершился с ошибкой" }
        Write-Host "--- вывод платы после загрузки из flash, $Seconds с ---"
        $end = (Get-Date).AddSeconds($Seconds)
        while ((Get-Date) -lt $end) {
            try { $c = $sp.ReadExisting(); if ($c) { Write-Host -NoNewline $c } } catch [System.TimeoutException] { }
            Start-Sleep -Milliseconds 20
        }
        Write-Host ""
        Write-Host "--- конец ---"
    } finally { $sp.Close() }
} finally { Pop-Location }

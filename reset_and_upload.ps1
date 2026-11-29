# Перепрограммирует FPGA (это и сброс CPU) и заливает программу в BRAM через
# UART-загрузчик. Загрузчик ждёт программу ~3 с после старта, потом грузит
# программу из SPI flash, - поэтому прошивка и отправка идут одновременно
# (lib_board.ps1).
#   powershell -File reset_and_upload.ps1 -BinPath firmware_c/app.bin
param(
    [string]$Port    = "COM4",
    [string]$BitFile = "vex_project\vex_project.runs\impl_1\vex_top.bit",
    [string]$BinPath = "firmware_c/app.bin",
    [int]$Seconds    = 6,
    [switch]$NoProgram
)
$ErrorActionPreference = "Stop"
Push-Location $PSScriptRoot
try {
    . "$PSScriptRoot\lib_board.ps1"
    $app = [System.IO.File]::ReadAllBytes((Resolve-Path $BinPath))
    $sp = Invoke-ProgramAndSend -Port $Port -BitFile $BitFile -Payload (New-BootPayload $app) -NoProgram:$NoProgram
    try {
        Write-Host "OK: отправлено $($app.Length) байт в $Port"
        Show-Output $sp $Seconds
    } finally { $sp.Close() }
} finally { Pop-Location }

# Запуск программы из DDR3:
#   1) перепрограммирует FPGA (сброс CPU);
#   2) UART-загрузчик принимает firmware_c/ddrload.bin в BRAM;
#   3) ddrload принимает образ (собранный с -Ld firmware_c/link_ddr.ld) в DDR3
#      с 0x1000_0000, сверяет контрольную сумму и прыгает туда;
#   4) показывает вывод платы $Seconds секунд.
#   powershell -File upload_ddr.ps1 -Image firmware_c/app.bin
param(
    [string]$Port    = "COM4",
    [string]$BitFile = "vex_project\vex_project.runs\impl_1\vex_top.bit",
    [string]$Loader  = "firmware_c/ddrload.bin",
    [string]$Image   = "firmware_c/app.bin",
    [int]$Seconds    = 8,
    [switch]$NoProgram
)
$ErrorActionPreference = "Stop"
Push-Location $PSScriptRoot
try {
    . "$PSScriptRoot\lib_board.ps1"
    $ld  = [System.IO.File]::ReadAllBytes((Resolve-Path $Loader))
    $img = [System.IO.File]::ReadAllBytes((Resolve-Path $Image))

    # контрольная сумма: сумма 32-битных LE-слов, хвост дополнен нулями
    [uint64]$sum = 0
    for ($i = 0; $i -lt $img.Length; $i += 4) {
        [uint32]$w = 0
        for ($k = 0; $k -lt 4; $k++) { if ($i + $k -lt $img.Length) { $w = $w -bor ([uint32]$img[$i + $k] -shl (8 * $k)) } }
        $sum = ($sum + $w) % 4294967296   # 0xFFFFFFFF в PowerShell = -1 (int32)
    }
    function LE32([uint64]$v) { [byte[]]@(($v -band 0xFF), (($v -shr 8) -band 0xFF), (($v -shr 16) -band 0xFF), (($v -shr 24) -band 0xFF)) }

    $sp = Invoke-ProgramAndSend -Port $Port -BitFile $BitFile -Payload (New-BootPayload $ld) -NoProgram:$NoProgram
    try {
        $seen = ""; $deadline = (Get-Date).AddSeconds(10)
        while ($seen -notmatch "DDRLOAD" -and (Get-Date) -lt $deadline) {
            try { $seen += $sp.ReadExisting() } catch [System.TimeoutException] { }
            Start-Sleep -Milliseconds 20
        }
        if ($seen -notmatch "DDRLOAD") { throw "ddrload не ответил: '$seen'" }
        $sp.Write((LE32 $img.Length), 0, 4)
        $sp.Write($img, 0, $img.Length)
        $sp.Write((LE32 $sum), 0, 4)
        Write-Host ("отправлено {0} байт в DDR3, сумма {1:x8}" -f $img.Length, $sum)
        Show-Output $sp $Seconds
    } finally { $sp.Close() }
} finally { Pop-Location }

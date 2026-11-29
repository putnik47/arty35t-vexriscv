# Упаковывает программу для загрузки из SPI flash (boot.c читает её с 0x40_0000):
#   +0 магия 0x42584556 ("VEXB")  +4 адрес загрузки  +8 длина (кратна 4)  +12 сумма слов
#   затем образ, дополненный нулями до кратного 4.
#   powershell -File make_flash_image.ps1 -Bin firmware_c/rtos_ddr.bin -LoadAddr 0x10000000
#   powershell -File make_flash_image.ps1 -Bin firmware_c/rtos_demo.bin -LoadAddr 0x400
param(
    [Parameter(Mandatory = $true)][string]$Bin,
    [string]$LoadAddr = "0x10000000",          # 0x400 - BRAM (link_app.ld), 0x10000000 - DDR3 (link_ddr.ld)
    [string]$Out = "flash_app.bin"
)
$ErrorActionPreference = "Stop"
Push-Location $PSScriptRoot
try {
    $addr = [Convert]::ToUInt32($LoadAddr, 16)
    if ($addr -ne 0x400 -and $addr -ne 0x10000000) { throw "LoadAddr: 0x400 (BRAM) или 0x10000000 (DDR3)" }
    $raw = [System.IO.File]::ReadAllBytes((Resolve-Path $Bin))
    $len = [int]([Math]::Ceiling($raw.Length / 4) * 4)
    if ($addr -eq 0x400 -and $len -gt 0x7400) { throw "образ не влезает в BRAM: $len байт" }
    $img = New-Object byte[] $len
    [Array]::Copy($raw, $img, $raw.Length)

    [uint64]$sum = 0
    # mod 2^32 (литерал 0xFFFFFFFF в PowerShell = -1, маска через -band не работает)
    for ($i = 0; $i -lt $len; $i += 4) { $sum = ($sum + [BitConverter]::ToUInt32($img, $i)) % 4294967296 }

    $ms = New-Object System.IO.MemoryStream
    foreach ($v in @([uint32]0x42584556, [uint32]$addr, [uint32]$len, [uint32]$sum)) {
        $b = [BitConverter]::GetBytes($v); $ms.Write($b, 0, 4)
    }
    $ms.Write($img, 0, $len)
    [System.IO.File]::WriteAllBytes((Join-Path $PSScriptRoot $Out), $ms.ToArray())
    Write-Host ("OK: {0} - {1} байт программы, загрузка в 0x{2:x8}, сумма {3:x8}" -f $Out, $len, $addr, $sum)
} finally { Pop-Location }

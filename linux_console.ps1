# Отправляет строки в консоль Linux на плате (UART) и печатает ответ.
#   powershell -File linux_console.ps1 -Lines "root","uname -a","cat /proc/cpuinfo"
# Каждая строка - команда; после каждой ждём -Wait секунд.
param(
    [string[]]$Lines = @(),
    [string]$Port = "COM4",
    [double]$Wait = 2
)
$sp = New-Object System.IO.Ports.SerialPort $Port, 115200, ([System.IO.Ports.Parity]::None), 8, ([System.IO.Ports.StopBits]::One)
$sp.ReadTimeout = 100
$sp.Open()
try {
    $sp.Write("`n")
    Start-Sleep -Milliseconds 500
    Write-Host -NoNewline $sp.ReadExisting()
    foreach ($l in $Lines) {
        # медленно, по символу: у LiteUART приёмный FIFO 16 байт
        foreach ($ch in ($l + "`n").ToCharArray()) { $sp.Write([string]$ch); Start-Sleep -Milliseconds 2 }
        $end = (Get-Date).AddSeconds($Wait)
        while ((Get-Date) -lt $end) {
            $c = $sp.ReadExisting(); if ($c) { Write-Host -NoNewline $c }
            Start-Sleep -Milliseconds 50
        }
    }
    Write-Host ""
} finally { $sp.Close() }

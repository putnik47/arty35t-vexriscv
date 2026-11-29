# Общие функции для скриптов загрузки (dot-source: . "$PSScriptRoot\lib_board.ps1").
#
# Загрузчик (boot.c) ждёт программу по UART только ~3 с после сброса, печатая
# "BOOT" каждые 100 мс, а потом уходит грузиться из SPI flash. Поэтому
# перепрограммирование и отправка идут параллельно: Vivado работает в фоне,
# порт открыт заранее, и как только Vivado сообщил PROGRAM_OK (FPGA
# сконфигурирована), ждём первый "BOOT" и сразу шлём программу.

function Invoke-ProgramAndSend {
    param(
        [string]$Port,
        [string]$BitFile,
        [byte[]]$Payload,          # что отправить загрузчику: 2 байта длины + программа
        [switch]$NoProgram         # не прошивать FPGA, только дождаться BOOT (после кнопки RESET)
    )
    $sp = New-Object System.IO.Ports.SerialPort $Port, 115200, ([System.IO.Ports.Parity]::None), 8, ([System.IO.Ports.StopBits]::One)
    $sp.ReadTimeout = 100
    $sp.Open()
    try {
        $proc = $null
        if (-not $NoProgram) {
            $log = Join-Path $env:TEMP "program_fpga_$PID.log"
            if (Test-Path $log) { Remove-Item $log -Force }
            $proc = Start-Process -FilePath "C:\Xilinx\Vivado\2024.2\bin\vivado.bat" -NoNewWindow -PassThru `
                -ArgumentList @("-mode", "batch", "-source", "program_fpga.tcl", "-nolog", "-nojournal", "-tclargs", $BitFile) `
                -RedirectStandardOutput $log
            $deadline = (Get-Date).AddSeconds(120)
            while (-not ((Test-Path $log) -and (Select-String -Path $log -Pattern "PROGRAM_OK" -Quiet))) {
                if ($proc.HasExited) { throw "Vivado завершился без PROGRAM_OK (см. $log)" }
                if ((Get-Date) -gt $deadline) { throw "Vivado не прошил FPGA за 120 с" }
                Start-Sleep -Milliseconds 50
            }
            Write-Host "FPGA перепрограммирована"
            $sp.DiscardInBuffer()            # всё, что печатала прежняя прошивка
        }
        $seen = ""; $deadline = (Get-Date).AddSeconds(10)
        while ($seen -notmatch "BOOT" -and (Get-Date) -lt $deadline) {
            try { $seen += $sp.ReadExisting() } catch [System.TimeoutException] { }
            Start-Sleep -Milliseconds 5
        }
        if ($seen -notmatch "BOOT") { throw "Загрузчик не прислал BOOT: '$seen'" }
        $sp.Write($Payload, 0, $Payload.Length)
        if ($proc) { $proc.WaitForExit() }
        return $sp                            # открытый порт - вызывающий читает вывод и закрывает
    } catch {
        $sp.Close()
        throw
    }
}

function Show-Output([System.IO.Ports.SerialPort]$sp, [int]$Seconds) {
    Write-Host "--- вывод платы, $Seconds с ---"
    $end = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $end) {
        try { $c = $sp.ReadExisting(); if ($c) { Write-Host -NoNewline $c } } catch [System.TimeoutException] { }
        Start-Sleep -Milliseconds 20
    }
    Write-Host ""
    Write-Host "--- конец ---"
}

function New-BootPayload([byte[]]$app) {
    if ($app.Length -gt 0x7400) { throw "Программа не влезает в BRAM (0x400..0x7800): $($app.Length) байт" }
    [byte[]]$hdr = @(($app.Length -band 0xFF), (($app.Length -shr 8) -band 0xFF))
    return [byte[]]($hdr + $app)
}

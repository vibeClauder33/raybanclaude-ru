<#
  RayBan Claude – подготовка на Windows (двойной щелчок по setup.cmd).
  Ставит Bun строго определённой версии в папку проекта (с проверкой контрольной суммы)
  и компоненты сервера. Брандмауэр и настройки Windows этот скрипт не меняет – для этого firewall.ps1.
#>
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot
$BunVersion = '1.4.5'
$BunSha256 = '815ab45ec7f549abf87e6869584b506eab088e24225683957b7e150b47d6de30'
$BunDir = Join-Path $PSScriptRoot '.bun'
$Bun = Join-Path $BunDir 'bun.exe'

try {
    if (-not (Test-Path -LiteralPath $Bun)) {
        Write-Host "Скачиваю Bun $BunVersion с github.com/oven-sh/bun (54 МБ) …"
        $tmp = Join-Path $env:TEMP ("bun-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        try {
            $zip = Join-Path $tmp 'bun.zip'
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/oven-sh/bun/releases/download/bun-v$BunVersion/bun-windows-x64.zip" -OutFile $zip
            if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $BunSha256) { throw 'Контрольная сумма Bun не совпала – файл не установлен.' }
            Expand-Archive -LiteralPath $zip -DestinationPath $tmp
            New-Item -ItemType Directory -Force -Path $BunDir | Out-Null
            Copy-Item -LiteralPath (Join-Path $tmp 'bun-windows-x64\bun.exe') -Destination $Bun
        } finally { Remove-Item -LiteralPath $tmp -Recurse -Force }
    }
    Write-Host "Bun: $(& $Bun --version)" -ForegroundColor Green

    Push-Location channel
    & $Bun install --frozen-lockfile
    $code = $LASTEXITCODE
    Pop-Location
    if ($code -ne 0) { throw 'Не удалось установить компоненты сервера (есть ли интернет?).' }

    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { Write-Host 'Claude Code не найден – без него сервер не запустится.' -ForegroundColor Yellow }
    Write-Host 'Готово. Запуск: start.cmd' -ForegroundColor Green
} catch {
    Write-Host "Ошибка: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

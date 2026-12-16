<#
  Запуск RayBan Claude (двойной щелчок по start.cmd). -New начинает разговор заново.

  Что разрешено Claude в этом окне: смотреть присланные фото, искать в интернете, отвечать на телефон
  и просить телефон о действиях (звонок, сообщение и маршрут вы подтверждаете на iPhone).
  Команд, правки файлов и остальных инструментов здесь нет совсем: режим dontAsk отклоняет всё,
  что не перечислено ниже. Это НЕ режим «без подтверждений», а его противоположность.
#>
param([switch]$New)
Set-Location -LiteralPath $PSScriptRoot
$env:Path = "$PSScriptRoot\.bun;$env:Path"
if (-not $env:RAYBANCLAUDE_PORT) { $env:RAYBANCLAUDE_PORT = '18790' }
$Port = $env:RAYBANCLAUDE_PORT

$problem = if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { 'Claude Code не найден.' }
    elseif (-not (Test-Path 'channel\node_modules') -or -not (Get-Command bun -ErrorAction SilentlyContinue)) { 'Сначала запустите setup.cmd.' }
    elseif (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) { "Порт $Port занят – RayBan Claude уже запущен в другом окне?" }
if ($problem) {
    Write-Host $problem -ForegroundColor Red
    Read-Host 'Нажмите Enter, чтобы закрыть' | Out-Null
    exit 1
}

# Открыть панель, как только сервер ответит
Start-Job -ArgumentList $Port -ScriptBlock {
    param($Port)
    for ($i = 0; $i -lt 120; $i++) {
        try {
            Invoke-WebRequest -Uri "http://localhost:$Port/health" -UseBasicParsing -TimeoutSec 2 | Out-Null
            Start-Process "http://localhost:$Port"
            return
        } catch { Start-Sleep -Seconds 1 }
    }
} | Out-Null

$resume = @()
$sessions = Join-Path $env:USERPROFILE ('.claude\projects\' + ($PSScriptRoot -replace '[^A-Za-z0-9]', '-'))
if (-not $New -and (Test-Path (Join-Path $sessions '*.jsonl'))) { $resume = @('--continue') }

# setting-sources project + strict-mcp-config: личные настройки, плагины и другие серверы сюда не попадают.
claude @resume --dangerously-load-development-channels server:raybanclaude `
    --strict-mcp-config --mcp-config .mcp.json --setting-sources project `
    --tools "Read,WebSearch" --permission-mode dontAsk `
    --allowedTools "Read(~/.claude/channels/raybanclaude/inbox/**)" "WebSearch" `
    "mcp__raybanclaude__reply" "mcp__raybanclaude__edit_message" "mcp__raybanclaude__request_photo" `
    "mcp__raybanclaude__phone_action" "mcp__raybanclaude__remember" "mcp__raybanclaude__forget"

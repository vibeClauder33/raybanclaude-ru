<#
  Открывает порт 18790 ТОЛЬКО для устройств вашей домашней («Частной») сети и, если есть Tailscale,
  для ваших устройств в нём. Нужны права администратора. -Remove убирает оба правила.
#>
param([switch]$Remove, [int]$Port = 18790)
$ErrorActionPreference = 'Stop'
$Lan = 'RayBan Claude'
$Tailnet = 'RayBan Claude (Tailscale)'
$Bun = Join-Path $PSScriptRoot '.bun\bun.exe'
try {
    # Всегда создаём заново – старое правило могло быть шире
    Get-NetFirewallRule -DisplayName $Lan, $Tailnet -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    # Кнопка «Разрешить» в окне Windows открывает bun.exe для всех портов и адресов – такие правила убираем
    Get-NetFirewallRule -DisplayName 'bun.exe' -ErrorAction SilentlyContinue |
        Where-Object { ($_ | Get-NetFirewallApplicationFilter).Program -eq $Bun } | Remove-NetFirewallRule
    if ($Remove) { Write-Host 'Правила удалены.' -ForegroundColor Green; exit 0 }
    New-NetFirewallRule -DisplayName $Lan -Direction Inbound -Program $Bun -Protocol TCP -LocalPort $Port -Profile Private -RemoteAddress LocalSubnet -Action Allow | Out-Null
    Write-Host "Порт $Port открыт для домашней сети." -ForegroundColor Green
    if (Get-NetAdapter -Name 'Tailscale' -ErrorAction SilentlyContinue) {
        New-NetFirewallRule -DisplayName $Tailnet -Direction Inbound -Program $Bun -Protocol TCP -LocalPort $Port -InterfaceAlias 'Tailscale' -RemoteAddress 100.64.0.0/10 -Action Allow | Out-Null
        Write-Host "Порт $Port открыт для ваших устройств в Tailscale." -ForegroundColor Green
    }
} catch {
    Write-Host "Не удалось настроить брандмауэр: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

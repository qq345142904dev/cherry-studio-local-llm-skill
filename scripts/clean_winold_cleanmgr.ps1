#requires -Version 5.1
<#
.SYNOPSIS
  用 Windows 官方 cleanmgr 引擎清理 C:\Windows.old（"以前的 Windows 安装"）。
.DESCRIPTION
  必须以管理员身份运行。设置 HKLM VolumeCaches 下三类的 StateFlags0001=2，
  再执行 cleanmgr /sagerun:1，并轮询 Windows.old 是否消失。
  不适合用 rd /s /q 直接删（权限与残留风险），务必走 cleanmgr。
.EXAMPLE
  # 以管理员 PowerShell 执行
  powershell -NoProfile -ExecutionPolicy Bypass -File clean_winold_cleanmgr.ps1
#>
param(
  [string]$LogPath = "$env:SystemDrive\Users\Public\clean_winold.log",
  [int]$MaxMinutes = 25
)

function L($m) { Add-Content -LiteralPath $LogPath -Value ((Get-Date -Format "HH:mm:ss") + " " + $m) -Encoding UTF8 }

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  Write-Output "需要管理员权限。请用『以管理员身份运行』启动 PowerShell，或在脚本调用处使用 Start-Process -Verb RunAs。"
  exit 2
}

L "=== start ==="
$base = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches"
foreach ($name in @("Previous Installations", "Upgrade Discarded Files", "Windows Upgrade Log Files")) {
  $k = Join-Path $base $name
  if (Test-Path $k) {
    try {
      New-ItemProperty -Path $k -Name "StateFlags0001" -Value 2 -PropertyType DWord -Force -ErrorAction Stop | Out-Null
      L ("flag_set " + $name)
    } catch { L ("flag_fail " + $name + " " + $_.Exception.Message) }
  } else { L ("missing " + $name) }
}

L ("free_before_GB=" + [math]::Round((Get-PSDrive $env:SystemDrive.TrimEnd(':')).Free / 1GB, 2))
Start-Process -FilePath "$env:SystemRoot\System32\cleanmgr.exe" -ArgumentList "/sagerun:1"
L "cleanmgr started"

$target = "$env:SystemDrive\Windows.old"
$deadline = (Get-Date).AddMinutes($MaxMinutes)
while ((Get-Date) -lt $deadline) {
  Start-Sleep -Seconds 20
  $exists = Test-Path -LiteralPath $target
  $free = [math]::Round((Get-PSDrive $env:SystemDrive.TrimEnd(':')).Free / 1GB, 2)
  L ("poll winold_exists=" + $exists + " free_GB=" + $free)
  if (-not $exists) { break }
}

L ("winold_exists_final=" + (Test-Path -LiteralPath $target))
L ("free_after_GB=" + [math]::Round((Get-PSDrive $env:SystemDrive.TrimEnd(':')).Free / 1GB, 2))
L "=== done ==="
Get-Content -LiteralPath $LogPath -Tail 8

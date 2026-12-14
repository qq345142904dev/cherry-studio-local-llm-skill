#requires -Version 5.1
<#
.SYNOPSIS
  预热模型并设为常驻，可选注册开机自启。
.DESCRIPTION
  用 /api/generate 触发一次极短推理，keep_alive=-1 表示永不过期；
  这样后续请求直接复用已加载权重，避免再申请 5GB 级连续内存。
  -InstallStartup 会在当前用户的「启动」文件夹创建快捷方式，登录后自动执行本脚本。
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File warm_model.ps1 -Model qwen3:8b -Context 4096 -InstallStartup
#>
param(
  [string]$Model = "qwen3:8b",
  [int]$Context = 4096,
  [int]$NumPredict = 1,
  [int]$KeepAlive = -1,
  [switch]$InstallStartup,
  [string]$LogPath = "$env:TEMP\ollama_warm.log"
)

$ErrorActionPreference = "SilentlyContinue"
function L($m) { Add-Content -LiteralPath $LogPath -Value ((Get-Date -Format "yyyy-MM-dd HH:mm:ss") + " " + $m) -Encoding UTF8 }

L "=== warm start model=$Model ctx=$Context ==="

$env:OLLAMA_KEEP_ALIVE = "$KeepAlive"
if (-not [Environment]::GetEnvironmentVariable("OLLAMA_MODELS", "User")) {
  L "警告：未设置 OLLAMA_MODELS，模型可能写回 C 盘"
}

# 等待或启动服务
$ready = $false
for ($i = 0; $i -lt 15; $i++) {
  $t = curl.exe -s --max-time 3 "http://127.0.0.1:11434/api/tags"
  if ($t -match '"models"') { $ready = $true; break }
  Start-Sleep -Seconds 2
}
if (-not $ready) {
  L "服务未就绪，尝试拉起 ollama serve"
  $exe = "$env:LOCALAPPDATA\Programs\Ollama\ollama.exe"
  if (Test-Path -LiteralPath $exe) {
    Start-Process -FilePath $exe -ArgumentList "serve" -WindowStyle Hidden
    Start-Sleep -Seconds 8
  }
}

# 预热
$body = '{"model":"' + $Model + '","prompt":"hi","stream":false,"keep_alive":' + $KeepAlive + ',"options":{"num_ctx":' + $Context + ',"num_predict":' + $NumPredict + '}}'
$req = Join-Path $env:TEMP "ollama_warm_req.json"
[IO.File]::WriteAllText($req, $body, (New-Object Text.UTF8Encoding $false))
$out = curl.exe -s --max-time 240 -X POST "http://127.0.0.1:11434/api/generate" -H "Content-Type: application/json" --data-binary "@$req"

if ($out -match '"done":true') { L "preload OK" }
else { L ("preload FAIL: " + ($out -replace "\s+", " ")) }
L ("free_GB=" + [math]::Round((Get-PSDrive C).Free / 1GB, 2))

# 开机自启
if ($InstallStartup) {
  $startup = [Environment]::GetFolderPath("Startup")
  $lnk = Join-Path $startup "Ollama_Warmup.lnk"
  $sh = New-Object -ComObject WScript.Shell
  $s = $sh.CreateShortcut($lnk)
  $s.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
  $s.Arguments = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Model ' + $Model + ' -Context ' + $Context
  $s.WindowStyle = 7
  $s.Description = "开机预热本地大模型 $Model"
  $s.Save()
  L ("startup_lnk=" + $lnk)
}

L "=== warm done ==="
Write-Output (Get-Content -LiteralPath $LogPath -Tail 6)

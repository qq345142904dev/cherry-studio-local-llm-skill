#requires -Version 5.1
<#
.SYNOPSIS
  把 Ollama 模型库迁到非系统盘，并以显式 serve 方式启动服务。
.DESCRIPTION
  1) 写用户级环境变量（OLLAMA_MODELS / KEEP_ALIVE / CONTEXT_LENGTH / NUM_PARALLEL / MAX_LOADED_MODELS）
  2) 停止所有 ollama 进程，用带环境变量的 serve 重新拉起
  3) 把 %USERPROFILE%\.ollama\models 的内容移动到目标盘，并在原位建立目录联接（junction）
  4) 等待 /api/tags 就绪
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File setup_ollama_on_d.ps1 -ModelsDir "D:\OllamaModels"
#>
param(
  [string]$ModelsDir = "D:\OllamaModels",
  [string]$OllamaExe = "$env:LOCALAPPDATA\Programs\Ollama\ollama.exe",
  [int]$ContextLength = 4096,
  [int]$WaitSeconds = 30
)

$ErrorActionPreference = "Continue"
function Say($m) { Write-Output ("[setup] " + $m) }

if (-not (Test-Path -LiteralPath $OllamaExe)) {
  Say "找不到 ollama.exe：$OllamaExe，请先安装 Ollama"
  exit 2
}

if (-not (Test-Path -LiteralPath $ModelsDir)) {
  New-Item -ItemType Directory -Path $ModelsDir -Force | Out-Null
  Say "已创建模型目录 $ModelsDir"
}

# 1) 用户级环境变量
[Environment]::SetEnvironmentVariable("OLLAMA_MODELS", $ModelsDir, "User")
[Environment]::SetEnvironmentVariable("OLLAMA_KEEP_ALIVE", "-1", "User")
[Environment]::SetEnvironmentVariable("OLLAMA_CONTEXT_LENGTH", "$ContextLength", "User")
[Environment]::SetEnvironmentVariable("OLLAMA_NUM_PARALLEL", "1", "User")
[Environment]::SetEnvironmentVariable("OLLAMA_MAX_LOADED_MODELS", "1", "User")
Say "已写入用户环境变量 OLLAMA_MODELS=$ModelsDir, KEEP_ALIVE=-1, CONTEXT=$ContextLength"

# 2) 停服务（含托盘客户端，它会无视 OLLAMA_MODELS）
Get-Process -Name "ollama*" -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 3

# 3) 迁移旧模型库并建联接
$link = Join-Path $env:USERPROFILE ".ollama\models"
$isLink = $false
if (Test-Path -LiteralPath $link) {
  $item = Get-Item -LiteralPath $link -Force
  $isLink = [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}
if ($isLink) {
  Say "$link 已是联接/链接，跳过迁移"
} elseif (Test-Path -LiteralPath $link) {
  Say "检测到实体目录 $link，开始迁移到 $ModelsDir（不删除源，只移动）"
  Get-ChildItem -LiteralPath $link -Force -ErrorAction SilentlyContinue | ForEach-Object {
    $target = Join-Path $ModelsDir $_.Name
    try {
      if (Test-Path -LiteralPath $target) {
        Move-Item -LiteralPath $_.FullName -Destination $target -Force -ErrorAction Stop
      } else {
        Move-Item -LiteralPath $_.FullName -Destination $ModelsDir -Force -ErrorAction Stop
      }
    } catch { Say ("迁移失败 " + $_.Name + " : " + $_.Exception.Message) }
  }
  $leftover = (Get-ChildItem -LiteralPath $link -Force -ErrorAction SilentlyContinue | Measure-Object).Count
  if ($leftover -eq 0) {
    Remove-Item -LiteralPath $link -Force -Recurse -ErrorAction SilentlyContinue
    $parent = Split-Path -Parent $link
    cmd /c mklink /J "`"$link`"" "`"$ModelsDir`"" | Out-Null
    Say "已建立目录联接：$link -> $ModelsDir"
  } else {
    Say "目录非空（$leftover 项），未建立联接，请手动确认后再试"
  }
} else {
  $parent = Split-Path -Parent $link
  if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
  cmd /c mklink /J "`"$link`"" "`"$ModelsDir`"" | Out-Null
  Say "已建立目录联接：$link -> $ModelsDir"
}

# 4) 显式 serve
$env:OLLAMA_MODELS = $ModelsDir
$env:OLLAMA_KEEP_ALIVE = "-1"
$env:OLLAMA_CONTEXT_LENGTH = "$ContextLength"
$env:OLLAMA_NUM_PARALLEL = "1"
$env:OLLAMA_MAX_LOADED_MODELS = "1"
Start-Process -FilePath $OllamaExe -ArgumentList "serve" -WindowStyle Hidden
Say "已启动 ollama serve（后台）"

# 5) 等待就绪
$ok = $false
for ($i = 0; $i -lt $WaitSeconds; $i++) {
  Start-Sleep -Seconds 2
  $r = curl.exe -s --max-time 3 "http://127.0.0.1:11434/api/tags"
  if ($r -match '"models"') { $ok = $true; break }
}
if ($ok) { Say "服务就绪：http://127.0.0.1:11434" } else { Say "服务未在 $($WaitSeconds*2)s 内就绪，请查看 ollama 日志" }

$free = [math]::Round((Get-PSDrive C).Free / 1GB, 2)
Say "C 盘剩余 ${free}GB"
Say "完成。下一步：ollama pull <model>，然后运行 warm_model.ps1 -InstallStartup"

#requires -Version 5.1
<#
.SYNOPSIS
  诊断 "memory layout cannot be allocated"，给出可执行结论。
.DESCRIPTION
  输出：物理内存余量、提交可用、已加载模型与显存占用、内存占用前若干进程、
  以及 Ollama 日志尾部（若存在）。据此判断是"总量不足"还是"重载瞬时峰值"。
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File diagnose_memory_error.ps1
#>
param(
  [string[]]$LogCandidates = @("$env:TEMP\ollama*.log", "D:\oll_srv_err.log", "D:\ollama_warm.log")
)

$os = Get-CimInstance Win32_OperatingSystem
$freeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
$commitFreeGB = [math]::Round($os.FreeVirtualMemory / 1MB, 2)

Write-Output "=== 内存 ==="
Write-Output ("物理内存总量: {0} GB" -f [math]::Round($os.TotalVisibleMemorySize / 1MB, 2))
Write-Output ("物理内存可用: {0} GB" -f $freeGB)
Write-Output ("提交可用:     {0} GB" -f $commitFreeGB)

Write-Output "`n=== 已加载模型 ==="
$ps = curl.exe -s --max-time 5 "http://127.0.0.1:11434/api/ps"
if ($ps) { Write-Output ($ps -replace "\s+", " ") } else { Write-Output "服务未响应（11434 端口未监听？）" }

Write-Output "`n=== 占用最高的进程 ==="
Get-Process | Sort-Object -Descending WorkingSet | Select-Object -First 10 |
  ForEach-Object { "{0,-24} {1,6} MB" -f $_.Name, [int]($_.WorkingSet / 1MB) }

Write-Output "`n=== 结论 ==="
$modelLoaded = ($ps -match '"expires_at"')
if ($modelLoaded -and $freeGB -lt 5.6) {
  Write-Output "模型已常驻（expires_at 很远的未来），后续请求复用已加载权重，不需要再申请 5GB 连续内存。"
  Write-Output "此时若仍报错，多半是有别的请求把它卸了再重载：确认 OLLAMA_MAX_LOADED_MODELS=1 且没有第二个客户端在拉不同参数的同名模型。"
} elseif ($freeGB -lt 5) {
  Write-Output "可用内存 ${freeGB}GB < 5GB：8B 模型（Q4 约 5.1GB 连续内存）会加载失败。"
  Write-Output "处理：关闭占用最高的应用后重试；或把模型换成 4B/更小量化；或降低上下文到 4096。"
} elseif ($freeGB -lt 5.6) {
  Write-Output "可用内存 ${freeGB}GB 处于临界区：可能偶发失败，建议预热常驻（warm_model.ps1）后再用。"
} else {
  Write-Output "可用内存 ${freeGB}GB 充足；若仍报错，多半是每次请求都在重载模型，检查 keep_alive 是否为 -1。"
}

Write-Output "`n=== 日志尾部 ==="
foreach ($pat in $LogCandidates) {
  Get-ChildItem -Path $pat -ErrorAction SilentlyContinue | ForEach-Object {
    Write-Output ("--- " + $_.FullName)
    Get-Content -LiteralPath $_.FullName -Tail 12 -ErrorAction SilentlyContinue |
      Where-Object { $_ -match "alloc|error|load|mmap|offload" }
  }
}

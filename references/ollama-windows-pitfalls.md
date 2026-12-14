# Ollama on Windows：踩过的坑与判据

## 1. 模型被写回 C 盘

现象：明明设了 `OLLAMA_MODELS=D:\OllamaModels`，`C:\Users\<user>\.ollama\models` 仍在长大，甚至把系统盘写满、命令都执行不了。

原因：Windows 托盘客户端（`ollama app.exe`）启动时不读该变量。

处理（双保险）：

```powershell
# 停掉全部 ollama 进程，显式 serve（子进程继承环境变量）
Get-Process -Name "ollama*" | Stop-Process -Force
Start-Process "$env:LOCALAPPDATA\Programs\Ollama\ollama.exe" -ArgumentList "serve" -WindowStyle Hidden
# 原位建联接，即便客户端忽略变量也落到目标盘
cmd /c mklink /J "%USERPROFILE%\.ollama\models" "D:\OllamaModels"
```

已存在的实体目录要先移动内容再删空目录，最后建联接；不要直接删模型。

## 2. 拉取中断 / 速度骤降

- 首次 `pull` 下到 80% 被杀掉：重新 `ollama pull` 会续传，不要删半成品 blob。
- 速度从 5MB/s 掉到 100–200KB/s 并持续：属单连接被限速，终止 pull 进程后重新发起即可换连接，已下好的 blob 不会重下。

## 3. `memory layout cannot be allocated`

日志特征（`OLLAMA_DEBUG=1` 时能看到）：

```
ggml_backend_cpu_buffer_type_alloc_buffer: failed to allocate buffer of size 5091851264
available layer vram ...
```

- 失败尺寸 ≈ 模型权重体积：8B Q4_K_M ≈ 5.09GB。
- 这是**一次性连续内存申请**，`UseMmap:false` 时无法只读映射文件，必须整块进内存。
- 与 `num_ctx` 大小不是主因，但 `num_ctx=131072` 会额外占 KV 缓存，务必降到 4096。
- 实测阈值（16GB 机器）：空闲 4.3GB 必失败；释放到 5.4GB 后同一条请求立刻成功。
- 结论：**要么腾出 ≥5.5GB 空闲，要么先预热常驻**，让后续请求复用已加载权重。

## 4. 常驻与开机预热

```
OLLAMA_KEEP_ALIVE=-1              # 模型永不过期
OLLAMA_CONTEXT_LENGTH=4096
OLLAMA_NUM_PARALLEL=1
OLLAMA_MAX_LOADED_MODELS=1
```

`/api/ps` 返回的 `expires_at: 2319-...` 即表示已常驻；`size_vram` 是 offload 到显存的量（GTX 1650 4GB 上 8B 约 2.9–3.4GB）。

开机自启放在「启动」文件夹（`shell:startup`）比创建计划任务更省事：`schtasks /Create` 在受限账户下会报 `Access is denied`。

## 5. 请求构造的编码陷阱

PowerShell 里拼接 JSON 提交中文时：

- 不要用 `Set-Content -Encoding ascii`（中文会变成 `?`，模型收到乱码还一本正经回答）。
- 用 `[IO.File]::WriteAllText($p, $json, (New-Object Text.UTF8Encoding $false))` 写无 BOM UTF-8，再 `curl.exe --data-binary "@$p"`。
- 不要在 `-d "..."` 里放中文，PowerShell 的引号转义会破坏 JSON。

## 6. 硬件预期（避免误判为故障）

| 配置 | 模型 | 速度 |
|---|---|---|
| Ryzen 5 5600 + GTX1650 4G + 16G | qwen3:8b Q4 | 8–9 tok/s |
| 同上 | gemma3:4b | 12 tok/s |

Qwen3 是 thinking 模型，默认先输出一长段思考，`max_tokens` 给太小会出现"回答为空但有 reasoning"。提问前加 `/no_think` 可跳过思考。

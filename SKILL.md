---
name: cherry-studio-local-llm
description: 在 Windows 上把免费大模型接入 Cherry Studio，两条路线：Ollama 本地推理（离线、隐私），或魔搭 ModelScope 免费云端 API（更强、国内直连）。并解决"模型装在 C 盘把系统盘写满""报 memory layout cannot be allocated""会话一直在用云端模型报用户额度不足""GitHub Models 免费额度没了怎么办"等问题。当用户要求"装免费模型/免费大模型""用 Cherry Studio 跑 Qwen/DeepSeek/Gemma""模型不要放 C 盘""离线也能聊天""想要比本地 8B 更强的免费模型""用 GitHub 账号白嫖模型"，或需要排查 Ollama 无视 OLLAMA_MODELS、显存不足、云端模型额度耗尽、魔搭 403/400/429 报错时使用。
---

# Cherry Studio + Ollama 本地免费大模型（Windows）

目标：让用户在一台普通 Windows 机器上，用 Cherry Studio 稳定调用**完全免费的本机模型**，模型文件不占系统盘，重启后依然可用；并能定位三类高频故障：显存/内存不足、模型落盘位置错误、Cherry 仍走云端模型。

仓库/更新源：`https://github.com/qq345142904dev/cherry-studio-local-llm-skill`（安装即把整个目录放到 `workspace/.user_skills/cherry-studio-local-llm/`）。

## 核心事实（先想清楚再动手）

- **Cherry Studio 的"额度不足"几乎都是模型选错了**：模型名带 `cherryin::` / `silicon::` 是云端付费通道，本地模型形如 `ollama::qwen3:8b`。切模型要改的是**智能体（agent）**和**会话（agent_session）**两条记录，改 `user_model` 无效。
- **Ollama Windows 托盘客户端会无视 `OLLAMA_MODELS`**，把模型写回 `C:\Users\<user>\.ollama\models`。要可靠落盘到别的盘，用「显式 `ollama.exe serve` + 目录联接（junction）」双保险。
- **`memory layout cannot be allocated` 的根因是可用内存不足**，不是上下文大小。模型权重是一整块连续内存（8B Q4 约 5.1GB），要 `free ≥ 5.5GB` 才稳；上下文 131072 会额外吃掉 KV 缓存，必须下调到 4096。
- **常驻模型比每次重载可靠**：`keep_alive = -1` 让模型留在内存/显存里，后续请求直接复用，不再重新申请大块内存。
- 推理速度参考（GTX 1650 4GB + 16GB 内存 + Ryzen 5 5600）：Qwen3 8B Q4 约 8–9 tok/s；Gemma3 4B 约 12 tok/s。8B 在 4GB 显存上只能部分 offload，属正常。

## 标准流程

### 1. 侦察现状（必做）

```powershell
# Cherry Studio 是否安装、Ollama 版本、模型列表
Test-Path "$env:LOCALAPPDATA\Programs\Cherry Studio\Cherry Studio.exe"
& "$env:LOCALAPPDATA\Programs\Ollama\ollama.exe" --version
curl.exe -s http://127.0.0.1:11434/api/tags
# 磁盘与内存
Get-PSDrive C,D | Select-Object Name,@{n='FreeGB';e={[math]::Round($_.Free/1GB,1)}}
(Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1MB
```

C 盘剩余 < 3GB 时先把清理做完（见 `references/disk-cleanup-recipe.md`），否则 `ollama pull` 会把盘写满并导致拉取失败。

### 2. 把 Ollama 模型库迁到非系统盘

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\setup_ollama_on_d.ps1 -ModelsDir "D:\OllamaModels"
```

脚本干四件事：写用户级环境变量（`OLLAMA_MODELS` / 常驻 / 上下文 4096 / 单并发）、停掉旧进程并显式 `serve`、把 `~\.ollama\models` 搬到目标盘并建 junction、等 `/api/tags` 就绪。**必须用 url-file 方式提交 JSON**（PowerShell 引号会破坏中文），脚本内部已处理。

### 3. 拉取并预热模型

```powershell
& "$env:LOCALAPPDATA\Programs\Ollama\ollama.exe" pull qwen3:8b
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\warm_model.ps1 -Model qwen3:8b -Context 4096 -InstallStartup
```

`-InstallStartup` 会在「启动」文件夹放快捷方式，登录后自动预热，避免开机第一次对话就撞内存分配失败。拉取中断后再次 `pull` 会断点续传，不要删半成品目录。

### 4. 在 Cherry Studio 里接入并切到本地模型

界面路径：设置 → 模型服务 → Ollama（地址 `http://localhost:11434`，开启）→ 同步模型 → 添加全部模型。默认模型在 设置 → 默认模型 → 默认助手模型。

若会话仍走云端模型（顶部显示 `cherryin::...` 或 `deepseek: siliconflow/...`），**不要反复点界面**，直接改库更稳：

```powershell
python scripts\switch_cherry_model.py --model "ollama::qwen3:8b" --name "Qwen3 8B" --agent "Cherry 小助手"
```

脚本会：强杀 Cherry Studio → 备份 `cherrystudio.sqlite` → 更新 `agent.model`、`agent_session.model`、`user_model.name/context_window/max_output_tokens` → checkpoint → 重启应用。改库后必须让用户重启应用才生效。

### 5. 验证

```powershell
curl.exe -s http://127.0.0.1:11434/api/ps          # 应有模型且 expires_at 很远
```

再用与 Cherry 相同的 OpenAI 兼容接口压一条（UTF-8 无 BOM 写文件，`--data-binary @file`）：

```powershell
$json = '{"model":"qwen3:8b","messages":[{"role":"user","content":"用一句话介绍你自己"}],"stream":false,"max_tokens":200}'
[IO.File]::WriteAllText("$env:TEMP\q.json", $json, (New-Object Text.UTF8Encoding $false))
curl.exe -s -X POST http://127.0.0.1:11434/v1/chat/completions -H "Content-Type: application/json" --data-binary "@$env:TEMP\q.json"
```

## 6. 想要比本地 8B 更强且仍然免费：魔搭 API-Inference

本地模型受显存档位限制（1650 4GB 跑 8B 约 9 tok/s）。需要更强时接**魔搭免费云端**，Cherry 内置 `modelscope` 预设，只差一个令牌：

```powershell
python scripts\install_modelscope_models.py --token "ms-你的令牌" --agent "Cherry 小助手" --restart
```

三个前置条件缺一不可，报错信息会直接告诉你缺哪个：绑**已实名**阿里云账号（`Please bind your Alibaba Cloud account before use.`）、**邮箱已验证**（`please complete your profile via email verification`）、令牌有效（`ms-` 开头）。模型 ID 必须用完整 `<org>/<model>`；`has no provider supported` 说明该模型没开免费通道，换模型即可。

**重要**：GitHub Models 已于 2026-07-30 全面退役（现在只返回 4 字节 `OK`），"用 GitHub 账号白嫖模型"已不可行，GitHub 只剩代码托管用途。完整判据、可用模型清单、魔粒额度、编码坑见 `references/modelscope-free-api.md`。

## 故障对照表

| 现象 | 判定 | 处理 |
|---|---|---|
| `memory layout cannot be allocated` + 日志 `failed to allocate buffer of size 5091...` | 可用内存 < 权重体积 | 关后台大户（浏览器/IDE）、`scripts\diagnose_memory_error.ps1` 看余量；上下文降到 4096 |
| 同上但内存充足 | 每次重载导致瞬时峰值 | `keep_alive=-1` 常驻（`warm_model.ps1`） |
| 拉取速度掉到 100–200KB/s 或卡住 | 单连接被限速 | 终止 pull 进程后重新 pull，会续传并换连接 |
| C 盘又被写满，`~\.ollama\models` 变大 | 托盘客户端无视环境变量 | 确认 junction 生效；必要时只保留 junction，不保留实体目录 |
| Cherry 报「用户额度不足 $0.000000」 | 会话绑定云端模型 | 用 `switch_cherry_model.py` 改 `agent_session.model` |
| 回答错乱、答非所问、出现广告话术 | 会话上下文占满或历史报错污染 | 让用户新建对话；`context_window` 保持 4096 |
| 界面点了模型没变化 | Cherry 缓存/需重启 | 改库后重启应用；不要连点 |
| 魔搭返回 `403 Please bind your Alibaba Cloud account` | 未绑定阿里云 | 个人中心→账号基础信息→绑定阿里云（需已实名） |
| 魔搭返回 `403 ... email verification` | 邮箱未验证 | 同页填邮箱→验证邮箱（有滑块，真人过） |
| 魔搭返回 `400 has no provider supported` | 该模型无免费通道 | 换实测可用模型，见 `references/modelscope-free-api.md` |
| 魔搭返回 `429 code 1305` | 模型忙，非配置问题 | 稍后重试或换模型 |
| 中文提问模型只回 `???` | 请求体被按 ASCII 编码 | 用 Python 以 UTF-8 编码发请求，或 `curl --data-binary @utf8文件` |

更细的踩坑与判据见 `references/ollama-windows-pitfalls.md`，库表字段见 `references/cherry-studio-db-schema.md`。

## 红线

- 改 `cherrystudio.sqlite` 前**必须**备份，且必须先退出 Cherry Studio（否则 WAL 冲突写不进去）。
- 不要为了腾内存直接杀用户正在编辑的 IDE/文档应用；先报告占用再问。
- 不主动删除用户模型目录；迁移用"移动 + 联接"，保留可回退路径。
- 不承诺推理速度；4GB 显存档位下 8B 模型慢是硬件限制，需要快就换 4B 或更小量化。

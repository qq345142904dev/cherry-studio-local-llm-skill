# 免费云端模型：ModelScope API-Inference 接入 Cherry Studio

本地 8B 模型在 4GB 显存上只有 8–9 tok/s，遇到长文/代码任务明显不够用。想要**又免费、又比本地强**的模型，目前国内最稳的一条路是魔搭（ModelScope）的 API-Inference。

## 先排除死路：GitHub Models 已于 2026-07-30 退役

- 公告：`https://github.blog/changelog/2026-07-01-github-models-is-being-fully-retired-on-july-30-2026/`
- 现在请求 `https://models.github.ai/inference/chat/completions` 只会拿到一个 4 字节 `OK` 空壳，`/catalog/models` 同理；旧的 `models.inference.ai.azure.com` 已 DNS 解析失败。
- 因此"用 GitHub 账号换免费推理额度"这条路彻底关闭，GitHub 官方建议迁移到 Microsoft Foundry（收费）。
- 仍然可以用 GitHub 做**代码托管**（本仓库），但不能当免费模型来源。

其他实测：Groq 返回 403（区域受限）；OpenRouter 可达（模型列表 200），但注册页有人机校验（`/sign-up/protect-check`），脚本过不去，需要真人点；智谱/SiliconFlow/DashScope 端点可达（401），但都需要各自的 Key。

## 魔搭 API-Inference 的三个硬门槛

接口本身免费，但**三项前置缺一不可**，缺哪项就报哪项，报错信息很明确：

| 缺什么 | 真实报错 | 解决 |
|---|---|---|
| 未绑定阿里云账号 | `403 {"error":{"message":"Please bind your Alibaba Cloud account before use."}}` | 魔搭 → 个人中心 → 账号基础信息 → 绑定阿里云账号（阿里云侧需已实名） |
| 邮箱未验证 | `403 {"error":{"message":"For account security, please complete your profile via email verification. ModelScope Magicubes is only available to verified accounts."}}` | 同一页面填联系邮箱 → 验证邮箱（有阿里云滑块验证，需真人拖一下） |
| 令牌缺失/无效 | `401` | 访问令牌页新建，形如 `ms-xxxxxxxx-xxxx-...` |

绑定成功后该页会显示「绑定阿里云账号：<账号名> 已实名」。

### 额度：魔粒（Magicube）

- 每日登录 200 粒，绑定阿里云再 +50，短期魔粒 24 小时过期；完善资料/社区贡献给长期魔粒（90 天）。
- 按次扣减：轻量模型约 0.5 粒、主流约 1 粒、旗舰约 2 粒 → 250 粒 ≈ 轻量 500 次 / 主流 250 次 / 旗舰 125 次。
- 官方明确：非商业化免费服务，动态限流，**不要当生产后端**。

## 接口形态

```
base_url : https://api-inference.modelscope.cn/v1
api_key  : ms- 开头的访问令牌
model    : 模型页上的完整 ID，形如 Qwen/Qwen3.8-Flash-Next（大小写敏感，不能用简称）
```

OpenAI 兼容，`/v1/chat/completions` 直接可用。列模型：`GET /v1/models`（这个端点不鉴权也能读）。

## 模型可用性：列表里有 ≠ 能调

`/v1/models` 返回 42 个模型，但免费推理通道只开了其中一部分。实测判据：

- `400 {"error":{"message":"Model id : <id> , has no provider supported"}}` → 该模型没有免费提供方，放弃。
- `429 {"error":{"code":"1305","message":"该模型当前访问量过大，请您稍后再试"}}` → 模型忙，稍后重试，别当成配置错误。
- `401 invalid_model` → 该模型对当前账号未开放（如 PaddlePaddle/ERNIE 系列）。

本机（2026-12）实测可用的模型与首字延迟：

| 模型 ID | 延迟 | 定位 |
|---|---|---|
| `Qwen/Qwen3.8-Flash-Next` | 1.4s | 日常主力，中文顺 |
| `deepseek-ai/DeepSeek-V4.1-Flash-1017` | 1.0s | 写作、代码 |
| `ZhipuAI/GLM-5.2` | 2.2s | 综合均衡 |
| `Qwen/Qwen3.5-122B-A10B` | 9.3s | 大模型，难题 |
| `Qwen/Qwen3.5-397B-A17B` | 12.2s | 旗舰，逻辑最强 |
| `ZhipuAI/GLM-4.7-Flash` | 常 429 | 轻量备用 |

不可用（`has no provider supported`）：`deepseek-ai/DeepSeek-V4-Pro`、`deepseek-ai/DeepSeek-V4-Flash-0731`、`moonshotai/Kimi-K3.1-Pro`、`stepfun-ai/Step3.7-Flash`、`MiniMax/MiniMax-M3`。

## 中文请求的编码坑（重要）

用 PowerShell `Invoke-RestMethod -Body` 发中文，会被按 ASCII 编码，模型收到 `???`。三种安全做法：

1. 用 Python `json.dumps(..., ensure_ascii=False).encode('utf-8')`（推荐，见 `scripts/install_modelscope_models.py`）；
2. 写 UTF-8 无 BOM 文件后 `curl.exe --data-binary @file`；
3. `[Text.Encoding]::UTF8.GetBytes($json)` 后传 `-Body`。

## 写进 Cherry Studio

Cherry 内置 `modelscope` 预设，只是默认禁用。需要一个脚本做三件事（`scripts/install_modelscope_models.py` 已实现）：

1. `user_provider`：`provider_id='modelscope'` 行写入
   - `api_keys = [{"id":"<uuid>","key":"ms-...","label":"ModelScope","isEnabled":true}]`
   - `endpoint_configs = {"openai-chat-completions":{"baseUrl":"https://api-inference.modelscope.cn/v1"}}`
   - `default_chat_endpoint = "openai-chat-completions"`、`is_enabled = 1`
2. `user_model`：每个模型一行，`id = "modelscope::<完整模型ID>"`，`endpoint_types = ["openai-chat-completions"]`，`context_window` 保守给 32768、`max_output_tokens` 4096。
3. `agent` / `agent_session`：把要用的智能体的 `model` 指到 `modelscope::<模型ID>`。

### 踩过的约束

- `user_model` 有 CHECK 约束 `user_model_custom_config_check`：**`preset_model_id` 非空，或 `name`+`capabilities`+`supports_streaming` 三者都非空**。手工插行时 `capabilities` 必须给 `'[]'`、`supports_streaming` 给 `1`，否则 `IntegrityError`。
- 改库前必须退出 Cherry Studio（Electron 有 8 个进程，`CloseMainWindow` 常常关不掉，需 `Stop-Process -Force`），并先备份 `cherrystudio.sqlite`。
- 写完执行 `PRAGMA wal_checkpoint(TRUNCATE)`，再启动应用，配置才会被读到。

## 安全

- 令牌等同账号密钥，只写本机数据库，不要进 Git、不要贴群；用完的临时脚本、剪贴板要清。
- 换令牌流程：魔搭访问令牌页删除旧令牌 → 重建 → 用脚本重跑一次即可。

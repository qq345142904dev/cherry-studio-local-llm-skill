# Cherry Studio 配置库：模型绑定在哪

数据库：`%APPDATA%\CherryStudio\Data\cherrystudio.sqlite`（SQLite，WAL 模式）

## 关键表

| 表 | 关键列 | 用途 |
|---|---|---|
| `user_provider` | `provider_id, is_enabled` | 供应商开关。Ollama 的 `provider_id='ollama'` |
| `user_model` | `id, provider_id, model_id, name, context_window, max_output_tokens, is_enabled` | 已同步的模型清单。本地模型 `id` 形如 `ollama::qwen3:8b` |
| `agent` | `id, name, model, plan_model, small_model` | **智能体**（"Cherry 小助手"等）的默认模型 |
| `agent_session` | `id, agent_id, name, model, local_model` | **具体会话**的模型绑定，和 agent 各存一份 |
| `topic` | `id, assistant_id, active_node_id` | 旧版"助手/话题"结构，v2 起会话主要走 `agent_session` |
| `assistant` | `id, model_id, settings` | 旧版助手，`model_id` 可为空 |

## 为什么改 `user_model` 没用

`user_model` 只是"这个模型存在且启用"，不决定某次对话用谁。真正决定请求发给谁的是 `agent_session.model`（会话级）和 `agent.model`（新建会话的默认值）。所以"额度不足"这类报错，必须改这两张表。

模型引用格式统一为 `provider::model`：

- 本地：`ollama::qwen3:8b`
- 云端：`cherryin::deepseek/deepseek-v3.2(free)`、`silicon::...`

## 改库的安全步骤

1. `taskkill /IM "Cherry Studio.exe" /F`，等 4–5 秒（进程多，要全部退出，否则 WAL 锁冲突）。
2. 复制 `cherrystudio.sqlite` 为带时间戳的备份。
3. `UPDATE agent SET model=? WHERE id=?`、`UPDATE agent_session SET model=? WHERE agent_id=?`。
4. `UPDATE user_model SET name=?, context_window=?, max_output_tokens=? WHERE id=?`。
5. `PRAGMA wal_checkpoint(TRUNCATE)`，关闭连接。
6. 重启 `Cherry Studio.exe`；界面顶部应显示新模型名 + 供应商（如 `Qwen3 8B | Ollama`）。

## 上下文参数建议

| 硬件 | context_window | max_output_tokens |
|---|---|---|
| 16GB 内存 / 4GB 显存 | 4096 | 2048 |
| 32GB 内存 / 8GB+ 显存 | 8192 | 4096 |

`context_window` 为空时 Cherry 会按模型元数据发 131072，8B 模型在 16GB 机器上必炸。

## 已知掩码信息

`user_provider.api_keys` 里存的是明文 API Key 与 OAuth token。**任何导出、截图、提交到 Git 的操作都不能包含该文件或该表内容。**

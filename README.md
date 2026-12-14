# cherry-studio-local-llm

把**完全免费**的大模型接进 Cherry Studio 的实操 Skill，两条路线任选：本地 Ollama（离线、隐私），或魔搭 ModelScope 免费云端 API（更强、国内直连）。附带这套流程里踩过的全部坑。

适用于 Windows；在一台 Ryzen 5 5600 / 16GB 内存 / GTX 1650 4GB 的机器上实测：C 盘从写满恢复到 45GB 空闲，Qwen3 8B 常驻可用、约 9 tok/s；魔搭 Qwen3.8 Flash Next 首字 1.4 秒、Qwen3.5 397B 12.2 秒。

## 它解决什么

| 症状 | 这个包怎么处理 |
|---|---|
| 想在 Cherry Studio 用免费模型，不想折腾账号/额度 | 走本地 Ollama，无额度、可离线 |
| 8B 模型把 C 盘写满 | 模型库迁到 D 盘 + 目录联接兜底 |
| `memory layout cannot be allocated` | 预热常驻 + 上下文降到 4096 + 内存诊断 |
| Cherry 报"用户额度不足 $0.000000" | 直接改库把智能体/会话切到 `ollama::*` 或 `modelscope::*` |
| 想要比本地 8B 更强的免费模型 | 接魔搭 API-Inference（绑实名阿里云 + 邮箱验证 + 令牌） |
| 以为能用 GitHub 账号白嫖模型 | GitHub Models 已于 2026-07-30 退役，此路已断 |
| C 盘被 Windows.old 占掉 30GB | 官方 cleanmgr 引擎清理脚本 |

## 目录

```
SKILL.md                                  技能主体（含标准流程与故障对照表）
scripts/
  setup_ollama_on_d.ps1                   模型库迁盘 + 环境变量 + junction + serve
  warm_model.ps1                          预热常驻（keep_alive=-1）+ 开机自启
  switch_cherry_model.py                  改库切换智能体/会话模型（自动备份+重启）
  install_modelscope_models.py            接入魔搭免费云端模型（自动备份+可重启）
  diagnose_memory_error.ps1               内存/显存/日志一键诊断
  clean_winold_cleanmgr.ps1               管理员清理 Windows.old
  scan_duplicates.py                      重复文件扫描（只报告）
references/
  ollama-windows-pitfalls.md              Ollama on Windows 踩坑与判据
  cherry-studio-db-schema.md              Cherry Studio 配置库表结构
  modelscope-free-api.md                  魔搭免费 API 全流程、可用模型、403/400/429 判据
  disk-cleanup-recipe.md                  C 盘清理顺序与红线
```

## 快速开始

```powershell
# 1. 模型库迁到 D 盘（可改 -ModelsDir）
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\setup_ollama_on_d.ps1 -ModelsDir "D:\OllamaModels"

# 2. 拉模型 + 预热 + 开机自启
& "$env:LOCALAPPDATA\Programs\Ollama\ollama.exe" pull qwen3:8b
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\warm_model.ps1 -Model qwen3:8b -Context 4096 -InstallStartup

# 3. Cherry Studio 里同步 Ollama 模型后，把会话切到本地模型
python scripts\switch_cherry_model.py --model "ollama::qwen3:8b" --name "Qwen3 8B" --agent "Cherry 小助手"

# 4.（可选）接魔搭免费云端模型，比本地 8B 强
#    前置：魔搭账号绑已实名阿里云 + 邮箱验证 + 访问令牌
python scripts\install_modelscope_models.py --token "ms-你的令牌" --agent "Cherry 小助手" --restart
```

## 安装为 Skill

```powershell
git clone https://github.com/qq345142904dev/cherry-studio-local-llm-skill.git "$env:APPDATA\..\cherry-studio-local-llm-skill"
```

把本仓库整个目录复制到 Agent 的 `workspace/.user_skills/cherry-studio-local-llm/`，`SKILL.md` 即生效。

## 更新

```powershell
cd cherry-studio-local-llm-skill
git pull
```

推自己的改动需要 GitHub Token（2021 年起不再支持密码做 git 推送）：

```powershell
git add -A; git commit -m "update"
git push   # 提示输入时：用户名 qq345142904dev，密码处填 ghp_ 开头的 token
```

## 注意

- 脚本会修改用户级环境变量、创建目录联接、改写 Cherry Studio 配置库；改库前自动备份。
- 不包含任何 API Key、账号、聊天记录。
- 清理类脚本只清缓存/更新残留/旧系统备份，不碰个人文件。

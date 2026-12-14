#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""把 ModelScope API-Inference 接入 Cherry Studio（Windows）。

用法：
    python install_modelscope_models.py --token ms-xxxxxxxx-... \
        --models "Qwen/Qwen3.8-Flash-Next" "deepseek-ai/DeepSeek-V4.1-Flash-1017" \
        --agent "Cherry 小助手"

做四件事：
  1. 备份 cherrystudio.sqlite（带时间戳）
  2. 停掉 Cherry Studio（Electron 多进程，CloseMainWindow 常常无效，直接 Force）
  3. 写 user_provider(modelscope) 与 user_model(modelscope::<id>)
  4. 可选：把指定智能体的 model 指过去，并重启应用

前置条件（缺一个接口就报错）：
  - 魔搭账号已绑定**已实名**的阿里云账号
  - 魔搭账号邮箱已验证
  - 令牌来自 https://modelscope.cn/my/settings/accessToken

注意：模型 ID 必须是模型页上的完整 `<org>/<model>`，大小写敏感。
"""
import argparse
import json
import os
import shutil
import sqlite3
import subprocess
import sys
import time
import uuid

BASE_URL = "https://api-inference.modelscope.cn/v1"
CHERRY_EXE = os.path.join(
    os.environ.get("LOCALAPPDATA", ""), "Programs", "Cherry Studio", "Cherry Studio.exe"
)
DB_PATH = os.path.join(
    os.environ.get("APPDATA", ""), "CherryStudio", "Data", "cherrystudio.sqlite"
)

DEFAULT_MODELS = [
    ("Qwen/Qwen3.8-Flash-Next", "Qwen3.8 Flash Next", "Qwen"),
    ("deepseek-ai/DeepSeek-V4.1-Flash-1017", "DeepSeek V4.1 Flash 1017", "DeepSeek"),
    ("ZhipuAI/GLM-5.2", "GLM-5.2", "ZhiPu"),
    ("Qwen/Qwen3.5-122B-A10B", "Qwen3.5 122B A10B", "Qwen"),
    ("Qwen/Qwen3.5-397B-A17B", "Qwen3.5 397B A17B", "Qwen"),
]


def stop_cherry():
    """强制结束 Cherry Studio，返回是否原本在运行。"""
    try:
        out = subprocess.run(
            ["tasklist", "/FI", "IMAGENAME eq Cherry Studio.exe"],
            capture_output=True, text=True, errors="ignore",
        ).stdout
    except Exception:
        return False
    if "Cherry Studio.exe" not in out:
        return False
    subprocess.run(["taskkill", "/IM", "Cherry Studio.exe", "/F", "/T"],
                   capture_output=True, errors="ignore")
    time.sleep(3)
    return True


def install(token, models, agent_names, restart):
    if not os.path.isfile(DB_PATH):
        sys.exit("找不到数据库：" + DB_PATH + "（Cherry Studio 是否安装过？）")

    stop_cherry()

    stamp = time.strftime("%Y%m%d%H%M%S")
    backup = DB_PATH + ".bak_" + stamp
    shutil.copy2(DB_PATH, backup)
    print("已备份 ->", backup)

    now = int(time.time() * 1000)
    con = sqlite3.connect(DB_PATH)
    cur = con.cursor()

    keys = [{"id": str(uuid.uuid4()), "key": token, "label": "ModelScope", "isEnabled": True}]
    endpoints = {"openai-chat-completions": {"baseUrl": BASE_URL}}
    cur.execute(
        """UPDATE user_provider
              SET api_keys=?, is_enabled=1, endpoint_configs=?, default_chat_endpoint=?, updated_at=?
            WHERE provider_id='modelscope'""",
        (json.dumps(keys, ensure_ascii=False), json.dumps(endpoints),
         "openai-chat-completions", now),
    )
    if cur.rowcount == 0:
        print("警告：库里没有 modelscope 预设行，请先在 Cherry 设置里启用一次 ModelScope 再重跑")

    for order, (mid, name, group) in enumerate(models):
        row_id = "modelscope::" + mid
        exists = cur.execute("select 1 from user_model where id=?", (row_id,)).fetchone()
        if exists:
            cur.execute(
                """UPDATE user_model
                      SET is_enabled=1, is_hidden=0, context_window=32768, max_output_tokens=4096,
                          capabilities='[]', supports_streaming=1, endpoint_types=?, updated_at=?
                    WHERE id=?""",
                (json.dumps(["openai-chat-completions"]), now, row_id),
            )
            print("更新模型", mid)
        else:
            # CHECK 约束：preset_model_id 非空，或 name+capabilities+supports_streaming 全非空
            cur.execute(
                """INSERT INTO user_model
                   (id, provider_id, model_id, preset_model_id, name, description, "group", capabilities,
                    input_modalities, output_modalities, endpoint_types, context_window, max_input_tokens,
                    max_output_tokens, supports_streaming, reasoning, parameters, pricing, is_enabled,
                    is_hidden, is_deprecated, order_key, notes, created_at, updated_at,
                    input_modalities_explicit, custom_parameters)
                   VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)""",
                (row_id, "modelscope", mid, None, name, None, group, "[]", None, None,
                 json.dumps(["openai-chat-completions"]), 32768, None, 4096, 1, None, None, None,
                 1, 0, 0, "z%02d" % order, None, now, now, 0, None),
            )
            print("新增模型", mid)

    target = "modelscope::" + models[0][0]
    for agent in agent_names:
        cur.execute("update agent set model=? where name=?", (target, agent))
        if cur.rowcount:
            print("智能体已切到", target, ":", agent)
    cur.execute(
        "update agent_session set model=? where model is null or model like 'ollama::%'",
        (target,),
    )
    con.commit()
    con.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    con.close()
    print("写入完成，默认模型：", target)

    if restart and os.path.isfile(CHERRY_EXE):
        subprocess.Popen([CHERRY_EXE], close_fds=True)
        print("已重启 Cherry Studio")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--token", required=True, help="ms- 开头的魔搭访问令牌")
    ap.add_argument("--models", nargs="*", default=None,
                    help="完整模型 ID 列表；不传则使用实测可用的一组")
    ap.add_argument("--agent", nargs="*", default=["Cherry 小助手"], help="要切换的智能体名称")
    ap.add_argument("--restart", action="store_true", help="写完自动重启 Cherry Studio")
    args = ap.parse_args()

    if args.models:
        models = [(m, m.split("/")[-1], m.split("/")[0]) for m in args.models]
    else:
        models = DEFAULT_MODELS
    install(args.token.strip(), models, args.agent, args.restart)


if __name__ == "__main__":
    main()

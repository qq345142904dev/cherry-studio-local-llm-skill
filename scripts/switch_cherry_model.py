#!/usr/bin/env python3
"""把 Cherry Studio 的智能体与会话切到本地 Ollama 模型。

背景：Cherry Studio 的「默认助手模型」只影响新建会话；已有会话与智能体各自
在数据库里存了 model 字段。界面点不动或点了不生效时，直接改库最可靠。

用法:
  python switch_cherry_model.py --model "ollama::qwen3:8b" --name "Qwen3 8B" --agent "Cherry 小助手"

流程: 强杀 Cherry Studio -> 备份库 -> 更新 agent / agent_session / user_model -> checkpoint -> 重启应用
"""
import argparse
import datetime
import os
import shutil
import subprocess
import sys
import time

DEFAULT_DB = os.path.join(os.environ["APPDATA"], "CherryStudio", "Data", "cherrystudio.sqlite")
DEFAULT_EXE = os.path.join(os.environ["LOCALAPPDATA"], "Programs", "Cherry Studio", "Cherry Studio.exe")


def kill_app():
    subprocess.run(["taskkill", "/IM", "Cherry Studio.exe", "/F"],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(4)


def backup(db):
    stamp = datetime.datetime.now().strftime("%Y%m%d%H%M%S")
    dst = "%s.bak_%s" % (db, stamp)
    shutil.copy2(db, dst)
    return dst


def update(db, model, display_name, agent_name, context, max_output):
    import sqlite3
    con = sqlite3.connect(db)
    cur = con.cursor()
    report = []

    cur.execute("select id, name, model from agent")
    agents = cur.fetchall()
    targets = [a for a in agents if agent_name and agent_name in (a[1] or "")]
    if not targets:
        report.append("未匹配到智能体 '%s'，现有: %s" % (agent_name, [(a[1], a[2]) for a in agents]))
        return con, report

    for aid, aname, old in targets:
        cur.execute("update agent set model=? where id=?", (model, aid))
        report.append("agent[%s] %s -> %s" % (aname, old, model))
        cur.execute("update agent_session set model=? where agent_id=?", (model, aid))
        report.append("agent_session(agent_id=%s) 更新 %d 条" % (aid, cur.rowcount))

    cur.execute("update user_model set name=?, context_window=?, max_output_tokens=? where id=?",
                (display_name, context, max_output, model))
    report.append("user_model[%s] name/context/max_output 更新 %d 条" % (model, cur.rowcount))

    con.commit()
    cur.execute("pragma wal_checkpoint(TRUNCATE)")
    con.close()
    return None, report


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", default="ollama::qwen3:8b", help="形如 ollama::qwen3:8b")
    ap.add_argument("--name", default="Qwen3 8B", help="界面显示名")
    ap.add_argument("--agent", default="Cherry 小助手", help="智能体名称关键字")
    ap.add_argument("--context", type=int, default=4096)
    ap.add_argument("--max-output", type=int, default=2048)
    ap.add_argument("--db", default=DEFAULT_DB)
    ap.add_argument("--exe", default=DEFAULT_EXE)
    ap.add_argument("--no-restart", action="store_true")
    args = ap.parse_args()

    if not os.path.exists(args.db):
        sys.exit("找不到数据库: " + args.db)

    kill_app()
    bak = backup(args.db)
    print("已备份:", bak)

    _, report = update(args.db, args.model, args.name, args.agent, args.context, args.max_output)
    for line in report:
        print(line)

    if not args.no_restart and os.path.exists(args.exe):
        subprocess.Popen([args.exe], close_fds=True)
        print("已重新启动 Cherry Studio")


if __name__ == "__main__":
    main()

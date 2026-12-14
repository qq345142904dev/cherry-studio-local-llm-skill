#!/usr/bin/env python3
"""按"大小分组 + 首尾块 MD5"找出重复文件，只报告不删除。

用法:
  python scan_duplicates.py --root "C:\\Users\\Administrator" --min-mb 20 --out dup_report.json

为什么不用全文件哈希: 个人目录动辄几十 GB，逐字节哈希太慢；
大文件重复往往完全相同，用"尺寸 + 头 1MB + 尾 1MB"的指纹即可可靠筛出候选。
删除前务必肉眼确认（同名不同版本、安装包、素材文件都可能命中）。
"""
import argparse
import hashlib
import json
import os
import sys
from collections import defaultdict

SKIP_DIRS = {"$RECYCLE.BIN", "System Volume Information", "node_modules", ".git", "Windows", "Windows.old"}


def head_tail_md5(path, chunk=1024 * 1024):
    h = hashlib.md5()
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        h.update(f.read(chunk))
        if size > chunk * 2:
            f.seek(-chunk, os.SEEK_END)
            h.update(f.read(chunk))
    return h.hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True)
    ap.add_argument("--min-mb", type=float, default=20)
    ap.add_argument("--out", default="dup_report.json")
    args = ap.parse_args()

    if not os.path.isdir(args.root):
        sys.exit("目录不存在: " + args.root)

    min_size = int(args.min_mb * 1024 * 1024)
    by_size = defaultdict(list)
    scanned = 0
    for dirpath, dirnames, filenames in os.walk(args.root, topdown=True):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for fn in filenames:
            p = os.path.join(dirpath, fn)
            try:
                st = os.stat(p)
            except OSError:
                continue
            if st.st_size >= min_size:
                by_size[st.st_size].append(p)
            scanned += 1

    groups = []
    for size, paths in by_size.items():
        if len(paths) < 2:
            continue
        by_fp = defaultdict(list)
        for p in paths:
            try:
                by_fp[head_tail_md5(p)].append(p)
            except OSError:
                continue
        for fp, same in by_fp.items():
            if len(same) > 1:
                groups.append({
                    "size_mb": round(size / 1024 / 1024, 1),
                    "fingerprint": fp,
                    "files": same,
                    "wasted_mb": round(size * (len(same) - 1) / 1024 / 1024, 1),
                })

    groups.sort(key=lambda g: -g["wasted_mb"])
    total = round(sum(g["wasted_mb"] for g in groups), 1)
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump({"scanned_files": scanned, "groups": groups, "wasted_mb_total": total}, f, ensure_ascii=False, indent=2)

    print("扫描文件数: %d" % scanned)
    print("重复组: %d，可释放约 %.1f MB" % (len(groups), total))
    for g in groups[:15]:
        print("  %6.1f MB x%d  %s" % (g["size_mb"], len(g["files"]), g["files"][0]))
    print("明细已写入: " + args.out)


if __name__ == "__main__":
    main()

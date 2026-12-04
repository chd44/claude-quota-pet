#!/usr/bin/env python3
"""护栏：历史估算代码（QuotaPetLegacy）不能接回 App。
App（含演示模式和预览）、Core、启动助手、运行测试都不得 import QuotaPetLegacy；只有 QuotaPetChecks（自检）用它，不在检查范围内。
Package.swift 里 QuotaPet 也不依赖它，这里再按源码兜一次底。ALLOWED 留空；真要放行某个文件，先和维护者确认。"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))

ALLOWED: set = set()
CHECKED_DIRS = [
    "Sources/QuotaPet",
    "Sources/QuotaPetCore",
    "Sources/QuotaPetLauncher",
    "Tests",
]
IMPORT = re.compile(r"^\s*(?:@testable\s+)?import\s+(?:\w+\s+)?QuotaPetLegacy\b", re.M)


def main() -> int:
    bad = []
    seen_allowed = set()
    for rel_dir in CHECKED_DIRS:
        for dirpath, _, names in os.walk(os.path.join(ROOT, rel_dir)):
            for name in names:
                if not name.endswith(".swift"):
                    continue
                path = os.path.join(dirpath, name)
                rel = os.path.relpath(path, ROOT)
                with open(path, encoding="utf-8") as f:
                    if not IMPORT.search(f.read()):
                        continue
                if rel in ALLOWED:
                    seen_allowed.add(rel)
                else:
                    bad.append(rel)
    if bad:
        print("✗ 这些文件 import 了 QuotaPetLegacy（历史估算代码只给自检用）：")
        for rel in sorted(bad):
            print("   " + rel)
        return 1
    stale = sorted(ALLOWED - seen_allowed)
    note = f"（ALLOWED 里有 {len(stale)} 个已不再需要：{', '.join(stale)}）" if stale else ""
    print(f"✓ App、Core、启动助手和运行测试都没有 import QuotaPetLegacy{note}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

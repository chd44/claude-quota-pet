#!/usr/bin/env python3
"""把上一个正式版以来的提交整理成 GitHub Release 草稿。

- 版本号读 QuotaPet/Resources/Info.plist；还没改版本号时先按「上一版补丁号 + 1」起名。
- 只把改了 App 本体（QuotaPet/Sources 里除自检和历史代码以外的部分、QuotaPet/Resources）的提交
  写进「这一版的变化」，提交标题「甲：乙」写成「**甲**：乙」。README、计划、CI、测试、发布提交
  列在最后的折叠段里，发布前删掉。
- 升级、安装、联网说明和英文部分照抄上一版正式说明，只换版本号；英文的「What's new」留空待补。
- 草稿正文末尾记一个指纹。指纹对不上（说明手动改过），或者已经有一份不是这里建的草稿，就不动它。

本地试跑：python3 .github/scripts/release-draft.py --dry-run （只打印，不写 GitHub）
"""
import hashlib
import json
import os
import plistlib
import re
import subprocess
import sys

REPO = os.environ.get("GITHUB_REPOSITORY", "chd44/claude-quota-pet")
DRY_RUN = "--dry-run" in sys.argv
MARK = "<!-- release-draft:"

USER_PATHS = ("QuotaPet/Sources/", "QuotaPet/Resources/")
NOT_USER_PATHS = ("QuotaPet/Sources/QuotaPetChecks/", "QuotaPet/Sources/QuotaPetLegacy/")


def sh(*args, stdin=None):
    return subprocess.run(args, check=True, capture_output=True, text=True, input=stdin).stdout


def api(path, method="GET", body=None):
    args = ["gh", "api", "-X", method, path]
    if body is not None:
        args += ["--input", "-"]
    out = sh(*args, stdin=json.dumps(body) if body is not None else None)
    return json.loads(out) if out.strip() else None


def vtuple(v):
    return tuple(int(x) for x in re.findall(r"\d+", v)[:3])


def fingerprint(text):
    # 网页上保存过会把换行改成 \r\n、去掉末尾空白，比之前先统一掉
    text = text.replace("\r\n", "\n").rstrip()
    return hashlib.sha256(text.encode()).hexdigest()[:16]


def split_body(body):
    """返回（正文, 正文末尾记下的指纹）。没有指纹就是 None。"""
    m = re.search(r"\n*<!-- release-draft:([0-9a-f]+) -->\s*$", body or "")
    if not m:
        return body or "", None
    return body[: m.start()], m.group(1)


def is_user_facing(sha):
    files = sh("git", "show", "--name-only", "--format=", sha).split()
    return any(f.startswith(USER_PATHS) and not f.startswith(NOT_USER_PATHS) for f in files)


def bullets(subjects):
    """「甲：乙」写成「**甲**：乙」；同一个甲的几条提交并成一行，用分号隔开。"""
    groups = {}
    for s in subjects:
        head, sep, rest = s.partition("：")
        key = head if sep and rest else s
        groups.setdefault(key, []).append(rest if sep and rest else None)
    lines = []
    for key, rests in groups.items():
        rests = [r for r in rests if r]
        lines.append(f"- **{key}**：{'；'.join(rests)}" if rests else f"- {key}")
    return lines


def replace_block(text, start, end, new):
    i = text.find(start)
    j = text.find(end, i + len(start)) if i >= 0 else -1
    if i < 0 or j < 0:
        return None
    return text[: i + len(start)] + "\n\n" + new + "\n" + text[j:]


def main():
    with open("QuotaPet/Resources/Info.plist", "rb") as f:
        info = plistlib.load(f)
    plist_ver, build = info["CFBundleShortVersionString"], info["CFBundleVersion"]

    latest = api(f"repos/{REPO}/releases/latest")
    prev_tag = latest["tag_name"]
    prev_ver = prev_tag.lstrip("v")
    if vtuple(plist_ver) > vtuple(prev_ver):
        ver, ver_note = plist_ver, f"build {build}"
    else:
        a, b, c = vtuple(prev_ver)
        ver, ver_note = f"{a}.{b}.{c + 1}", "版本号还没改，先按补丁号 + 1 起名"
    tag = f"v{ver}"

    log = sh("git", "log", "--no-merges", "--reverse", "--format=%H%x00%s", f"{prev_tag}..HEAD")
    shown, hidden = [], []
    for line in filter(None, log.splitlines()):
        sha, subject = line.split("\0", 1)
        if not subject.startswith("发布 ") and is_user_facing(sha):
            shown.append(subject)
        else:
            hidden.append(f"- {sha[:7]} {subject}")

    changes = "\n".join(bullets(shown)) or "- （这次还没有改到 App 本体的提交）"
    body = replace_block(latest["body"], "**这一版的变化**", "\n**升级**", changes)
    if body is None:  # 上一版说明的格式变了：退回最简单的样子
        body = "**这一版的变化**\n\n" + changes + "\n"
    else:
        body = re.sub(rf"(?<![\d.]){re.escape(prev_ver)}(?![\d])", ver, body)
        en = replace_block(body, "**What's new**", "\n**Upgrading**", "- （发布前补上英文说明）")
        body = en or body
    if hidden:
        body += (
            "\n\n<details><summary>没写进说明的提交（发布前删掉这一段）</summary>\n\n"
            + "\n".join(hidden)
            + "\n\n</details>"
        )
    body = body.rstrip() + "\n"
    full = f"{body}\n{MARK}{fingerprint(body)} -->\n"
    name = f"QuotaPet {ver}"

    print(f"上一版 {prev_tag}，草稿 {tag}（{ver_note}），写进说明 {len(shown)} 个提交，折叠 {len(hidden)} 条")
    if DRY_RUN:
        print("---\n" + full)
        return

    drafts = [r for r in api(f"repos/{REPO}/releases?per_page=30") if r["draft"]]
    ours = []
    for r in drafts:
        text, fp = split_body(r["body"])
        if fp is None:
            print(f"已经有一份手动建的草稿（{r['name']}），不动它")
            return
        if fp != fingerprint(text):
            print(f"草稿「{r['name']}」手动改过了，不再覆盖")
            return
        ours.append(r)

    payload = {
        "tag_name": tag,
        "target_commitish": os.environ.get("GITHUB_SHA", "main"),
        "name": name,
        "body": full,
        "draft": True,
    }
    if ours:
        api(f"repos/{REPO}/releases/{ours[0]['id']}", "PATCH", payload)
        print(f"已更新草稿：{name}")
    else:
        api(f"repos/{REPO}/releases", "POST", payload)
        print(f"已新建草稿：{name}")


if __name__ == "__main__":
    main()

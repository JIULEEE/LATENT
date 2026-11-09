"""扫描源码/文档里的不可见字符（软连字符 U+00AD、零宽空格 U+200B、BOM U+FEFF）。

事故背景：文档里混进 2 个 U+00AD（`SPEKTRA----LAB`），肉眼完全看不出，
但 `grep` 永远匹配不到——排查时会怀疑"文件被写坏了"。

用法：python check-invisibles.py <repo-root>
退出码：0 干净；1 有不可见字符。
"""
import io
import os
import sys

BAD = {
    "\u00ad": "软连字符",
    "\u200b": "零宽空格",
    "\ufeff": "BOM",
}
SKIP_DIRS = {
    ".git", "node_modules", "build", "dist", ".hvigor", "oh_modules",
    "upstream", "third_party", "qa_tmp", "openspec",
}
EXTS = (".md", ".ets", ".ts", ".js", ".sh", ".py", ".json", ".json5", ".cmake", ".txt")


def main() -> int:
    if len(sys.argv) != 2:
        print("用法: check-invisibles.py <repo-root>")
        return 2
    root = sys.argv[1]
    hits = []
    for dirpath, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        for fn in files:
            if not fn.endswith(EXTS):
                continue
            path = os.path.join(dirpath, fn)
            try:
                text = io.open(path, encoding="utf-8").read()
            except (OSError, UnicodeDecodeError):
                continue
            for ch, name in BAD.items():
                n = text.count(ch)
                if n:
                    hits.append((os.path.relpath(path, root), name, n))

    if not hits:
        print("       没有不可见字符")
        return 0
    for path, name, n in hits:
        print("       %s: %s x%d" % (path, name, n))
    print("       共 %d 个文件含不可见字符" % len(hits))
    return 1


if __name__ == "__main__":
    sys.exit(main())

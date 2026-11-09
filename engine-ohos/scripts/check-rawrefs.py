"""校验 .ets 里 $rawfile(...) 引用在 HAP 里真实存在（含模板串）。

v0.8.1 事故：UI 按 id 拼路径，缺一张图就是运行期空白卡，编译/签名都不报错。
- 静态字面量：必须精确存在。
- 模板串（`${...}`）：按通配匹配，至少命中 1 个文件。

用法：python check-rawrefs.py <repo-root> <hap>
退出码：0 全部满足；1 有无匹配的引用。
"""
import os
import re
import sys
import zipfile

# 单引号、双引号、反引号都收
REF = re.compile(r"\$rawfile\(\s*(['\"`])(.+?)\1")


def template_pattern(ref: str):
    """把 `a/${x}/b.png` 转成 ^a/.*/b\.png$。"""
    head, *rest = ref.split("${")
    pattern = re.escape(head)
    for chunk in rest:
        tail = chunk.split("}", 1)[1] if "}" in chunk else ""
        pattern += ".*" + re.escape(tail)
    return re.compile("^" + pattern + "$")


def main() -> int:
    if len(sys.argv) != 3:
        print("用法: check-rawrefs.py <repo-root> <hap>")
        return 2
    root, hap = sys.argv[1], sys.argv[2]
    src_dir = os.path.join(root, "app/entry/src/main/ets")

    refs = {}
    for dirpath, _dirs, files in os.walk(src_dir):
        for fn in files:
            if not fn.endswith(".ets"):
                continue
            try:
                text = open(os.path.join(dirpath, fn), encoding="utf-8").read()
            except OSError:
                continue
            for _quote, ref in REF.findall(text):
                refs.setdefault(ref, set()).add(fn)

    if not refs:
        print("       没有 $rawfile 引用")
        return 0

    with zipfile.ZipFile(hap) as z:
        packed = [
            n.split("resources/rawfile/", 1)[1]
            for n in z.namelist()
            if "resources/rawfile/" in n
        ]
    packed_set = set(packed)

    missing = {}
    for ref, files in refs.items():
        if "${" in ref:
            hits = sum(1 for n in packed if template_pattern(ref).match(n))
            print("       %-42s 模板命中 %d 个" % (ref, hits))
            if hits == 0:
                missing[ref] = sorted(files)
        elif ref not in packed_set:
            missing[ref] = sorted(files)

    print("       $rawfile 引用 %d 个（含模板），无匹配 %d 个" % (len(refs), len(missing)))
    for ref, files in list(missing.items())[:8]:
        print("       缺 %s（引用自 %s）" % (ref, ", ".join(files)))
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())

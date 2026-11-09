"""校验 HAP 里的材料封面图是否齐全（v0.8.1 起 UI 按 id 拼路径，缺一张就是空白卡）。

用法：python check-covers.py <repo-root> <hap>
退出码：0 齐全；1 有缺失。
"""
import os
import sys
import zipfile


def main() -> int:
    if len(sys.argv) != 3:
        print("用法: check-covers.py <repo-root> <hap>")
        return 2
    root, hap = sys.argv[1], sys.argv[2]
    mat = os.path.join(root, "app/entry/src/main/ets/model/materials.ets")
    try:
        src = open(mat, encoding="utf-8").read()
    except OSError as exc:
        print("       读不到 materials.ets:", exc)
        return 1

    # 不按字段顺序拼正则：相纸条目的 kindLabel 有的在下一行。
    # 按 `id: '` 切块，块里出现 `iso:` 的是胶片，否则是相纸（相纸用 lutMs/process）。
    films, papers = [], []
    for chunk in src.split("id: '")[1:]:
        fid = chunk.split("'", 1)[0]
        if not fid or " " in fid:
            continue
        (films if "iso:" in chunk[:400] else papers).append(fid)
    if not films or not papers:
        print("       materials.ets 解析失败：胶片", len(films), "相纸", len(papers))
        return 1

    with zipfile.ZipFile(hap) as z:
        names = {
            n.rsplit("/", 1)[-1]
            for n in z.namelist()
            if "rawfile/spk/covers/" in n
        }

    miss_f = [f for f in films if "film_%s.png" % f not in names]
    miss_p = [p for p in papers if "paper_%s.png" % p not in names]
    frames = [n for n in names if n.startswith("frame_")]
    # profile 完整性：materials.ets 的片基 id 必须等于 rawfile/spk/profiles/<id>.json
    with zipfile.ZipFile(hap) as z:
        profiles = {
            n.rsplit("/", 1)[-1][:-5]
            for n in z.namelist()
            if "rawfile/spk/profiles/" in n and n.endswith(".json")
        }
    stray = [
        n
        for n in names
        if n.startswith("film_")
        and n[5:-4] not in films
    ]

    print(
        "       covers: 胶片 %d/%d · 相纸 %d/%d · 相框 %d"
        % (len(films) - len(miss_f), len(films), len(papers) - len(miss_p), len(papers), len(frames))
    )
    if miss_f or miss_p:
        print("       缺图:", miss_f[:5], miss_p[:5])
        return 1
    if len(frames) != 10:
        print("       相框图应为 10 张，实际", len(frames))
        return 1
    if stray:
        print("       多余胶片图（id 不在 materials.ets 里）:", stray[:5])
        return 1

    # v0.47: `none` is a pseudo-film (engine bypass), not a profile.
    miss_prof = [f for f in films if f != "none" and f not in profiles]
    print("       profiles: 胶片 %d/%d 有对应 json" % (len(films) - len(miss_prof), len(films)))
    if miss_prof:
        print("       缺 profile:", miss_prof[:8])
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

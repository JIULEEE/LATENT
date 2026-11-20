#!/usr/bin/env bash
# 构建互斥：等所有 hvigor / build-hap / build-app-release 进程结束再返回。
#
# 为什么单独成脚本（2026-11-19 实锤）：把这条 while 直接写进名字或命令行含
# `build-hap` 的脚本里时，`ps -ef` 会列出**调用方自己**（脚本名/命令行命中关键字），
# `grep -v grep` 挡不住 → 永久自锁，实测空等 30 分钟。
# 两条保护：
#   1. 关键字用 `[h]vigor` / `[b]uild-hap` 括号写法，检查器自身的命令行不再自匹配；
#   2. 本脚本名不含被匹配的关键字（`wait-no-build.sh`），从任何脚本调用都安全。
# 另外仍排除自身与整条祖先链，防止上层 shell 的命令行里恰好写了关键字。
#
# 用法：bash engine-ohos/scripts/wait-no-build.sh
set -u

me=$$
snapshot="$(ps -ef)"

# 自下而上收集祖先链（MINGW 的 ps 不支持 -o，只能解析 ps -ef 的第 2/3 列）。
chain="$me"
p="$me"
while :; do
  pp="$(printf '%s\n' "$snapshot" | awk -v p="$p" '$2 == p { print $3; exit }')"
  [ -z "$pp" ] && break
  [ "$pp" -le 1 ] 2>/dev/null && break
  chain="$chain $pp"
  p="$pp"
done

others() {
  printf '%s\n' "$snapshot" |
    awk -v e="$chain" 'BEGIN { n = split(e, a, " "); for (i = 1; i <= n; i++) skip[a[i]] = 1 }
                      !($2 in skip)'
}

while others | grep -E "[h]vigor|[b]uild-hap|[b]uild-app-release" >/dev/null; do
  sleep 20
done

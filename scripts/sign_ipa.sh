#!/usr/bin/env bash
# 在手机上给未签名 ipa 重签（proot Ubuntu / Termux 都能跑，靠 zsign）。
# 用法: ./scripts/sign_ipa.sh Oolong-unsigned.ipa cert.p12 密码 app.mobileprovision [新BundleID] [新显示名]
# 密码可以省略、改用环境变量：P12_PASSWORD=xxx ./scripts/sign_ipa.sh ...
# 命令行上的参数会出现在 ps 和历史里，共享机器上优先用环境变量。
set -euo pipefail

IPA=${1:?用法: ./scripts/sign_ipa.sh app.ipa cert.p12 密码 app.mobileprovision [新BundleID] [新显示名]}
P12=${2:?缺 p12 证书}
# The password in the clear also sits in the shell history and in `ps`; the environment
# variable keeps it out of the argument list.
PASS=${3:-${P12_PASSWORD:-}}
PROV=${4:?缺 mobileprovision}
NEWID=${5:-oolong.client}
NEWNAME=${6:-乌龙}

ZSIGN=${ZSIGN:-zsign}
command -v "$ZSIGN" >/dev/null 2>&1 || { echo "[!] 先装 zsign"; exit 1; }
for f in "$IPA" "$P12" "$PROV"; do
  [ -f "$f" ] || { echo "[!] 文件缺失: $f"; exit 1; }
done

OUT="${IPA%.ipa}-signed.ipa"
"$ZSIGN" -k "$P12" -p "$PASS" -m "$PROV" -b "$NEWID" -n "$NEWNAME" -z 9 -o "$OUT" "$IPA"
echo "[+] $OUT"
echo "[i] 用 TrollStore 或已信任证书的 iPhone 安装这个文件"

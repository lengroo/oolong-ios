#!/usr/bin/env bash
# 在手机上给未签名 ipa 重签（proot Ubuntu / Termux 都能跑，靠 zsign）。
# 用法: ./scripts/sign_ipa.sh Oolong-unsigned.ipa cert.p12 密码 app.mobileprovision [新BundleID] [新显示名]
set -euo pipefail

IPA=${1:?用法: ./scripts/sign_ipa.sh app.ipa cert.p12 密码 app.mobileprovision [新BundleID] [新显示名]}
P12=${2:?缺 p12 证书}
PASS=${3:-}
PROV=${4:?缺 mobileprovision}
NEWID=${5:-oolong.client}
NEWNAME=${6:-Oolong}

ZSIGN=${ZSIGN:-zsign}
command -v "$ZSIGN" >/dev/null 2>&1 || { echo "[!] 先装 zsign"; exit 1; }
for f in "$IPA" "$P12" "$PROV"; do
  [ -f "$f" ] || { echo "[!] 文件缺失: $f"; exit 1; }
done

OUT="${IPA%.ipa}-signed.ipa"
"$ZSIGN" -k "$P12" -p "$PASS" -m "$PROV" -b "$NEWID" -n "$NEWNAME" -z 9 -o "$OUT" "$IPA"
echo "[+] $OUT"
echo "[i] 用 TrollStore 或已信任证书的 iPhone 安装这个文件"

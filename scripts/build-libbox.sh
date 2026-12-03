#!/usr/bin/env bash
# Build the sing-box libbox XCFramework for iOS (device arm64) with gomobile.
#
# libbox 是 sing-box 的 iOS 库（experimental/libbox，SagerNet/sing-box），
# 官方 iOS 客户端 SFI（SagerNet/sing-box-for-apple）也是用它：
# gomobile bind 把 Go 代码编成 Libbox.xcframework，Swift 直接 import。
# 我们的 App 在主进程里跑它（CommandServer），不开 TUN、不建扩展。
#
# 版本钉死在 v1.14.7（2026-12-01 发布，go.mod 要求 Go 1.26）。
# 构建要几分钟：CI 里用 actions/cache 按版本缓存整个 XCFramework，
# 只有版本变了才重编。
set -euo pipefail

SING_BOX_VERSION="v1.14.7"
OUT="Libbox.xcframework"

if [ -d "$OUT" ]; then
  echo "Libbox.xcframework already present, skipping."
  exit 0
fi

# gomobile init 需要 Android SDK（就算只编 iOS 也会检查）；
# runner 上一般已经装好了，指给它，省得它再下载。
if [ -z "${ANDROID_HOME:-}" ] && [ -d /usr/local/lib/android/sdk ]; then
  export ANDROID_HOME=/usr/local/lib/android/sdk
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git clone --depth 1 --branch "$SING_BOX_VERSION" \
  https://github.com/SagerNet/sing-box.git "$WORK/sing-box"

export PATH="$PATH:$(go env GOPATH)/bin"
go install golang.org/x/mobile/cmd/gomobile@latest
gomobile init

cd "$WORK/sing-box"
# Reality 补丁（v0.3.11，patches/reality-xray.patch）：
# sing-box 上游把 Reality 客户端的版本号写死 1.8.2，新版 Xray
# 服务器（minClientVer，默认 26.3.27）会把低于下限的客户端当成
# 普通访客转发到伪装站，VLESS 全超时（2026-12-03 真机）。
# 补丁改两处：会话 ID 版本改报 Hiddify 同款 26.10.17；
# 认证密钥在普通 Ecdhe 为空时用混合 share 里的 MlkemEcdhe 兜底
# （Tunl 的 reality-xray.patch 同款思路，按 1.14.7 的文件重写——
# Tunl 原补丁是针对带 ML-KEM 过滤的老版本写的，套不上 1.14.7）。
# 补丁文件跟着仓库走（patches/），这里用绝对路径引用；
# 贴不上就直接失败（set -e），别带着没打补丁的库往下编。
git apply "$OLDPWD/patches/reality-xray.patch"
echo "Applied patches/reality-xray.patch"
# Go 1.26 的 gomobile 要求目标模块自己把 x/mobile 记成工具依赖，
# 不然 bind 报错 “not in the module dependency graph”。
# （只改临时克隆里的 go.mod，不动原仓库。）
go get -tool golang.org/x/mobile/cmd/gobind
# -target=ios/arm64：只要真机片（IPA 只装真机，模拟器片不要）。
# tags 瘦身（2026-12-03）：上一版编全了，IPA 18.7 MB、装完 55 MB，
# 用户嫌大。其实我们只用 VMess / VLESS / Trojan / SS（TCP/WS/gRPC），
# 用不上这些：gVisor（TUN，我们没隧道）、QUIC（Hysteria/TUIC 才用，
# 以后加协议时再加回来）、WireGuard（WireGuard 出站，现在没有）、
# ACME（对外提供 TLS 服务，我们没有）。只留 uTLS（TLS 指纹，
# Reality 以后要用）和 Clash API（以后做流量统计）。
# -ldflags "-s -w"：去掉 Go 的符号表和调试信息，包再小一圈。
gomobile bind -target=ios/arm64 \
  -ldflags "-s -w" \
  -tags 'with_utls,with_clash_api' \
  -o "$OLDPWD/$OUT" ./experimental/libbox

echo "Built $OUT"
ls -la "$OLDPWD/$OUT"

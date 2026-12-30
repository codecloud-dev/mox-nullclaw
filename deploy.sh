#!/usr/bin/env bash
# 安装并启用 NullClaw：第三方极限轻量 OpenClaw 兼容实现。
# 用法：./deploy.sh [本地已校验的 nullclaw 二进制路径]
set -euo pipefail

VERSION="2026.5.29"
EXPECT_SHA="966c524d3816531371e8657ffc84c40f47d94db89f6c70e816adce983e6d1f0a"
ASSET="nullclaw-linux-x86_64.bin"
UPSTREAM="https://github.com/nullclaw/nullclaw/releases/download/v${VERSION}/${ASSET}"
MIRROR="https://gh-proxy.com/${UPSTREAM}"
ROOT="/opt/mox-nullclaw"
USER_NAME="moxclaw"
SVC="mox-nullclaw"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

log() { printf '[mox-nullclaw] %s\n' "$*"; }
die() { printf '[mox-nullclaw] ERROR: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "请以 root 运行部署脚本"
mkdir -p "$ROOT/bin" "$ROOT/.nullclaw/workspace" "$ROOT/workspace"

BIN_SRC="${1:-}"
TMP_BIN="$(mktemp)"
if [ -n "$BIN_SRC" ]; then
  log "使用本地二进制：$BIN_SRC"
  cp -f "$BIN_SRC" "$TMP_BIN"
else
  log "下载官方预编译静态二进制（$VERSION）"
  if ! curl -fsSL --retry 3 --retry-delay 2 --max-time 180 "$UPSTREAM" -o "$TMP_BIN"; then
    log "直连超时，切换镜像重试"
    curl -fsSL --retry 3 --retry-delay 2 --max-time 180 "$MIRROR" -o "$TMP_BIN"
  fi
fi

GOT_SHA="$(sha256sum "$TMP_BIN" | awk '{print $1}')"
[ "$GOT_SHA" = "$EXPECT_SHA" ] || die "SHA256 不匹配：期望 $EXPECT_SHA，实际 $GOT_SHA"
install -m 0755 "$TMP_BIN" "$ROOT/bin/nullclaw"
rm -f "$TMP_BIN"
log "二进制校验通过：$("$ROOT/bin/nullclaw" --version)"

install -m 0644 "$HERE/config.json" "$ROOT/.nullclaw/config.json"
if ! id -u "$USER_NAME" >/dev/null 2>&1; then
  useradd --system --no-create-home --shell /usr/sbin/nologin "$USER_NAME"
fi
chown -R "$USER_NAME:$USER_NAME" "$ROOT"

cat >"/etc/systemd/system/${SVC}.service" <<EOF
[Unit]
Description=NullClaw lightweight AI assistant gateway
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${USER_NAME}
WorkingDirectory=${ROOT}
Environment=HOME=${ROOT}
ExecStart=${ROOT}/bin/nullclaw gateway
Restart=on-failure
RestartSec=3
TimeoutStartSec=30
MemoryMax=128M
CPUQuota=50%
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=${ROOT}

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now "$SVC"
log "服务已启动，等待健康自检"
OK=0
for _ in $(seq 1 20); do
  if curl -fsS --max-time 2 http://127.0.0.1:3000/health | grep -q '"ok"'; then OK=1; break; fi
  sleep 0.5
done
[ "$OK" -eq 1 ] || die "健康检查未通过，请查看：journalctl -u $SVC -n 50"

PID="$(systemctl show -p MainPID --value "$SVC")"
RSS_KB="$(ps -o rss= -p "$PID" | tr -d ' ')"
log "健康检查通过：PID=$PID RSS=${RSS_KB}KB"
log "常用命令："
log "  sudo -u $USER_NAME HOME=$ROOT $ROOT/bin/nullclaw doctor"
log "  sudo -u $USER_NAME HOME=$ROOT $ROOT/bin/nullclaw agent -m '检查服务器负载'"
log "  journalctl -u $SVC -f"

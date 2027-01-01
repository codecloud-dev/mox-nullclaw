#!/usr/bin/env bash
# 将 QQ 官方机器人凭证写入 NullClaw 私有配置并启用 WebSocket 出站长连。
# 凭证只从环境变量读取，不写入仓库、命令行参数或日志。
set -euo pipefail

: "${QQ_APP_ID:?需要设置 QQ_APP_ID}"
: "${QQ_APP_SECRET:?需要设置 QQ_APP_SECRET}"

CONFIG="${NULLCLAW_CONFIG:-/opt/mox-nullclaw/.nullclaw/config.json}"
SERVICE="${NULLCLAW_SERVICE:-mox-nullclaw}"
OWNER="${NULLCLAW_OWNER:-moxclaw}"

[ -f "$CONFIG" ] || { echo "找不到配置文件: $CONFIG" >&2; exit 1; }

cp -a "$CONFIG" "$CONFIG.bak.qq-$(date +%Y%m%d%H%M%S)"

QQ_APP_ID="$QQ_APP_ID" QQ_APP_SECRET="$QQ_APP_SECRET" CONFIG="$CONFIG" python3 - <<'PY'
import json, os
p = os.environ["CONFIG"]
with open(p, "r", encoding="utf-8") as f:
    cfg = json.load(f)
cfg.setdefault("channels", {})
cfg["channels"]["qq"] = {
    "account_id": "default",
    "app_id": os.environ["QQ_APP_ID"],
    "app_secret": os.environ["QQ_APP_SECRET"],
    "sandbox": False,
    "receive_mode": "websocket",
    "group_policy": "allow",
    "allowed_groups": [],
    "allow_from": ["*"],
}
with open(p, "w", encoding="utf-8") as f:
    json.dump(cfg, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY

chown "$OWNER:$OWNER" "$CONFIG"
chmod 600 "$CONFIG"
systemctl restart "$SERVICE"
systemctl is-active "$SERVICE"
echo "QQ 通道已写入并重启（app_id=$QQ_APP_ID，密钥未回显）"

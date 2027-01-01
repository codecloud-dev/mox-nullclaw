#!/usr/bin/env bash
# 为本地 0.5B 模型启用/停用 QQ 通道提示词快速适配层。
# 用法: sudo bash deploy-qq-fastpath.sh [enable|disable]
set -euo pipefail

MODE="${1:-enable}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AI_UNIT="/etc/systemd/system/mox-ai.service"

case "$MODE" in
  enable)
    install -m 755 "$ROOT/fastpath_proxy.py" /opt/mox-nullclaw/fastpath_proxy.py
    install -m 644 "$ROOT/mox-qq-fastpath.service" /etc/systemd/system/mox-qq-fastpath.service
    sed -i 's|OLLAMA_HOST=127.0.0.1:11434|OLLAMA_HOST=127.0.0.1:11436|' "$AI_UNIT"
    systemctl daemon-reload
    systemctl restart mox-ai.service
    systemctl enable --now mox-qq-fastpath.service
    ;;
  disable)
    systemctl disable --now mox-qq-fastpath.service
    sed -i 's|OLLAMA_HOST=127.0.0.1:11436|OLLAMA_HOST=127.0.0.1:11434|' "$AI_UNIT"
    systemctl daemon-reload
    systemctl restart mox-ai.service
    ;;
  *)
    echo "用法: $0 [enable|disable]" >&2
    exit 2
    ;;
esac

systemctl is-active mox-ai.service
echo "fastpath=$MODE"

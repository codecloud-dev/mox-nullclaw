#!/usr/bin/env bash
# NullClaw 真跑验收：体积、校验和、子命令、agent 链路、gateway 常驻 RSS。
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="${HERE}/bin/nullclaw"
CFG="${HERE}/config.json"
EXPECT_SHA="966c524d3816531371e8657ffc84c40f47d94db89f6c70e816adce983e6d1f0a"
TEST_HOME="$(mktemp -d)"
PORT=31899
PASS=0
FAIL=0
GATEWAY_PID=""

cleanup() {
  if [ -n "$GATEWAY_PID" ]; then kill "$GATEWAY_PID" 2>/dev/null || true; wait "$GATEWAY_PID" 2>/dev/null || true; fi
  rm -rf "$TEST_HOME"
}
trap cleanup EXIT

check() {
  local name="$1" ok="$2" detail="${3:-}"
  if [ "$ok" -eq 1 ]; then printf 'PASS  %s %s\n' "$name" "$detail"; PASS=$((PASS + 1));
  else printf 'FAIL  %s %s\n' "$name" "$detail"; FAIL=$((FAIL + 1)); fi
}

export HOME="$TEST_HOME"
mkdir -p "$HOME/.nullclaw/workspace"
cp "$CFG" "$HOME/.nullclaw/config.json"

BYTES="$(stat -c %s "$BIN")"
SHA="$(sha256sum "$BIN" | awk '{print $1}')"
check "二进制大小 <= 8MB" "$([ "$BYTES" -le 8388608 ] && echo 1 || echo 0)" "${BYTES}B"
check "官方 SHA256 一致" "$([ "$SHA" = "$EXPECT_SHA" ] && echo 1 || echo 0)" "$SHA"

vout=$("$BIN" --version 2>&1); rc=$?
check "--version 退出 0" "$([ "$rc" -eq 0 ] && echo 1 || echo 0)" "$vout"

cout=$("$BIN" capabilities --json 2>&1); rc=$?
CHANNELS="$(printf '%s' "$cout" | grep -c '"enabled_in_build": true' || true)"
check "capabilities 返回内置能力" "$([ "$rc" -eq 0 ] && [ "$CHANNELS" -ge 30 ] && echo 1 || echo 0)" "entries=$CHANNELS"

tout=$(/usr/bin/time -f 'ELAPSED=%e MAX_RSS_KB=%M' "$BIN" config validate 2>&1); rc=$?
check "config validate 通过" "$([ "$rc" -eq 0 ] && echo 1 || echo 0)" "$(printf '%s' "$tout" | tail -2 | tr '\n' ' ')"

for cmd in "channel list" "skills list" "memory stats" "cron list" "models list"; do
  out=$(bash -c "$BIN $cmd" 2>&1); rc=$?
  check "子命令 $cmd" "$([ "$rc" -eq 0 ] && echo 1 || echo 0)"
done

mout=$(bash -c "$BIN models list" 2>&1)
check "默认模型 mox-qwen05" "$(printf '%s' "$mout" | grep -q 'mox-qwen05' && echo 1 || echo 0)"

if curl -fsS --max-time 2 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
  aout=$(/usr/bin/time -f 'ELAPSED=%e MAX_RSS_KB=%M' "$BIN" agent -m "ping" 2>&1); rc=$?
  check "agent 真实推理链路" "$([ "$rc" -eq 0 ] && [ -n "$(printf '%s' "$aout" | grep -v 'ELAPSED=\|info(memory)' | tr -d '[:space:]')" ] && echo 1 || echo 0)" "$(printf '%s' "$aout" | tail -2 | tr '\n' ' ')"
else
  printf 'SKIP  agent 真实推理链路（127.0.0.1:11434 未就绪）\n'
fi

"$BIN" gateway --port "$PORT" >/dev/null 2>&1 &
GATEWAY_PID=$!
HOK=0
for _ in $(seq 1 30); do
  if curl -fsS --max-time 1 "http://127.0.0.1:${PORT}/health" | grep -q '"ok"'; then HOK=1; break; fi
  sleep 0.2
done
check "gateway /health 200" "$HOK"
RSS="$(ps -o rss= -p "$GATEWAY_PID" | tr -d ' ')"
check "gateway 常驻 RSS <= 64MB" "$([ -n "$RSS" ] && [ "$RSS" -le 65536 ] && echo 1 || echo 0)" "${RSS}KB"

dout=$(/usr/bin/time -f 'ELAPSED=%e MAX_RSS_KB=%M' "$BIN" doctor 2>&1); rc=$?
DERR="$(printf '%s' "$dout" | grep -c '\[ERR\]' || true)"
check "doctor 无错误项" "$([ "$rc" -eq 0 ] && [ "$DERR" -eq 0 ] && echo 1 || echo 0)" "ERR=$DERR"

printf 'PASS=%s FAIL=%s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]

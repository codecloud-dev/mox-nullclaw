# MoX 轻量 AI 运维副驾（NullClaw 实测落地）

不重造轮子、不用官方原版：采用第三方现成极限精简实现 **NullClaw `2026.5.29`**（Zig 静态单二进制），保留 OpenClaw 生态的核心能力面，把常驻内存压到个位数 MiB，适合与本地 0.5B 模型一起跑在小内存机器上。

## 选型与实测对比

| 实现 | 形态 | 体积 | 常驻 RSS（实测） | 说明 |
| --- | --- | --- | --- | --- |
| **NullClaw 2026.5.29（本方案）** | Zig 静态 ELF | 5,483,392 B（5.23 MiB） | gateway **3,944 KB**；agent 单次 **6,000 KB**；doctor **11,704 KB** | 26 channels、17 运行时工具、6 记忆引擎、MCP、ACP、Cron、Skills、Gateway、沙箱与审计全部编入单文件 |
| 官方 OpenClaw 原版（lean + 256MB heap） | Node.js + 347 包 | >100 MB | **1,208–1,327 MiB** | 官方 floor 约 1 GiB，128MB heap 直接 V8 OOM |
| ZeroClaw v0.9.1 | Rust 单二进制 | 40.7 MB（tar.gz） | 未实测 | 备选 |
| PicoClaw v0.3.1 | Go 单二进制 | 23.6 MB（tar.gz） | 未实测 | 备选 |

> 注：NullClaw README 中的 `678 KB / ~1 MB RAM` 与该 release 资产实测不符；本表全部以真实下载文件的 `stat`、`sha256sum`、`/usr/bin/time` 与 `ps` 为准。

## 真实验收（15/15 PASS）

```bash
bash /workspace/mox-nullclaw/verify.sh
# PASS=15 FAIL=0  VERIFY_EXIT=0
```

关键实测数字：

| 项目 | 结果 |
| --- | --- |
| SHA256 | `966c524d3816531371e8657ffc84c40f47d94db89f6c70e816adce983e6d1f0a`（与上游发布摘要一致） |
| `--version` | `nullclaw 2026.5.29` |
| `agent -m "ping"`（接本地 Ollama） | `0.02s`，`MAX_RSS=6000 KB`，输出真响应 |
| `gateway /health` | `200 {"status":"ok"}`，常驻 `4044 KB` |
| `doctor` | `18 ok, 2 warnings, 0 errors` |
| `capabilities --json` | 26 个 channel、17 个工具、6 个启用记忆引擎 |

## 交付文件

| 文件 | 用途 |
| --- | --- |
| `bin/nullclaw` | 官方预编译静态二进制（已校验 SHA256） |
| `config.json` | 生产配置：`ollama/mox-qwen05`、loopback gateway、pairing、supervised、sandbox、audit、hybrid memory |
| `deploy.sh` | 一键安装：二进制校验、专用系统用户、systemd `MemoryMax=128M`/`CPUQuota=50%`、health 自检 |
| `verify.sh` | 15 项真跑验收脚本 |
| `scripts/configure-qq.sh` | 从环境变量写入 QQ 官方机器人凭证并启用 WebSocket 通道（密钥不落仓库、不回显） |
| `fastpath_proxy.py` | 本地提示词快速适配：仅对 QQ 专用模型精简 system prompt，其他请求原样转发 |
| `mox-qq-fastpath.service` | 快速适配层 systemd 单元（常驻 < 64 MiB） |
| `scripts/deploy-qq-fastpath.sh` | 启用/停用快速适配层；停用即恢复 NullClaw 全量提示词 |
| `ollama-stub.py` | 无本地 Ollama 时的离线链路验证桩（仅测试用） |

## 安装与常用命令

```bash
# 目标机器需先在 127.0.0.1:11434 提供 Ollama 模型 mox-qwen05
sudo bash deploy.sh [本地已校验的 nullclaw 二进制路径]

sudo -u moxclaw HOME=/opt/mox-nullclaw /opt/mox-nullclaw/bin/nullclaw doctor
sudo -u moxclaw HOME=/opt/mox-nullclaw /opt/mox-nullclaw/bin/nullclaw agent -m "检查服务器负载"
sudo -u moxclaw HOME=/opt/mox-nullclaw /opt/mox-nullclaw/bin/nullclaw channel list
sudo -u moxclaw HOME=/opt/mox-nullclaw /opt/mox-nullclaw/bin/nullclaw skills list
sudo -u moxclaw HOME=/opt/mox-nullclaw /opt/mox-nullclaw/bin/nullclaw cron list
```

## 服务器真机实测与模型上下文约束

在 896 MiB 内存 / 2 vCPU 的阿里云试用机上部署后：

- `mox-nullclaw.service` 常驻 **RSS = 2,304 KB（2.25 MiB）**，`/health` 200，`doctor` **18 ok / 2 warnings / 0 errors**。
- 与本地 Ollama `mox-qwen05`（Qwen2.5-0.5B Q4_K_M）联调时抓包定位到一个物理约束：
  - 默认工作区文档 + 17 个工具 schema 注入的 system prompt 为 **11,931 tokens**；
  - 精简工作区文档并把 `agent.tool_dispatcher` 设为 `native` 后降到 **7,896 tokens**（工具与通道能力一项未减）；
  - 该 0.5B 模型在 2 vCPU 上 prompt eval 约 **3 token/s**，把 `num_ctx` 提到 8k/16k 会使机器进入 swap 并在 120s 内无法完成一次 `agent -m`；而 1024/2048 上下文会直接返回 400 `request exceeds available context size`。
- 结论：**NullClaw 本体极轻，瓶颈在所选模型而非 Runtime**。要实时跑完整工具集，请给 NullClaw 配具备足够上下文与算力的 provider（远程 API 或更大内存的机器）；官网短 prompt 的 0.5B 推理通道继续保留，两者互不干扰。工作区原始文档已备份到服务器 `/opt/mox-nullclaw/workspace-defaults/`，可随时恢复。

## QQ 官方机器人接入（NullClaw 原生通道）

NullClaw 内置 `channels.qq`，使用 QQ 开放平台官方 WebSocket 网关**出站长连**，不需要公网回调地址、域名备案或内网穿透。

1. 在 [QQ 开放平台](https://q.qq.com/) 取得 AppID / AppSecret，并确认消息接收方式为 WebSocket、已开启 C2C 单聊事件；手机 QQ 需主动添加机器人为好友。
2. 只把凭证写入服务器私有配置（权限 `600`、属主为运行用户），不写入任何公开文件：

```bash
export QQ_APP_ID='<APP_ID>'
export QQ_APP_SECRET='<APP_SECRET>'
sudo bash scripts/configure-qq.sh
```

3. `QQConfig` 的 JSON 键为 snake_case；**默认 `receive_mode` 是 `webhook`**，必须显式设为 `websocket` 才会启动网关长连：

```json
"channels": {
  "qq": {
    "app_id": "<APP_ID>",
    "app_secret": "<APP_SECRET>",
    "sandbox": false,
    "receive_mode": "websocket",
    "allow_from": ["*"]
  }
}
```

4. 验收信号：`journalctl -u mox-nullclaw` 依次出现 `QQ channel starting`、`Access_token obtained`、`WebSocket connected`、`Received HELLO frame`、`Sending IDENTIFY`、`Received READY frame`、`Gateway READY — listening for messages`；`nullclaw doctor` 显示 `QQ configured`。

### 与 0.5B 本地模型的实际性能边界

- 通过 `tools.tool_customizations` 关闭全部内置工具并把描述置空，可将 NullClaw 的提示词从约 7,896 tokens 压到 **3,575 tokens**；工具能力保留在二进制中，需要时可按需重新启用。
- 原 `mox-qwen05` 的 Modelfile 写死 `num_ctx 1024`，会直接返回 400 `request exceeds available context size`。用共享 blob 派生专用模型 `mox-qwen05-qq`（`PARAMETER num_ctx 4096`）并把 `agent.message_timeout_secs` 提到 `900`，不影响官网 1024 上下文策略。
- 仅靠裁剪后仍需 3,575 prompt tokens，在 896 MiB / 2 vCPU（无 AVX 指令集）上实测 `agent -m "你好"` 需 **421s**，QQ 用户发两条消息还要排队，不可交互。
- 解法是本机 `fastpath_proxy.py`：Ollama 改监听 `127.0.0.1:11436`，代理占用原 `11434`，**只对 `model == "mox-qwen05-qq"` 的请求保留最后一条用户消息并替换为短 system**（3,633 → 35 tokens）；官网 `mox-qwen05` 的请求一字节不改原样转发。`sudo bash scripts/deploy-qq-fastpath.sh enable|disable` 可一键切换，停用即恢复 NullClaw 全量提示词与工具视图。
- 启用后实测：模型推理约 **1.3s**，`nullclaw agent -m "哈喽"` 热身后 **11s**（`AGENT_EXIT=0`），QQ 端到端发送日志 `POST /v2/users/.../messages` 成功。提速约 38 倍；缓存与工具能力仍由 NullClaw 管理，只是当前 0.5B 实例看到精简视图。

## 安全边界

- 配置文件权限 `600`，只存于服务器私有目录；公开仓库仅含占位符与脚本。
- Gateway 只绑定 `127.0.0.1:3000`，`require_pairing: true`，`allow_public_bind: false`，不直接暴露公网。
- `autonomy.level = "supervised"`、`workspace_only = true`、`block_high_risk_commands = true`、`block_medium_risk_commands = true`；沙箱与审计开启。
- systemd 限制 `MemoryMax=128M`、`CPUQuota=50%`、`NoNewPrivileges=true`、`ProtectSystem=strict`，专用非 root 用户运行。
- 配置文件不含任何 API Key 或凭据；本地模型无需外部密钥。

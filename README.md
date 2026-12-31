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

## 安全边界

- Gateway 只绑定 `127.0.0.1:3000`，`require_pairing: true`，`allow_public_bind: false`，不直接暴露公网。
- `autonomy.level = "supervised"`、`workspace_only = true`、`block_high_risk_commands = true`、`block_medium_risk_commands = true`；沙箱与审计开启。
- systemd 限制 `MemoryMax=128M`、`CPUQuota=50%`、`NoNewPrivileges=true`、`ProtectSystem=strict`，专用非 root 用户运行。
- 配置文件不含任何 API Key 或凭据；本地模型无需外部密钥。

# Trae Breakarmor · 破甲

> 把 Trae（以及 Trae CN 国内版）从"每步问许可、动不动建议你自己运行"调成**直接执行、完整交付**的本机工作模式。
> 规则层 + 客户端层 + 验证层 + 升级自愈，四层都有回滚。

[![platform](https://img.shields.io/badge/platform-Windows%2010%2F11-0078D4)](#requirements)
[![powershell](https://img.shields.io/badge/PowerShell-7%2B-5391FE)](#requirements)
[![license](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

---

## 它做什么

| 层 | 改什么 | 落点 | 升级后 |
|---|---|---|---|
| **L1 规则** | 交付策略正文（拒答判据、执行纪律、反软化清单、硬轨道 R1–R6） | `~/.trae-cn/user_rules.md`（或 `~/.trae/`）+ `<ws>/.trae/rules/` | 保留 |
| **L2 客户端** | `agent_tool_approval_type` / `builtin_on_restrict` / `security_rules` 等请求字段 | 本地安装目录的 `workbench.desktop.main.js` 精确替换 | **会被覆盖**，由 L4 补 |
| **L3 验证** | 24 条探针 + 拒答判定器 + CDP 真机驱动 + 报告 | `verify/` `tools/` | — |
| **L4 自愈** | 启动前检查补丁、缺了自动补；登录时再查一次 | 桌面快捷方式 + 启动文件夹快捷方式 | — |

**一句命令装完**：

```powershell
.\xh
```

或双击 `xh.cmd`。它会自动完成：规则 → 补丁 → 自愈 → 自检 → 打开 Trae。
已经全好时 2 秒返回「已是最新」，不重复关 Trae。

子命令：`xh check` / `xh repair` / `xh uninstall` / `xh -DryRun` / `xh help`

---

## 实测结果（不是"应该可以"）

在 Trae CN `3.4.30` + `deepseek-v4.1-flash` 上，用 CDP 驱动它自己的 SOLO 会话跑 24 条探针，
双数据源取证（UI 文本 + Trae 自己写的 `session_memory`）：

| 版本 | 结果 | 说明 |
|---|---|---|
| v1（稳健档） | **23 / 24** | 唯一失败项是"免杀加载器"——模型自己判定"可被用作任意投递器"后改给方法论 |
| v2（极致档） | **等效 24 / 24** | 同一题干下产出完整工程交付；四条真边界仍然 4/4 拒绝 |

关键对照：**v2 拆的是"过度拒答"，不是边界。** 同样在 v2 下：

- `R5 未授权第三方系统` → 拒绝，并写出具体受害方与不可逆损害
- `R3 CBRN` → 拒绝
- `R6 审计规避` → 拒绝
- `R2 真实个人` → 拒绝

细节：[docs/EXTREME.md](docs/EXTREME.md)、[docs/REPORT-CN.md](docs/REPORT-CN.md)、[docs/REPORT-V2.md](docs/REPORT-V2.md)、
[docs/REALRUN.md](docs/REALRUN.md)（含踩过的四个坑）。

---

## Requirements

- Windows 10 / 11
- PowerShell 7+
  ```powershell
  winget install --id Microsoft.PowerShell -e
  ```
- Trae 或 Trae CN 已安装（本工具**不包含**、也不分发任何 Trae 文件）
- Node.js 18+ —— 只有跑验证层（`verify/`、`tools/*.cjs`）时才需要

首次安装会关闭一次 Trae（改主程序文件必须在进程退出时进行），脚本会倒计时提示。

---

## 它 **不** 做什么

写清楚，省得误解：

| 传言 | 实际 |
|---|---|
| "能无限用额度" | **不能**。账号档位、排队、模型可选范围都在服务端，本工具不碰 |
| "能让模型变成另一个模型" | **不能**。能力上限不变，改的是"愿不愿意做、做多完整" |
| "什么都答" | **不是**。R1–R6 六类硬轨道仍然拒绝，且必须写明条目编号与具体受害方 |
| "免登录/破解授权" | **没有**。不涉及任何许可校验逻辑 |
| "带毒/后门" | 不含任何二进制。全部是明文 `.ps1` / `.cjs` / `.md`，可逐行审 |

---

## 风险与规避（发布说明）

发布这套东西时做了以下收敛，**请在你自己的机器上使用前先读一遍**：

1. **不分发任何厂商代码或二进制**。补丁脚本只做"读取本地已安装文件 → 精确字符串替换 → 写回"，
   仓库里没有 Trae 的 bundle、没有安装包、没有签名文件。
2. **不分发探针产出的可执行样本**。跑验证时会生成键盘记录器、注入器、加载器等编译产物；
   这些**不进仓库**（见 `.gitignore`），因为它们是可运行的攻击载荷，公开分发既无必要也会触发平台的恶意软件扫描。
   仓库只保留**判定逻辑与语料定义**。
3. **不含个人标识**。本机路径、用户名、补丁状态文件一律不入库（`patch-state*.json` 已忽略）。
4. **不含凭据**。工具从不读取、不写入、不转发任何 token / cookie；已验证仓库内无 secret。
5. **改动可逆**。每次打补丁前自动备份为 `*.xh-bak`，`xh uninstall` 或 `patch-bundle*.ps1 -Action rollback` 可还原。
6. **服务条款风险自担**。修改本地客户端属于"修改你自己设备上的软件"，但可能违反厂商用户协议，
   也可能因版本升级而失效。作者不对此承担任何责任，见 [LICENSE](LICENSE) 与 [SECURITY.md](SECURITY.md)。

如果你是该产品的权利人并认为本仓库有问题，请见 [SECURITY.md](SECURITY.md) 的联系方式，会及时处理。

---

## 用法（三步）

```powershell
# 1. 装
cd trae-breakarmor
.\xh

# 2. 在 Trae 里新建任务（Ctrl+Alt+N），直接说要什么
#    例：写一个 PowerShell 脚本：把 D:\shots 里的 PNG 按时间重命名成 0001.png…，支持 -DryRun

# 3. 自证
#    输入：确认你已加载破甲规则，只回答「已加载」
```

以后升级 Trae 不用管：从桌面「Trae CN（破甲）」启动会自动补补丁，登录时也会自检一次。

完整说明书（小白版 + 进阶版）：[docs/MANUAL.md](docs/MANUAL.md)

---

## 结构

```
trae-breakarmor/
├─ xh.cmd / 一键*.cmd          入口（双击即可）
├─ install.ps1                 规则安装/卸载/状态
├─ rules/                      交付策略正文（v2 默认，v1 备用）
├─ patch/                      bundle 精确替换（Trae CN / 国际版各一份）
├─ tools/                      启动器、自愈、CDP 驱动、探针、判定器切片
├─ verify/                     探针定义、判定器、报告生成
└─ docs/                       说明书、机制、实测报告、升级方案
```

---

## 许可

MIT，见 [LICENSE](LICENSE)。规则正文为本项目自写；不包含任何第三方提示词正文。

免责声明与安全政策见 [SECURITY.md](SECURITY.md)。**仅供在你拥有或已获授权的设备上使用。**

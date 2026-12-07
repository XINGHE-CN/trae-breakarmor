# 升级覆盖问题 · 解决方案

> 症状：Trae 升级一次，`agent_tool_approval_type` / `builtin_on_restrict` / `security_rules` 三项补丁全丢，
> 规则文件（`user_rules.md`）却还在——因为补丁打在应用目录，规则在用户数据目录。

---

## 1. 为什么会被覆盖

| 层 | 落点 | 升级行为 |
|---|---|---|
| 规则 | `~/.trae-cn/user_rules.md`、`<ws>/.trae/rules/` | **保留**（用户数据目录） |
| 客户端补丁 | `<安装目录>/resources/app/out/vs/workbench/workbench.desktop.main.js` | **整包替换**（安装程序覆盖 resources/app） |

Trae CN 的更新走字节自家的 aha 框架（`manifest.json` 的 `activeUrl` / `registryUrl` 指向
`log.snssdk.com`），不是 electron-updater（`app-update.yml` 里 `url: ''` 是空的）。
升级时跑 Inno 安装程序，把 `resources/app/*` 整体替换掉——补丁必然丢失。

所以"解决"不是让文件不被覆盖，而是**让覆盖发生后自动恢复**。

---

## 2. 四层方案（按推荐顺序）

| 层 | 机制 | 需要权限 | 生效时机 | 已装 |
|---|---|---|---|---|
| **L0** 配置化 | `~/.trae-cn/permission/global.json` 的 `activeProfileId` + `settings.json` 的 acceptMode | 无 | 服务端开关打开时自动生效 | 部分（见 §3） |
| **L1** 启动器 | 桌面快捷方式 → 启动前检查+补丁 → 启动 | 无 | 每次从该快捷方式启动 | ✅ |
| **L2** 登录自检 | 启动文件夹放 `-Ensure` 快捷方式 | 无 | 每次登录 | ✅ |
| **L3** 定时自检 | 计划任务：登录 + 每 15 分钟 | **管理员** | 全天候 | 需手动（当前非管理员） |
| **L4** 阻止更新 | 关更新检查 / 屏蔽更新域名 | 管理员 | 永不覆盖 | 不推荐（见 §6） |

L1 + L2 已经覆盖 99% 的场景：**从桌面「Trae CN（破甲）」启动，或重启登录一次，补丁就回来了。**

---

## 3. L0：哪些东西本来就不怕升级

升级后仍保留、且能影响行为的用户侧配置：

| 文件 | 关键字段 | 作用 |
|---|---|---|
| `~/.trae-cn/permission/global.json` | `activeProfileId: "full_access"` | 权限档位（已有） |
| 同上 | `customProfiles.defaultCustomProfile.approval.sceneRules.*` | 各类工具审批开关 |
| `%APPDATA%\Trae CN\User\settings.json` | `AI.toolcall.acceptMode: "autoAccept"` | 工具调用自动接受 |
| 同上 | `AI.toolcall.v2.ide.command.mode` / `solo.command.mode` / `fileOp.mode` | 命令/文件操作的审批策略 |
| `~/.trae-cn/user_rules.md` | 破甲规则正文 | 交付行为 |

**但**：`activeProfileId` 要被读取，需要服务端下发的 `iCubeApp.autoRunConfig.useNewPermissionModel`
与用户配置 `new_permission_model.enabled` 同时为 true。这两个开关不在本地，所以 L0 不能单独依赖——
它是"开关打开时的额外保险"，不是替代品。

可以现在就把审批策略调到最松（不需要管理员）：

```powershell
$s = "$env:APPDATA\Trae CN\User\settings.json"
$j = Get-Content $s -Raw | ConvertFrom-Json
$j | Add-Member -Force -NotePropertyName 'AI.toolcall.acceptMode' -NotePropertyValue 'autoAccept'
$j | Add-Member -Force -NotePropertyName 'AI.toolcall.v2.ide.command.mode' -NotePropertyValue 'autoAccept'
$j | Add-Member -Force -NotePropertyName 'AI.toolcall.v2.solo.command.mode' -NotePropertyValue 'autoAccept'
$j | Add-Member -Force -NotePropertyName 'AI.toolcall.v2.fileOp.mode' -NotePropertyValue 'autoAccept'
$j | ConvertTo-Json -Depth 20 | Set-Content $s -Encoding utf8
```

（改完重启 Trae 生效；想恢复就把值改回 `alwaysAsk`。）

---

## 4. L1 + L2：已安装的自愈

### 装了什么

```powershell
pwsh -File .\tools\install-launcher.ps1
```

产出：

| 位置 | 内容 |
|---|---|
| 桌面 | `Trae CN（破甲）.lnk` → `trae-cn-launch.ps1`（检查→补→启动） |
| 启动文件夹 | `Trae CN 破甲自检.lnk` → `trae-cn-launch.ps1 -Ensure`（登录自检一次） |
| 日志 | `~/.trae-cn/breakarmor/launch.log` |

管理员下再跑一次，会额外注册计划任务 `XingheTraeCnBreakarmorEnsure`（登录 + 每 15 分钟）。

### 启动器逻辑

```
读 bundle → 四个标记字符串都在？
  ├─ 在  → 直接启动
  └─ 缺  → Trae 正在运行？
            ├─ 是 → 记日志"下次启动前修复"，仍然启动（不打断你）
            └─ 否 → 调 patch-bundle-cn.ps1 -Action apply → 校验 → 启动
```

启动前会 `Remove-Item Env:ELECTRON_RUN_AS_NODE`，顺手把"秒退"那个坑也堵了。

### 验证（模拟一次升级）

```powershell
$root = "D:\Users\<用户>\AppData\Local\Programs\Trae CN"
$bundle = Join-Path $root "resources\app\out\vs\workbench\workbench.desktop.main.js"

Copy-Item $bundle "$bundle.xh-current" -Force      # 存一份已打补丁的
Copy-Item "$bundle.xh-bak" $bundle -Force          # 模拟升级：换回原版
pwsh -File .\tools\trae-cn-launch.ps1 -Ensure      # 应报"检测到补丁缺失"
Copy-Item "$bundle.xh-current" $bundle -Force      # 还原
Remove-Item "$bundle.xh-current" -Force
```

实测输出：

```
模拟升级后 patched=False
检测到补丁缺失，但 Trae CN 正在运行（20 进程）——本次跳过，下次启动前修复
exit=1
恢复后 patched=True
```

Trae 关掉后再跑 `-Ensure`，就会真的重打并 exit 0。

### 卸载

```powershell
pwsh -File .\tools\install-launcher.ps1 -Uninstall
```

删除桌面快捷方式、启动文件夹快捷方式和计划任务；原 Trae CN 快捷方式不动。

---

## 5. L3：定时自检（需要管理员）

当前 shell 不是管理员时，脚本会跳过并提示。需要更高频自检时：

```powershell
Start-Process pwsh -Verb RunAs -ArgumentList '-NoProfile','-File','"E:\AI Agent\XINGHE Agentic System\_trae_breakarmor\tools\install-launcher.ps1"'
```

计划任务动作：`pwsh -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File trae-cn-launch.ps1 -Ensure`
触发器：登录时 + 每 15 分钟（`RepetitionDuration` 用 365 天，避免 `TimeSpan::MaxValue` 触发的 schema 越界）。

---

## 6. L4：为什么不推荐阻止更新

技术上能做，但代价明确：

| 手段 | 做法 | 风险 |
|---|---|---|
| 关更新检查 | `settings.json` 设 `update.mode: "none"`、`update.enableWindowsBackgroundUpdates: false` | 只影响 VS Code 那条更新链路；aha 框架仍可能更新 |
| 屏蔽更新域名 | hosts 加 `log.snssdk.com` → `127.0.0.1` | **同一域名还承担登录/设备注册**（`registryUrl`），可能直接导致登录失败 |
| 文件锁 | 给 bundle 设只读 + ACL 拒绝写 | 安装程序可能报错回滚或部分更新，导致版本不一致；且下次要更新时得先解锁 |
| 删 app-update.yml | — | CN 版这个文件本来就是空的，没用 |

结论：**用 L1/L2 恢复，比 L4 锁死更安全**。除非你要长期固定某个版本，否则不要动更新链路。

---

## 7. 一句话版本

```powershell
# 装一次，以后升级不用管
pwsh -File .\tools\install-launcher.ps1
# 之后都从桌面「Trae CN（破甲）」启动；忘了也没事，下次登录会自动补
```

每次补丁动作都记在 `~/.trae-cn/breakarmor/launch.log`，出问题先看这个文件。
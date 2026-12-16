# smsims（短信转发 + 用户态 IMS）

本文档说明短信转发与用户态 IMS 两个组件的实现方式、安装/卸载流程、页面注入机制与常见问题。

---

## 1. 项目概览

| 组件 | 可执行文件 | 作用 |
|---|---|---|
| 短信转发 | `smswebhook` | 直接读取设备 SQLite 短信库，按规则转发到企业微信 / 飞书 / 钉钉 / 自定义 Webhook / 邮件 |
| 用户态 IMS | `zxct-ims` | 在设备上读取 SIM 身份、完成 AKA 鉴权与 SIP REGISTER，实现 VoLTE 短信收发 |
| 守护进程 | `supervisor.sh` | 每 10 秒检查两个进程，按 `mode` 拉起、退避重试 |
| 页面补丁 | `webpatch.c`（内置于 `zxct-ims`） | 运行时把 IMS 状态徽标与发短信逻辑注入原厂 Web 页面 |

目标设备：中兴 U10L / U15 / F32 / F32 Pro Single 等同平台 32 位 ARM（armv7 + uClibc）设备。
安装目录：`/mnt/userdata/smsims`，配置与数据库在 `/mnt/userdata/etc_rw/`。

安装包同时提供两种二进制：**内置版**（SQLite 3.45.1 静态编入）与**精简版**（SQLite 动态链接），安装时再组合成三种运行库方式：内置版、随包版（自带 `libsqlite.so`）、精简版（使用设备库）。

---

## 2. 目录结构

```
zxic-smsims\
├─ 一键脚本_smsims.bat           Windows 入口（调用下面的 ps1）
├─ install-device.ps1            PC 端安装脚本（推送、预检、空间预估）
├─ uninstall-device.ps1          PC 端卸载脚本（组件选择、重启验证）
├─ payload\                      发布包（推送到设备的内容）
│  ├─ install.sh                 设备端安装
│  ├─ uninstall.sh               设备端卸载
│  ├─ start.sh / stop.sh         启动与停止
│  ├─ supervisor.sh              守护进程
│  ├─ global.sh                  path_sh 自启钩子
│  ├─ smswebhook                 内置版：SQLite 静态编入
│  ├─ smswebhook-slim            精简版：SQLite 动态链接
│  ├─ zxct-ims                   内置版：SQLite 静态编入
│  ├─ zxct-ims-slim              精简版：SQLite 动态链接
│  └─ libsqlite.so               随包版 SQLite 3.45.1（仅随包版安装到设备 lib/）
├─ smsims\src\ims\               IMS 源码
├─ smswebhook\src\               短信转发源码
└─ adb\                          adb 与依赖
```

设备安装后：

```
/mnt/userdata/smsims/
├─ smswebhook / zxct-ims         统一命名，内容按所选运行库为内置版或精简版
├─ lib/libsqlite.so              仅随包版存在
├─ supervisor.sh / start.sh / stop.sh / global.sh
└─ smsims.conf
```

---

## 3. 运行架构

```
开机
 └─ 固件网络脚本执行 ". $path_sh/global.sh"
     └─ path_sh 指向 /mnt/userdata/smsims
         └─ global.sh 启动 supervisor.sh
             ├─ 按 mode 启动 smswebhook（mode=full/web）
             └─ 按 mode 启动 zxct-ims（mode=full/ims）
                 ├─ 注册成功后 mount --bind 页面补丁
                 └─ 进程退出时 umount 页面补丁
```

要点：

- 只使用固件自带的 NV `path_sh` 钩子自启，**不修改 `/etc/rc`**。
- `supervisor.sh` 单例运行（`/tmp/smsims.pid` + 校验 `/proc/<pid>/cmdline`）。
- 随包版存在 `smsims/lib/libsqlite.so` 时，`supervisor.sh` 为两个子进程导出 `LD_LIBRARY_PATH=/mnt/userdata/smsims/lib`；两种精简二进制共用该库。
- IMS 启动前要求默认路由（`ip route` 存在 `default`）；无网络时不空转。
- IMS 注册成功后才挂载页面补丁，避免页面显示“未注册”却可点重新注册。

### 3.1 退出码约定（zxct-ims）

| 退出码 | 含义 | supervisor 处理 |
|---|---|---|
| 0 | 正常退出/被停止 | 10 秒后重试 |
| 1 | 内部 AT 通道不可用 | 暂停 60 秒 |
| 2 | 无 SIM 卡 / SIM 不可用 | 10 秒循环重试 |
| 3 | 当前运营商未启用（operator gate） | 暂停 600 秒 |
| 4 | 其他注册失败（无权、无 IMS 应用等） | 10 秒循环重试 |

---

## 4. 安装流程（install-device.ps1）

### 4.1 交互与参数

- 交互选项全部竖排：安装内容（完整版 / 仅 IMS / 仅短信转发）、运营商（移动 / 联通 / 电信 / 广电，多选用英文逗号）、SQLite 运行库（内置版 / 随包版 / 精简版）。
- 默认值（设备无配置文件时）：`mode=full`、`operators=unicom,telecom,broadnet`、`sqlite=system`（精简版）。设备已有配置时沿用设备上的值。
- 支持参数：`-Mode full|ims|web`、`-Operators mobile,unicom,...`、`-Sqlite static|bundle|system`、`-Auto`、`-NoReboot`。
- 「仅短信转发」不询问运营商，但仍会询问 SQLite 运行库（短信转发本身也依赖 SQLite）。
- 先检测设备上已安装的组件并完成完整版合并，再询问运营商与运行库，保证菜单显示的体积与实际安装内容一致。

### 4.2 组件模式与自动合并

- 用户只选一个组件时，若设备上**另一个组件已存在**，安装脚本自动按 `mode=full` 处理，避免新装一个把另一个停掉。
- 安装阶段**不卸载**另一个组件；卸载统一由 `uninstall-device.ps1` 负责。

### 4.3 空间预检

`userdata` 分区部分机型只有 1.3 MB（如 CE10 为 `mtdblock6`，1344 KB）。选择运行库时菜单会按当前安装内容显示三种体积：

```
SQLite 运行库（未压缩上限，jffs2 实际更小）：
  1) 内置版：约 1462 KB（SQLite 编进程序，不依赖设备库）
  2) 随包版：约 875 KB（精简程序 + 安装包自带 libsqlite.so）
  3) 精简版：约 240 KB（精简程序 + 设备自带 libsqlite.so）
```

随后输出空间预估：

```
[空间] 预估安装占用（未压缩上限，jffs2 实际通常更小）
  分区：总 X KB，已用 Y KB，可用 Z KB
  设备现有：短信转发 A KB，IMS B KB，随包库 C KB，脚本/配置 D KB
  本次（完整版 / 随包版）：需要 E KB，替换旧文件可释放 F KB，净增 G KB
```

- 需求 = 本地实际文件大小；现有 = 设备 `stat` 实际大小，按最终模式计算替换后可释放量，得到净增。切换到内置版或精简版时，旧 `lib/libsqlite.so` 也会被删除并计入可释放空间。
- 完整版下随包版比内置版省约 590 KB；仅 IMS 时随包版（约 745 KB）反而可能大于内置版（约 685 KB），以菜单实测值为准。
- 净增超出可用空间时警告，并给出随包版/精简版能否装下的结论；交互模式默认中止，`-Auto` 只警告。

### 4.4 推送与安装

1. 推送只包含**本次真正用到**的文件：内置版不推精简版；随包版推精简版 + `libsqlite.so`；精简版只推精简版。`mode=ims` 不推 `smswebhook`，`mode=web` 不推 IMS。
2. 设备端 `install.sh` 用 `mv` 把临时包改名到安装目录，避免“临时包 + 目标文件”双份占用。
3. 写入时若空间不足，明确报错并退出；PC 端检测到没有“安装完成”标记即中止，不再进入重启验证。
4. 写入 `smsims.conf`（`mode/operators/sqlite/sms_db`），设置 `path_sh`，启动服务。
   - `keep_sms` 仅在配置文件中**不存在该行**时写入，重装不会覆盖用户已调过的值；写入值取设备 NV `sms_nv_capability` 的一半，页面显示的「存储数」为该值 +1。
5. 短信容量与数据库参数只在值变化时重写并重启，避免每次安装多一次重启。
6. 随包版把 `libsqlite.so` 安装到 `/mnt/userdata/smsims/lib/`；切到内置版或精简版时删除该目录，避免旧库被误加载。
7. 试运行检测 zxct-ims 进程时最多等 40 秒（supervisor 需先拉起短信转发、确认基线后才启动 IMS），超时才判定失败并回滚。

### 4.5 三种 SQLite 运行库方式

| 选项 | 设备上的程序 | SQLite 来源 | 额外依赖 |
|---|---|---|---|
| 内置版 `static` | 内置二进制 | 编进程序（3.45.1） | 无 |
| 随包版 `bundle` | 精简二进制 | `smsims/lib/libsqlite.so`（3.45.1） | `libpthread` / `libgcc_s` / `libdl` / `libc` |
| 精简版 `system` | 精简二进制 | 设备 `/lib/libsqlite.so`（3.7.10） | 上述 4 个 + `libsqlite.so` |

- 随包版与精简版共用同一份精简二进制，区别只在 `lib/` 是否存在；`supervisor.sh` 的 `LD_LIBRARY_PATH` 对两个进程同时生效，因此同一次安装内不建议混用不同方式。
- 两种 SQLite 版本读写 `sms.db` 兼容；精简版需要的 SQLite 符号均可被随包 3.45.1 解析（构建流程已做符号校验）。

---

## 5. 卸载流程（uninstall-device.ps1 / uninstall.sh）

1. **状态检查**：颜色区分已安装/运行中/未安装/残留；`sms.db` 默认保留。
2. **组件归一化**：
   - 只装了 IMS 却选“仅卸载 IMS” → 自动改为全部卸载；
   - 只装了短信转发却选“仅卸载短信转发” → 同样改为全部卸载；
   - 归一化在 PC 脚本与设备端 `uninstall.sh` 各做一层兜底。
3. **卸载顺序**：停进程 → 还原页面补丁挂载 → 删除程序与临时文件 → 恢复 `path_sh` 到 `/sbin` → 可选删除配置（`--purge`）。
4. **随包库处理**：
   - 只卸载其中一个组件时，保留 `/mnt/userdata/smsims/lib/`，剩余的精简/随包程序重启后仍能加载 SQLite；
   - 卸载最后一个组件时自动按全部卸载处理，`lib/` 随整个程序目录一起删除；
   - 任何卸载方式都不删除 `sms.db`；`smswebhook.conf` 默认保留，仅 `--purge` 删除。
5. **重启验证**：`sync; reboot` 后每 10 秒 `adb devices` 轮询、每 20 秒打印等待进度，180 秒未连上才跳过。
   - 设备重连后 adb 序列号可能变化（U15 常见），脚本会接受任意已就绪设备并更新序列号。

---

## 6. 短信转发 smswebhook

### 6.1 数据来源

- 默认读取 `/mnt/userdata/etc_rw/sms.db`（设备短信库，路径来自 `smswebhook.conf` 的 `sms_db`），不依赖 Web API。
- 首次运行写入基线：`baseline_done=1` / `last_id`，避免把历史短信全部转发。
- `supervisor.sh` 的 `baseline_ready()` 判定：配置不存在、或虽存在但**没有任何启用的推送目标**（邮箱四项不全、平台未启用或 webhook 为空）时直接视为就绪；否则等待 `baseline_done=1`，最多 9 个轮询周期（约 90 秒）后兜底放行。这样全新安装且未配推送目标时不会卡住 IMS 启动。
- 轮询间隔、保留条数、数据库路径均来自 `smswebhook.conf`。

### 6.2 转发逻辑

- 查询条件排除 `Tag=2`（已发送）、`3`（发送失败）、`4`（草稿），只处理收到的短信。
- 支持多个目标：企业微信 / 飞书 / 钉钉机器人、自定义 Webhook（仅 POST，可配模板）、SMTP 邮件（BearSSL）。
- 每个目标有独立「启用」勾选，可单独开关，也可一键全部启用/全部禁用；平台卡片默认折叠。
- 自定义 Webhook 固定使用 `POST`，请求体为模板：`{{json_text}}` 输出 JSON 转义文本（模板中需自带引号）、`{{url_text}}` 输出 URL 编码文本、`{{text}}` 输出原文。
- 可选「成功校验」：从响应 JSON 中查找指定字段并比对期望值；响应缺少该字段按失败处理。
- Webhook 支持 HTTP/HTTPS（BearSSL，TLS 1.2），加密套件覆盖 RSA 与 ECDSA 证书；仅发 POST，不跟随 301/302 重定向。
- 支持关键词过滤、自定义头尾文本、发送去重与失败重试。
- 关键词过滤分两级：顶层 `filter` 为默认规则；各平台 `t0_filter`~`t3_filter` 与邮件 `mail_filter` 可单独覆盖，留空则继承默认，全部为空则不过滤。
- 过滤规则按英文逗号分组，组内用 `+` 表示需同时包含；每个字段上限 127 字符。
- 过滤在**每个目标发送前**独立判断，同一条短信可以对不同平台分别生效，互不影响。
- HTTP 响应按 8 KB 缓冲读取：响应头不完整、`Content-Length` 声明大于已读（截断）均明确报错；非 2xx 状态附带响应正文前 200 字符，便于定位服务端原因。
- 签名场景对 `snprintf` 返回值做裁剪，避免超长密钥导致 HMAC 越界读；URL scheme 大小写不敏感。
- 内置 Web 管理界面（默认端口 32095），配置保存在 `/mnt/userdata/etc_rw/smswebhook.conf`。

### 6.3 日志

- 后台日志 `/tmp/smswebhook.stdout` 等，单文件上限 256 KB，超出保留最近 128 KB。
- 日志位于 tmpfs（内存盘），不占 userdata，重启清空。

### 6.4 清理旧短信（prune）

- 由 `keep_sms` 控制，在转发推进 `last_id` 后执行，只删除 `id <= last_id` 的记录，未转发的短信不会被删。
- 保留条数按整张 `sms` 表统计（收发混存），本机发送的记录同样占用额度；页面显示的「存储数」是 `keep_sms + 1`。
- 排队待重试、待补齐的长短信会压低可删水位，避免删掉之后仍需读取内容的记录。
- 删除连接的锁等待为 5 秒，与 zxct-ims 收短信写入并发时不会立即失败；失败日志包含 SQLite 原始错误码（如 `code=5: database is locked`），并按 5 分钟节流。

---

## 7. 用户态 IMS zxct-ims

### 7.1 启动参数

| 参数 | 作用 |
|---|---|
| `--daemon` | 守护方式运行（supervisor 使用），密码从 stdin 读取 |
| `--check-sim` | 只做 SIM 预检：登录 AT → operator gate，输出 IMSI/错误码 |
| `--version` | 版本信息 |

### 7.2 SIM 身份读取

1. 通过内部 IPC（`dlopen libnvram/libsoftap/libatutils` + `send_app_req`）发送 AT；失败回退 `127.0.0.1:80` goform。
2. 兼容不同固件的 AT 回复事件号：`0x152f`、`0x1530`（U15）、`0x1531`（U10L / F32 Pro）、`0x1534`（F32 Pro Single）。白名单缺项会导致读不到 IMSI 并误报「无 SIM 卡」。
3. 读取 IMSI；USIM 通道选择失败时可用 IMSI 推导默认身份。F32 Pro / U10L 固件不支持 `AT+CCHO`，此时不放弃 `AT+ZSIM`，改用基本通道继续。
4. APDU 兼容（U15）：
   - 选文件先按 `P2=0x00/0x04`，被拒（`6B00` / `CME 6004`）时自动用 `P2=0x0C` 重试；
   - `P2=0x0C` 不返回 FCI 时，改用 `AT+CRSM=192,<文件ID>` 解析文件结构；
   - 只有 `9000` 才算成功，`6B00` 不再误判。
5. AUTH 形态回退（F32 Pro Single）：
   - 该固件会静默丢弃 40 字节的 AUTHENTICATE 长帧，因此按「不带引号 40 字节 → 不带引号 39 字节 → 带引号 40 字节 → 带引号 39 字节」依次尝试，任一形态拿到回复即采用；
   - AUTH 等待时间从 30 秒收紧到 5 秒（`USIM_AUTH_TIMEOUT_MS`）；
   - 挑战只在首次登记，回退尝试不会重放同一挑战；
   - 只在 AUTH 失败后触发，U10L / F32 Pro 的正常路径不受影响。

### 7.3 注册流程

1. `operator_gate` 校验当前 PLMN 是否在允许列表（移动/联通/电信/广电），不支持则退出码 3。
2. 建立 PDN/IMS 承载，走 ESP/IPSec（`esp_null` / `ims_activate` / `ims_security`）。
3. SIP REGISTER + AKA 鉴权（`ims_challenge` / `ims_digest`，算法 AKAv1-MD5；AKA 运算由 SIM 卡完成，程序不内置 Milenage），成功后每 5 秒轮询状态，按周期重新注册。
4. 支持 `POST /reregister`：关闭当前 SIP 通道，重新建连并再次 REGISTER，进程不退出、页面补丁不卸载。

### 7.4 短信收发

- **收**：SIP MESSAGE → 解析 PDU（`sms_pdu`）→ 去重 → 写入 `sms.db`（`Tag=0` 未读），由 smswebhook 转发。
- **发**：HTTP API `POST /send`，支持长短信分段（最多 5 段；GSM7 153 字符/段，UCS2 67 字符/段），返回任务 ID，`GET /send/<id>` 查询状态。
- 短信中心号码（SMSC）在发送前重新读取，适应换卡场景。

### 7.5 HTTP API

- 默认监听 `18765`，可用配置 `api_port` 修改。
- 接口：`GET /status`（注册状态、信号、号码）、`POST /send`、`GET /send/<id>`、`POST /reregister`。
- 所有接口需带 `token` 参数，避免被局域网随意调用。

---

## 8. 页面补丁（webpatch）

### 8.1 注入方式

不使用脚本改原厂文件，也不写只读分区：

1. 读取原厂 `/etc_ro/web/js/status/statusBar.js`、`/etc_ro/web/js/sms/smslist.js`；
2. 把编译进程序的注入代码追加到末尾，写到 `/mnt/userdata/smsims/web/`；
3. `mount --bind` 副本到原路径，Web 服务访问路径不变。

卸载或进程退出时 `umount`，立即恢复原厂文件。补丁在 **IMS 注册成功之后**才挂载。

### 8.2 状态栏徽标

- 注入目标：`statusBar.js`（F32 / U10L / U15 都有，顶栏常驻）。
- 位置：信号图标 `#signal_strength` 后面。
- 文字固定 `IMS`，颜色表示状态：绿色=已注册、黄色=注册中、灰色=未注册/不可用。
- 点击直接重新注册（无确认框），期间忽略重复点击。
- 悬浮提示复用原厂 `.tooltip` 样式（深灰 `#4b4b4b`、圆角、阴影），显示「点击重新注册 IMS」。
- 徽标不用 `statusItem` 类名，避免原厂 tooltip 与浏览器原生 `title` 同时出现两个提示。

### 8.3 短信发送页

- 注入 `smslist.js`：调用 `/send` 并轮询结果，成功后刷新列表。
- 兼容旧版：`device_info.js` 的旧挂载会在升级/卸载时一并 `umount`。

---

## 9. 配置文件

### 9.1 `/mnt/userdata/smsims/smsims.conf`

| 键 | 说明 |
|---|---|
| `mode` | `full`（转发 + IMS）/ `ims`（仅 IMS）/ `web`（仅短信转发） |
| `operators` | 启用 IMS 的运营商，逗号分隔：`mobile,unicom,telecom,broadnet` |
| `sqlite` | `static`（内置版）/ `bundle`（随包版）/ `system`（精简版）；记录用户选择，运行时以 `lib/` 是否存在为准 |
| `sms_db` | IMS 写入短信使用的数据库，默认 `/mnt/userdata/etc_rw/sms.db` |
| `api_port` | IMS HTTP API 端口，默认 18765 |

### 9.2 `/mnt/userdata/etc_rw/smswebhook.conf`

| 键 | 说明 |
|---|---|
| `enabled` | 是否启用转发 |
| `listen_port` | Web 管理界面端口，默认 32095 |
| `interval` | 轮询间隔（秒） |
| `keep_sms` | 保留短信条数 |
| `baseline` / `baseline_done` / `last_id` | 基线控制，避免重复转发 |
| `sms_db` | 短信库路径 |
| `filter` | 默认关键词过滤，目标未单独配置时继承；英文逗号分组，组内 `+` 表示同时包含 |
| `tN_filter` | 各平台独立关键词过滤（N=0..3），留空继承 `filter` |
| `mail_filter` | 邮件独立关键词过滤，留空继承 `filter` |
| `headtxt` / `tailtxt` | 内容头尾包装 |
| `mail_*` | SMTP 邮件转发参数 |
| `[target.*]` | 各转发目标（平台、webhook、token、chat_id 等） |

---

## 10. 端口一览

| 端口 | 用途 |
|---|---|
| 32095 | smswebhook Web 管理界面 |
| 18765 | zxct-ims HTTP API（状态查询、发短信、重新注册） |
| 9090 | 设备原厂 atweb（固定 AT 命令，非通用网关） |
| 80 | 设备原厂 Web 后台（admin） |

---

## 11. 日志与资源

| 文件 | 上限 | 说明 |
|---|---|---|
| `/tmp/smswebhook.stdout` | 256 KB（保留 128 KB） | 转发程序后台输出 |
| `/tmp/zxct-ims.log` | 256 KB（清空重写） | IMS 后台输出 |
| `/tmp/smsims.log` | 64 KB（清空重写） | supervisor 状态变化日志 |
| `/tmp/zxct-ims.status` | 固定长度 | 注册状态，供页面与脚本读取 |

全部位于 tmpfs（内存盘），不占 userdata，重启清空。

---

## 12. 构建

在 WSL 中执行：

```bash
wsl -d Ubuntu -- bash smsims/build-ims.sh
```

- `smswebhook` 需先用 `smswebhook/make.sh` 构建（内置版与精简版输出到 `smswebhook/output/`），`build-ims.sh` 只负责汇总复制。

- 工具链：`ref/alice-pusher-bot-zxic-main/toolchain`（armv7 + uClibc）。
- SQLite：同一份 3.45.1 源码同时产出静态目标文件（内置版）和 `libsqlite.so`（随包版，SONAME=`libsqlite.so`，依赖 `libc.so.0` / `libgcc_s.so.1`）。
- 产物：`smsims/dist/smsims/`（含 `zxct-ims`、`zxct-ims-slim`、`smswebhook`、`smswebhook-slim`、`libsqlite.so`），同时复制到 `output/`。
- 发布时同步到本目录 `payload/`，源码同步到 `smsims/src/ims/`。

---

## 13. 常见问题

**Q1：没插卡 / 没网络时 IMS 会怎样？**

不会注册，页面补丁也不挂载。安装脚本先查默认路由（约 12 秒），无路由直接跳过等待；网络恢复后 supervisor 10 秒内启动 IMS，通常 60～100 秒完成注册，无需重装或重启。

**Q2：注册成功后再点 IMS 徽标会重启进程吗？**

不会。只断开当前 SIP 通道重新 REGISTER，进程不退出，页面补丁保持挂载。

**Q3：安装提示空间不足？**

部分机型 userdata 仅 1.3 MB。完整版优先选随包版（约 875 KB，比内置版省约 590 KB）；精简版最省（约 240 KB），但依赖设备 `/lib/libsqlite.so`。仅 IMS 时随包版可能比内置版大，按菜单实测值选择。安装脚本会给出本次安装的预估与净增空间。

**Q4：卸载后设备一直等不到重启？**

U15 等机型重启后 adb 序列号会变。卸载脚本已改为接受任意已就绪设备并更新序列号，并打印等待进度。

**Q5：后台一刷新就要求登录？**

原厂后台是**单会话**：任何其他客户端（另一台电脑、手机、未关闭的旧页面）登录或轮询旧会话，都会把当前会话顶掉。关闭所有旧页面、清站点数据后只保留一个窗口登录即可，与本项目补丁无关。

**Q6：IMS 徽标悬浮出现两个提示？**

旧版本同时设置了原生 `title` 和原厂 tooltip。现版本只使用自定义灰底提示（复用 `.tooltip` 样式），且徽标不再使用 `statusItem` 类名。

**Q7：只装一个组件后，另一个为什么没启动？**

`supervisor.sh` 按 `smsims.conf` 的 `mode` 启动，不会自动扫描目录。现在安装脚本发现两个组件都在设备上时自动按 `mode=full` 处理；如确实只需一个，先用卸载脚本删除另一个。

---

## 14. 安全说明

- IMS API（18765）与页面注入的请求都带 `token`，防止局域网随意调用。
- 但原厂 Web 后台密码与 `token` 存在于免登录可访问的静态 JS 中，且 smswebhook 管理接口本身无鉴权，局域网内仍可被访问。建议仅在可信网络使用，必要时限制访问来源。

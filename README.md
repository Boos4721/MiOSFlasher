# MiOSFlasher · iOS

**九号 TFT 2.5.15「米系」仪表固件 / NTM 主题刷写器（iOS 版）**

[![Build IPA](https://github.com/Boos4721/MiOSFlasher/actions/workflows/build-ipa.yml/badge.svg)](https://github.com/Boos4721/MiOSFlasher/actions/workflows/build-ipa.yml)
![Platform](https://img.shields.io/badge/platform-iOS%2015%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6-orange)
![Upstream](https://img.shields.io/badge/upstream%20firmware-v1.6.2-blue)

把 Android 版 MiOS Flasher（`com.mios.flasher`）**完整逆向后重写为 Swift / SwiftUI 的 iOS 实现**：BLE Encryption2 认证、固件 OTA、NTM 主题管理与 Android 原实现逐字节一致，云端自动编译产出可自签的 IPA。

> ⚠️ 刷机有风险。操作前请确认仪表 TFT 版本为 **2.5.15（0x025F）**，并保证车辆静止、电量充足。仅供自己车辆的固件升级与主题维护使用。

> 致谢：iOS 原版作者 [Wwwht123](https://github.com/Wwwht123/mios-flasher-ios) · 固件与主题上游 [ampm801031-ux / ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) · 本仓库维护：**Boos4721**

---

## ✨ 功能一览

### 刷机
- **一键刷机流水线**：连接 → 自动登录 → 读取车机 Wi-Fi → 自动加入热点 → 校验固件 → 刷前体检 → 刷前确认 → 分阶段刷写 → 冷却 → 重连验证版本，全程自动，仅在配对按键与刷前确认时停下等你。
- **刷前只读车辆体检（N3）**：手动刷机 / 一键刷机确认前，以及一键启用主题确认前，先通过只读 BLE 体检清单核对 TFT 版本（2.5.15 硬门槛）、车辆电量、BLE 链路 RSSI、已连接 SN 与目标 SN 一致性、当前激活槽位主题、充电状态；只读取已验证寄存器，未验证项标记「未验证」且绝不硬阻止；异常（红）仅限硬事实（TFT 版本不符、SN 不一致、固件刷写时电量 <10%），警告/未验证（黄）需要勾选显式确认才能继续；结果逐项写入可导出日志。
- **刷机中断守卫（F1）**：刷写/主题上传期间关闭自动锁屏，离开页面需二次确认；监听前后台与电量，切后台/锁屏/低电量（<20%）时显示醒目警告横幅并记日志；完成/失败发本地通知。文案如实说明 iOS 无法阻止锁屏/来电中断，返回后会诚实提示可续传或失败原因。
- **固件包深度校验**：D2X5 四分区 + MD5 + 结构校验，校验结果缓存，坏包刷不进去。
- **断点续传 + 重传状态**：OTA 中断可续，进度单调不回退，取消 3 秒内响应。
- **TFT 2.5.15 硬门槛**：版本不对直接拦下，不会误刷。

### 主题
- **一键启用主题**：先经过只读体检并显式确认，再自动切内置 → 上传 → 激活新槽位 → 验证，不用再手动腾槽位。
- **NTM 主题模拟器**：内置离线模拟器，刷之前先在手机上预览主题的驾驶舱、Boost、换挡、倒车、充电、来电、导航、音量 HUD、按主题探测生成的底栏功能页与夜间模式等场景，可调车速、档位（P/R/H/A/E/D/S/X1/X2）、电量、天气、昼夜等遥测；主题载入后自动播放 PROG_BOOT 开机动画（2.80s 后交接驾驶舱，可点击画面/跳过），提供开机 / 关机黑屏待机 / 待机充电电源控制，设置页编辑按钮向主题发送真实 0→1→0 确认脉冲。
- **场景预设（build35）**：模拟器「场景预设」面板一键保存/还原当前遥测场景（档位、车速、电量、天气、日夜、设置、音量等），内置夜间通勤 / 高速巡航 / 充电中 / 来电响铃，支持重命名、删除、导出/导入 JSON。
- **EXT281 日夜默认（N1）**：模拟器打开时默认跟随手机本地时间，19:00–07:00 为夜间（0），其余白天（1）；一旦手动切换日夜开关，本次模拟器会话内保持你的选择，重新打开才恢复跟随时间；昼夜开关旁始终显示「当前：白天/夜间配色」与「跟随本地时间 / 已手动选择」。演示视频新增「夜间模式」场景，自动展示白天 → 夜间 → 白天切换。
- **A/B 对比（N2）**：主题卡片 `⋯` 菜单「与…对比」（选择 B），或模拟器内「对比 · 选择主题 B」按钮；双 WKWebView 引擎锁定同一遥测（演示、底栏、输入注入、手势同步驱动两侧），画布左右分屏，中间可拖动分隔线（手柄区域优先于手势驾驶，其余区域手势照常）；若双引擎掉帧（持续低于 20fps）自动降级为 B 侧 15fps 固定步长帧捕获。
- **演示视频与 MP4 导出（F7）**：演示视频幕序为开机动画→驾驶舱巡航→全屏加速→换挡（A→E→C→F→D→S→X1→X2 再减速回 D）→倒车（4 秒）→充电→来电响铃→通话中→音量 HUD→转向/双闪→主题底栏页（按探测顺序，含导航/消息/音乐/设置/电量/行程）→夜间模式→回到驾驶舱，每幕内容不重复（已去掉与来电/通话重复的独立电话页）。可导出 854×480 H.264 MP4（固定步长确定性渲染、可选烧录场景字幕、进度/取消/分享/保存到相册）。导出帧率可选 **30 / 60 fps（默认 60，持久化）**：30 fps 标注「文件更小」；所选帧率贯穿固定步长 dt = 1/fps、帧数与 AVAssetWriter 时间刻度（`frameCount = 时长 × fps`）。
- **主题体检矩阵（F5）**：一键体检任意主题（内置/本地），跑共享向量矩阵（`App/Resources/Simulator/health_matrix.json`）并用帧统计检测空白帧、缺失底栏页面、渲染耗时离群与 JS 错误；仅启发式警告，永不阻止导入/刷写。
- **分享主题（build32）**：主题卡片 `⋯` 菜单「分享主题」或模拟器分享按钮；支持匿名直链上传（catbox / filebin / uguu，自动模式默认 catbox+filebin 冗余双链、逐线路状态、进度与取消）与粘贴 HTTPS 直链两种模式生成二维码卡片（EVA 橙 + NERV 青，日夜主题），可保存到相册 / 系统分享 / 复制链接 / 复制直链，并保留最近 50 条「最近分享」历史。
- **主题分享接收（W3 + build32 加固）**：`miosflasher://theme?url=<https-url>&sha256=<hex>&name=<enc>` 相机扫码/**从相册选择二维码图片**（build33：保存到相册的分享图可直接读回导入）/粘贴/打开深链；仅允许 HTTPS，下载上限 1088 KB，带 `sha256` 时强制比对（不匹配硬拒绝），校验 NTM1 并展示 SHA-256 / 大小 / 名称，显式确认后才导入，绝不自动启用或刷写。
- **画布手势驱动（F10）**：画布上下拖动加速/刹车（平滑惯性）、长按切换双闪；左右滑动移动底栏光标、松手确认打开所选页面（与输入注入共用同一按键事件路径）；滑块保持权威；手势视为交互可暂停演示。
- **输入注入（W4）**：模拟器内注入真实车把按键事件（滚轮上/下、确认、返回），驱动主题探测底栏（移动光标/打开页面/返回仪表）、设置页、来电/通话与音乐页；同时写入 VM `EXT287..289` 输入寄存器供主题作者使用。
- **音乐页实时进度（W5）**：播放时进度按真实时间推进，支持播放/暂停/拖动；探测确认当前 VM/NTM ABI 无频谱/电平寄存器，因此不接入麦克风或本地音频。
- **遥测录制 / 回放 / 副仪表 / GPS（F6/W1/W2）**：只读 BLE 先探测候选寄存器、仅轮询应答者并录制到 Documents；模拟器支持 1x/2x/4x/循环回放（内置合成示例）；副仪表为横屏驻车演示；路测可同步记录 GPS 轨迹并在回放页显示地图路线与移动标记。
- **主题预览缩略图**：主题卡片直接显示模拟器渲染的真实帧预览。
- **本地主题文件管理**：导入、重命名、分享、删除 `.ntm` 文件，导入即校验。
- 内置上游 EVA / BMW / KTM 三套主题（随上游版本自动同步，见下）。

### 连接
- **记住我的车**：保存你的车机序列号，设备列表置顶并打「我的车」标记，可选自动连接。
- **按序列号认车**：列表突出显示完整序列号，车型表之外的序列号也能正常识别，不再被过滤掉。
- **自动加入车机热点**：读到 Wi-Fi 参数后自动连接（可关），连不上时自动复制密码并引导手动连接，连上后自动继续。
- 配对密钥存 **Keychain**；瞬时失败不会误删密钥，只有确认密钥失效才清除。

### 其他
- **日夜主题**：跟随系统 / 浅色 / 深色三档，EVA 橙 + NERV 青双色体系。
- **日志可导出**：脱敏后的日志一键导出为 `.txt` 分享，方便反馈问题（含刷前体检逐项结论）。
- **自动同步上游**：CI 每天检查上游固件新版，自动同步固件与主题、跑全量测试、发布新 Release（见「自动同步」）。
- **应用内更新检查（build31 + build32 完整性加固 + build35 启动自动检查）**：每次启动自动检查 GitHub Releases（受设置「自动检查更新」开关控制，已移除 24 小时节流；检查失败静默不弹窗），发现新版本弹出更新提示（下载更新 / 稍后 / 忽略此版本）；支持强制更新标记；优先读取 Release 资产 `update.json` 清单（含两个 IPA 的 SHA-256、minBuild、forceUpdate），缺失/无效时回退 GitHub API digest；下载线路可选（GitHub / gh-proxy.com 默认 / github.tbap.top / ghm.078465.xyz / cdn.gh-proxy.org）并自动回退；清单或 API 摘要校验不一致硬拒绝并提示切换线路，无摘要时弹出「无法校验完整性」要求二次确认，绝不静默跳过；保存在 `Documents/Updates`，IPA 需自签安装（见「应用内更新检查」）。
- **内置主题自动更新（build35）**：App 启动时自动检查 `builtin-themes/pure_minimal.json` 清单（与 App 更新共用开关与下载线路回退），SHA-256 与当前生效主题不同即视为有更新；主题卡显示「内置 v… / 已更新 v…」与「更新可用」徽标，点击即下载并显示进度；下载后强制校验大小 + SHA-256 + CRC32 与 NTM 包结构（不匹配硬拒绝），保存到沙盒 `BundledThemeUpdates/<name>.ntm` + 元数据；内置副本保留为回退，主题卡/模拟器/一键启用/上传优先使用已更新副本；可按版本忽略主题更新（见「内置主题自动更新」）。

---

## 📥 下载与安装

到 [Releases](https://github.com/Boos4721/MiOSFlasher/releases) 下载最新 IPA。每个 Release 提供两个包：

| 包 | 说明 |
| --- | --- |
| `…-unsigned.ipa` | 未签名，适合 TrollStore 或自签工具 |
| `…-adhoc-hotspot.ipa` | 带 HotspotConfiguration entitlement 的版本，**一键加入车机热点需要这个**（且需付费开发者账号签名，见下） |

安装方式任选其一：

- **Sideloadly / AltStore / SideStore** 导入 IPA 自签安装；
- **TrollStore** 直接安装 unsigned 包；
- 有开发者证书：用 Xcode 打开工程选自己的 Team 编译，或 `codesign` 后 `ios-deploy`。

> 未签名包不能直接双击安装，这是 iOS 签名机制决定的，不是构建问题。免费 Apple ID 自签 7 天过期，需定期重签。

### 一键热点与签名（重要）

「自动加入车机热点」依赖 `HotspotConfiguration` entitlement，这是受限能力：

- **付费 Apple Developer 账号**（99 美元/年）+ 在 App ID 开启 Hotspot Configuration：真一键加入；
- **免费账号 / AltStore 等**：无法获得该能力，App 会自动降级为「复制密码 + 打开 Wi-Fi 设置」引导手动连接，其余功能不受影响。

Release 说明里会标注该版本对应的上游固件版本与资产 SHA-256。

---

## 🚗 使用步骤

1. **连接车机**：仪表上电 → 打开 App → 在设备列表里按**序列号**找到你的车（已记住的车会置顶）→ 连接。首次连接需在 60 秒内按一下车把按键完成配对，之后自动登录。
2. **刷固件**（先刷固件，再刷主题）：
   - 点「一键刷机」走流水线，或手动：读取 Wi-Fi 参数 → 加入热点 → 校验固件包 → 开始刷机；
   - 点「开始刷机」或流水线「确认开始刷机」前，会先运行只读车辆体检清单（TFT 版本 / 电量 / BLE RSSI / SN 一致性 / 当前槽位 / 充电状态）；绿色直接确认，黄色警告或未验证项需勾选显式确认，红色硬性异常会被阻止并给出原因；
   - 刷完等待冷却，App 会自动重连并验证新版本。
3. **换主题**：
   - 在「主题」页点任意主题的「一键启用」（先过只读车辆体检并显式确认），或先点「模拟器」手动调参、或点「演示视频」自动播放全部场景（内置主题含 Boos4721 简约主题 pure_minimal，与上游 EVA/BMW/KTM 同列）；
   - 主题卡片 `⋯` 菜单选「与…对比」，或在模拟器内点「对比 · 选择主题 B」打开 A/B 分屏对比；
   - 也可以导入自己的 `.ntm` 文件（文件页导入 → 校验通过后一键启用）。
4. **出问题时**：到「日志」页导出脱敏日志，附上操作步骤反馈。

> 新主题不会自动覆盖正在启用中的旧槽位——一键启用已自动处理这一步；手动上传时请先切回内置或删除旧槽位。

---

## 🎛️ 模拟器：日夜默认 / A/B 对比 / 演示

### EXT281 日夜默认（N1）
- 打开模拟器时 EXT281 默认跟随手机本地时间：**19:00–07:00 为夜间（0）**，其余时间白天（1）。
- 一旦手动拨动「白天模式（EXT281）」开关，本次模拟器会话内保持用户选择（不再被时间覆盖）；关闭并重新打开模拟器后恢复跟随本地时间。
- 开关旁始终显示当前配色标签（「当前：白天配色 / 当前：夜间配色」）以及状态（「跟随本地时间 · 19:00–07:00 夜间」或「已手动选择」）。
- 演示视频以「开机动画」为第 0 幕，固定叙事幕（巡航/全屏/换挡/倒车/充电/来电/通话/音量/转向）后接主题探测到的底栏页幕（每页只出现一次），再以「夜间模式」（EXT281 白天 → 夜间 → 回到白天）与「回到驾驶舱」收尾；MP4 导出复用同一计划并烧录对应标题字幕。

### 开机动画与电源控制（build32）
- 主题载入成功后自动播放 `PROG_BOOT`（固件真实 2.80s 计时，VM 每帧推进 `NR_BOOT_TIME`），到时自动交接驾驶舱；「重新开机」与电源控制「开机」按钮会重置 VM 并重新播放。
- 开机播放期间画布底部显示「点击画面跳过开机动画」遮罩，点画布或「跳过」按钮立即跳到驾驶舱（重置主题状态，不残留半截开机画面）。
- 电源控制组：**开机**（播放开机动画）、**关机**（黑屏待机，不执行任何主题程序）、**待机充电**（`charging=1` + `standby_charging=1`，进入 `PROG_CHARGE` 待机充电态；主题无 `FLAG_HAS_CHARGE` 时显示占位文案）。
- 选项对齐 Python `render_frame(..., power_on=)` 语义：`powerOn` 仅表示是否处于开机（非待机）状态；`standby` / `standby_charging` 决定进入 `PROG_CHARGE`；`powerOff` 另用于关机黑屏。vm.js 在开机结束或跳过时通过 `bootComplete` 消息通知宿主清除遮罩。

### 档位与功率语义（build32）
- 档位选择器顺序固定为 **P R H A E D S X1 X2**，严格对应固件 ABI `NR_GEAR_ID`：0=P/H、1=A、2=E、3=D、4=S、5=X1、6=X2；R 仍通过 `EXT198 reverse_state`（`GEAR_ID` 保持 3、`READY=1`），`ready=1` 适用于 A/E/D/S/X1/X2。
- 每档功率/氮气语义：A 空挡无驱动功率（0 W）、E 低功率（0.55×）、D 正常（1.0×）、S 高功率（1.35×）、X1/X2 氮气档（额外 +800 W，`nos_pct=100`；X1 就绪 `nitro_act=0`，X2 触发 `nitro_act=1`）；R 为低速蠕行（0.5×）。
- ABI 目前只有 0..6 七个档位键，**没有 C/F 档**；代码在 `ThemeSimulatorGear` / `ThemeSimulatorBridge.telemetry` 预留扩展点，等待 Pure 确认真实映射后再接入，未自行发明映射。健康矩阵 `gear` 向量同步为 P/A/E/D/S/R/H/X1/X2（56 项）。

### 模拟器底栏探测（build32 通用化）
- 模拟器再硬编码「导航/音乐/设置/电量/电话」5 格；主题载入后由 `vm.js` 解析 NTM 程序表与 flags，并由 Swift Core `ThemeSimulatorDockProbe` 生成底栏条目：**仪表（驾驶舱）恒在，其余只列出主题程序表里真实存在的 modal 程序**（`PROG_MODAL_MSG/NAVI/PWR/MUSIC/TRIP/SET` 以及未知 ID 的通用「程序 N」页面），不存在的页面不生成假按钮，也不再有「该主题无此页面」占位胶囊。
- 顺序优先采用从主题包字节码文本绘制探测到的主题自身底栏顺序与中文标签（`PROG_LEFT_MENU` 优先，否则 `PROG_COCKPIT`；识别消息/訊息、导航/導航、电量/電量/功率/同步率、音乐/音樂、行程、设置/設定）；若无法探测则回退 ABI 规范顺序 `NR_DOCK_CURSOR` 0=MSG,1=NAVI,2=PWR,3=MUSIC,4=TRIP,5=SET（仅保留存在的程序）。程序表目录顺序是构建写入顺序，与底栏无关，不作为顺序依据。
- 例：EVA 包探测为 仪表/消息/导航/同步率/音乐/行程/设置（槽位 0..5）；Pure Minimal 包探测为 仪表/消息/导航/音乐/设置/电量（槽位 0..4，无电话/行程假条目）。电话/来电页由 `PROG_POPUP` + `FLAG_HAS_POPUP` 提供，仅当主题同时具备程序与 flag 时才进入演示来电/电话场景。
- 底栏光标状态保存在 Core `ThemeSimulatorState`（`dockEntries` / `dockCursor` / `activeDockEntryID`）：点击底栏条目直接打开；滚轮上/下循环移动光标、确认打开当前页、返回回到仪表；画布左右滑动复用同一输入注入路径（左滑=滚轮下/下一项，右滑=滚轮上/上一项，松手=确认打开），不另建平行逻辑。设置页滚轮移行/确认编辑、音乐页确认播放/暂停、来电响铃/通话中语义保持原有优先级。
- 演示视频的底栏页场景按探测到的页面顺序动态生成（含消息/行程/未知程序页；设置页保留行移动与数值翻转，音乐页推进进度，电量/同步率页显示电量）；来电响铃/通话中幕仅在主题有来电弹窗时出现，不再有独立电话页。MP4 导出复用同一动态步骤计划。

### 设置页编辑脉冲与共享设置目录（build32）
- 固件 `SET_DEFS`（20 行 × 4 类）提取到共享资源 `App/Resources/Simulator/settings_defs.json`（单一事实来源）：Swift `ThemeSimulatorSettingsCatalog`（模拟器设置面板）解码该 JSON，`ThemeSimulatorEngine` 在页面启动时把它注入 vm.js（`setSettingsCatalog`）供 VM 的 `EXT_SET_ROW_*` / `DYN_SET_ROW_*` 使用；健康矩阵共用同一 `Simulator` 资源目录。
- 类目与行号与固件完全一致（`EXT_SET_CAT`/`EXT_SET_ROW`/`EXT_SET_ROW_IN_CAT` 对应 cat3 仪表设置全局行 14/16/17/19，即类内第 0/2/3/5 行）。
- 「编辑」按钮不再只是切换本地开关：点击后递增 `settingsEditPulse` 令牌，经桥接选项 `setEditPulse` 送入 vm.js；VM 将令牌变化转为 `set_edit=1` 保持恰好一帧（主题在 `EXT_SET_EDIT` 上升沿触发），下一帧恢复 `set_edit=0`，等价于 Python sweep 的 `set_edit=1` 一帧后 `0`。
- 设置面板底部显示当前行的一行提示：`编辑将向主题发送确认脉冲 · <settings_defs.json 中的行语义>`（通用机制，不硬编码主题名；例如 背景风格 → 确认主色调语义，氮气触发延时 → 确认副色调语义）。
- 使用 Pure Minimal 包逐帧验证：背景风格编辑 → 主色调（齿轮/Dock 卡片等）橙→红；氮气触发延时 → 副色调（SYNC 百分比）青→蓝；主题风格 → 外观深色↔浅色整屏切换；退出设置 → 胎压开关翻转。

### 场景预设（build35）
- 模拟器控制区新增「场景预设」面板：点击预设一键还原整个模拟器场景（单次状态赋值整帧应用，不会出现半帧混合）。
- 内置 4 个预设（始终存在、不可删除/重命名）：**夜间通勤**（EXT281=0 夜间、D 档 42 km/h、电量 64%、多云）、**高速巡航**（X2 104 km/h、电量 78%）、**充电中**（充电中、0 km/h、电量 45%）、**来电响铃**（EXT285=1 响铃与来电弹窗）。
- 「保存当前为预设」记录档位、车速、电量、天气与 EXT281 日夜、充电、来电/通话计时、底栏页面、设置类目/行/编辑态与数值、音乐播放/进度、转向/双闪/远光、READY、音量、电源状态与胎压胎温等；用户预设长按可重命名、删除或导出 JSON，内置预设仅可导出。
- 预设保存在 `Application Support/MiOSFlasher/simulator-presets.json`；支持通过系统分享导出 JSON 文件、从文件导入（导入项一律作为用户预设，格式无效的 JSON 会被拒绝）。
- 主题探测的底栏布局属于当前主题，不随预设保存；开机/编辑脉冲等单调令牌与一次性按键事件同样不写入预设，应用时保留当前值。

### A/B 对比（N2）
- **入口**：
  - 任意内置 / 本机主题卡片的 `⋯` 菜单 → 「与…对比」，选择主题 B；
  - 模拟器内「A/B 对比」卡片 → 「对比 · 选择主题 B」，可随时「更换 B」或「退出对比」。
- **同步驱动**：两侧各运行一个离线 WKWebView 引擎，使用同一份 `ThemeSimulatorState` 锁定步进；车速/档位/电量/天气/日夜、演示视频、底栏页面切换、输入注入、手势驾驶都会同时驱动左右两侧。
- **分隔线**：画布中间为可拖动分隔线（左 A / 右 B）。靠近分隔线手柄（左右各 24pt 命中区）时手柄优先接管拖动，不触发手势驾驶；其他区域上下拖动/滑动/长按照常工作。拖动分隔线不会改变遥测，也不会打断演示。
- **性能降级**：当双引擎持续掉帧（最近 10 次宿主节拍平均低于 20fps）时，自动暂停 B 引擎并改用 15fps 固定步长（dt = 1/15s）的 `captureFrame` 帧捕获渲染 B 侧，A 侧继续实时渲染；卡片内会提示当前处于性能降级。
- 对比完全离线运行，不连接车辆或网络。

### 演示视频 60fps 选项（build35）
- 导出面板新增「导出帧率」选择：**30 fps / 60 fps，默认 60 fps**，选择持久化到 `UserDefaults`（`mios.videoExport.fps`，演示视频与路测合成视频共用）；30 fps 标注「文件更小 · 导出更快」。
- 帧率贯穿端到端：拆解计划 `TourVideoPlan(fps:)` 的帧间隔 `dt = 1/fps` 驱动模拟器固定步长与 `PreviewTour.tick(dt:)`，`frameCount = round(时长 × fps)`（默认 17 幕 52 秒：60 fps → 3120 帧，30 fps → 1560 帧），AVAssetWriter 以所选 fps 为时间刻度写入每帧 PTS。
- 验证：Core 单测断言两种帧率的 `frameCount = 时长 × fps`；`TourVideoFileProbe` 读回导出文件的 AVAsset 轨道 `nominalFrameRate` 与逐帧解码计数（DEBUG 环境变量 `MIOS_TOUR_EXPORT_PROBE=both` 可用真实导出器导出 1 秒短片并以真实主题帧验证）。
- 导出面板实时显示所选帧率、帧数、时长与分辨率（如 60 fps · 3120 帧 · 52.00 秒 · 854 × 480 @ 60 fps）。

### 导出视频保存到相册（build32）
- 演示 MP4 导出完成页新增「保存到相册」按钮：使用 `PHPhotoLibrary` 仅申请 `.addOnly` 添加权限（Info.plist `NSPhotoLibraryAddUsageDescription`：「用于将导出的主题预览视频保存到相册」），不读取相册内容。
- 保存成功 / 失败显示 toast；权限被拒绝时弹出引导弹窗，点「去设置」跳转系统设置中本 App 的相册权限页。
- 原有的「分享 / 保存」系统分享面板保留；遥测回放目前不产出视频文件，因此保存到相册入口仅在演示 MP4 导出完成页（二维码卡片同样复用该相册保存能力）。

---

## 🔍 刷前车辆体检（N3）

在以下操作确认前运行只读体检（`VehicleHealthSupport.swift` + Core `VehicleHealthCheck.swift`）：

- 手动刷机「开始刷机」；
- 一键刷机流水线「确认开始刷机」；
- 主题卡片 / 本机主题文件「一键启用」。

**检查项与数据来源**

| 检查项 | 来源 | 说明 |
| --- | --- | --- |
| TFT 固件版本 | BLE 只读版本寄存器探测 | 必须为 2.5.15 (0x025F) |
| 车辆电量 | F6 probe 管线候选寄存器（仅应答者） | <10% 对固件刷写为红色硬阻止；10–19% 黄色警告 |
| BLE 链路质量 | 实时 `readRSSI()` | ≥ -70 dBm 正常；更弱为黄色警告（从不红色） |
| 车辆 SN 一致性 | 已连接 SN vs 目标 SN | 不一致为红色硬阻止；缺失为未验证 |
| 当前激活槽位主题 | 只读主题目录（已有缓存或 Wi-Fi 就绪时读取） | 仅显示；读取不到为未验证 |
| 充电状态 | F6 probe 管线候选寄存器 | 固件刷写未充电为黄色警告；主题启用仅提示 |

**判定规则**

- **绿色（正常）**：全部项验证通过，可直接确认继续。
- **黄色（警告 / 未验证）**：未验证项标记为「未验证」，绝不硬阻止；必须勾选「我已核对以上警告 / 未验证项，仍要继续」并点击「仍要继续」才会执行原操作。
- **红色（异常，阻止）**：只针对硬事实——TFT 版本不是 2.5.15、已连接 SN 与目标 SN 不一致、固件刷写时电量 <10%。界面给出阻止原因，继续按钮禁用。
- 所有体检读取均为只读，绝不写入车辆寄存器；体检逐项结论会写入日志，并随「日志」页导出 `.txt`（`[刷前体检]` / `[启用前体检]`）。

---

## 🎮 画布手势与输入注入

### 画布手势（F10）
- **上下拖动**：向上加速 / 向下刹车，带平滑惯性（加速 48 km/h/s、刹车 96 km/h/s；240pt 拖动约对应 0–120 km/h 全量程）。
- **左右滑动**：在驾驶舱上移动底栏光标（左滑=下一项/滚轮下，右滑=上一项/滚轮上），**松手发送确认事件打开所选页面**；与输入注入共用同一 VM 输入寄存器路径。
- **长按**：切换双闪。
- 手势写入与滑块相同的 `ThemeSimulatorState`，滑块始终权威并实时反映手势结果；首次进入画布会显示可关闭且记住的提示条；手势算作交互，会暂停正在播放的演示。

### 输入注入事件（W4）
模拟器「输入注入（车把按键）」面板向 VM 输入路径注入以下事件，同时通过 opts 传入并映射到主题 VM 扩展寄存器：

| 事件名（rawValue） | code | VM 寄存器 | VM 读取 |
| --- | --- | --- | --- |
| `wheel_up` | 1 | `EXT_INPUT_EVENT (287)` / `EXT_INPUT_COUNT (288)` / `EXT_INPUT_LAST (289)` | `input_event` / `input_count` / `input_last` |
| `wheel_down` | 2 | 同上 | 同上 |
| `confirm` | 3 | 同上 | 同上 |
| `back` | 4 | 同上 | 同上 |

宿主按键语义：
- **设置页**：滚轮上/下移动行；编辑态下滚轮调整当前行数值；确认进入/退出编辑；返回退出编辑或回到仪表。
- **来电响铃（EXT285=1）**：滚轮下接听 → 通话中；滚轮上拒接 → 空闲。
- **通话中（EXT285=2）**：确认挂断；滚轮上/下调音量（EXT137 音量 HUD）；返回结束通话。
- **音乐页**：确认播放/暂停；滚轮上/下切歌（进度 ±15 秒）；返回回到仪表。
- **主题探测底栏（驾驶舱/通用页）**：滚轮上/下循环移动底栏光标（驾驶舱上仅高亮 `NR_DOCK_CURSOR` 槽位不打开页面），确认打开光标所选页面，返回回到仪表；画布左右滑动发送同一滚轮/确认事件。
- **无探测底栏（旧状态）**：确认打开设置页；返回回到仪表。

---

## 📤 分享主题（build32）

纯主题分享，完全在 App 内完成，无需账号；不提供局域网传输 / 本地 HTTP 服务，接收端始终只走 HTTPS。

### 入口

- 「主题」页本机主题卡片 `⋯` 菜单 → **分享主题**（内置主题卡片 `⋯` 菜单同样提供）；
- 模拟器顶部栏分享按钮（分享当前已加载主题）。

### 分享面板三种模式

1. **上传分享**：把当前 `.ntm` 上传到匿名公共直链主机，成功后生成二维码卡片。
2. **粘贴直链**：填写 HTTPS 直链（可选 `sha256` 与主题名），不上传文件，直接生成同样的二维码卡片。
3. **最近分享**：本地保存最近 50 条分享记录（主题名、线路、直链、SHA-256、时间、有效期说明），支持重新显示二维码 / 复制深链 / 复制直链 / 删除 / 清空。

### 上传线路（匿名、无需账号）

| 线路 | 端点 | 返回直链域名 | 有效期（UI 如实标注） |
| --- | --- | --- | --- |
| `catbox` | `https://catbox.moe/user/api.php`（multipart：`reqtype=fileupload`, `fileToUpload=<file>`） | `files.catbox.moe` | 标注永久保存（匿名主机仍可能随时清理） |
| `filebin` | `https://filebin.net/{bin}/{filename}`（原始字节 POST，`application/octet-stream`；bin 为 `miosflasher-{slug}-{hash8}`） | `filebin.net`（下载 302 跳 `storage.filebin.net`） | 临时保存，**6 天后自动过期** |
| `uguu` | `https://uguu.se/upload`（multipart，文件字段 `files[]`） | `h.uguu.se` 等 `*.uguu.se` | 临时保存，**约 3 小时后自动过期**（短时效 · 未验证国内可达） |

- 线路选择：**自动**或指定单条线路。自动模式默认**冗余上传**（可关）：catbox 与 filebin 同时上传，二维码深链带主链 `url` + 备用链 `alt`（可多条）；双链均失败才回退 uguu。关闭冗余时按 catbox → filebin → uguu 顺序回退。界面逐线路显示等待中 / 上传中百分比 / 成功直链 / 失败原因（服务端状态文案，如「catbox 服务异常（HTTP 500），已自动切换下一线路」），支持取消上传。build35 起移除 litterbox（服务端持续 500/412）与 0x0.st（已停服）；pixeldrain 需 API key、tmpfiles 无直链、x0.at 停服、bashupload/fars.ee 不可用，均未采用。
- 响应校验：catbox 必须 HTTP 200 且正文是单行 HTTPS 直链、域名为 `files.catbox.moe`；filebin 必须 HTTP 200/201 且响应 JSON 的 `file.bytes` 与上传字节数一致；uguu 必须 HTTP 200/201 且响应 JSON `files[0].url` 为 `*.uguu.se` 的 HTTPS 直链、大小一致。HTML、错误文案、非 HTTPS、错误域名、大小不符均判失败并尝试下一线路。
- 接收端多链回退：按主链 → 备用链顺序逐条下载（每条链若为 GitHub 直链，先试 jsDelivr 镜像 `cdn.jsdelivr.net/gh/{user}/{repo}@{branch}/{path}`，原链作备用），任一链成功且 SHA-256/NTM1 校验通过即进入确认导入；全部失败才报错并逐条列明主机与原因。旧二维码（单 `url`）完全兼容。filebin 下载跟随 302 重定向到 `storage.filebin.net`，SHA-256 硬校验不变。
- 粘贴直链模式：GitHub `blob`/`raw` 与 `raw.githubusercontent.com` 链接自动附 jsDelivr 镜像备用链（接收端优先镜像下载）。
- 上传文件名固定为 `<slug>-<sha256 前 8 位>.ntm`（slug 清洗为小写字母/数字/下划线/连字符，最长 32 字符，空则 `theme`）。
- **诚实说明**：上传到匿名公共直链主机后，任何拿到链接的人都能下载；匿名主机可能随时删除文件。catbox 标注永久、filebin 6 天过期、uguu 约 3 小时过期（短时效 · 未验证国内可达）；长期分享请自行托管 HTTPS 直链并使用粘贴模式。

### 二维码卡片

- 使用 `CIQRCodeGenerator` 生成二维码并渲染整张卡片：EVA 橙 `#FF7A1A` + NERV 青 `#22D3EE` 双色体系，适配浅色 / 深色主题；卡片包含主题名、大小、SHA-256 短值、二维码、线路与有效期说明。
- 卡片动作：**保存到相册**（仅申请相册添加权限）、**系统分享**（深链 + 卡片图片）、**复制链接**（`miosflasher://theme?...` 深链）、**复制直链**（HTTPS 直链）。
- 二维码内容为 `miosflasher://theme?url=<enc>&sha256=<hex>&name=<enc>`；接收方校验 SHA-256 与 NTM1 后仍需手动确认导入。

## 🔗 深链与二维码格式（W3 + build32）

- 深链格式：`miosflasher://theme?url=<enc>&sha256=<hex>&name=<enc>`
  - `url`（必填）：目标 `.ntm` 的 HTTPS 直链（需百分号编码）；
  - `sha256`（可选）：64 位十六进制 SHA-256（大小写不敏感，也接受 `sha256:` 前缀）；格式非法直接拒绝解析；
  - `name`（可选）：主题名（百分号编码），用于接收页头部展示；
  - **向后兼容**：旧版仅含 `url` 的深链仍可正常解析与导入；空 `sha256` / `name` 视为未提供；
  - 仅接受 `https://`，`http://`、`file://`、`data:` 等一律拒绝并给出原因。
- 处理流程：扫码相机（本地识别，不上传画面）或 `onOpenURL` 收到链接 → 解析载荷 → HTTPS 下载（**上限 1,048,576 + 65,536 = 1,114,112 字节，即 1088 KB**，Content-Length 与实收字节双重检查）→ 若链接带 `sha256` 则先比对（不匹配硬拒绝并提示「文件校验失败：SHA-256 不匹配，已拒绝导入」）→ NTM1 包校验 → 展示分享名称（如有）/ 主题名 / slug / SHA-256 / 大小 → **只有用户点击「确认导入」** 才保存到 Documents；绝不自动启用、上传或刷写。无效包会展示真实校验失败原因。
- 分享端可用「分享主题 → 粘贴直链」或「上传分享」生成上述深链二维码；接收端不提供任何本地 HTTP 服务，始终只通过 HTTPS 下载。

---

## 📈 遥测录制 / 回放 / 副仪表（诚实限制）

- **只读探测管线（F6）**：连接并认证车辆后，先对候选寄存器表（车速、档位、电量、转向/双闪/大灯、充电、电压、电机温度、里程、小计里程）逐个做普通读取探测，记录应答者清单；之后录制/实时模式只轮询已验证的寄存器。**任何模式下都绝不写入车辆寄存器。**
- **录制**：时间线 JSON（带时间戳采样 + 已验证寄存器 manifest + 车辆 SN），保存在 `Documents/Recordings/*.json`，schema 1，最多 108,000 个采样（5Hz 采样约 6 小时）。UI 明确标注「驻车演示 / 录制，骑行中请勿操作手机」。
- **回放**：模拟器回放页支持 1x / 2x / 4x 倍速、拖动进度条、循环；仓库内置 24 秒合成示例录制（起步/巡航/转向/充电），无车也能体验。若录制带 GPS 轨迹，画布右下角显示地图路线与同步移动标记。
- **实时副仪表（W1）**：横屏全屏模拟器，由实时只读 BLE 遥测驱动当前主题，画面带「驻车演示 · 实时只读遥测」水印，需要已连接并认证车辆。
- **GPS 路测轨迹（W2）**：录制时可同步记录 GPS；前台定位使用「使用期间」授权；后台记录仅在用户主动开启且授予「始终」定位后运行，会明显增加耗电。
- **诚实限制**：
  - 候选寄存器地址是尽力而为的启发式表，不同车型/固件可能只应答部分项；未应答字段不会出现，也不会猜测或写入；
  - 实时副仪表受 BLE 轮询延迟限制，不是实时 CAN 总线；
  - 地图 + 仪表合成 MP4 视频**推迟到 build31**；build30 已交付内置同步回放页（地图浮层跟随回放时钟）。
- **音乐页 W5 探测结论**：全量检索 `vm.js` / NTM ABI 后确认不存在频谱 / 电平 / 节拍 / 低音等实时音频寄存器——`EXT_*` 只有 `MUSIC_HAS_LYRIC (129)` 与歌词文本源，`NR_*` 只有音乐连接/播放/进度/时长/比例（24...28），内置主题也只读进度与歌词。因此音乐页只做实时进度推进 + 播放/暂停 + 拖动，不接入麦克风或本地音频电平（无寄存器可消费，接入只会空耗权限与电量）。

---

## ⬆️ 应用内更新检查（build31）

更新检查和下载逻辑在 Core（`AppUpdate.swift`、`AppDownloadRoute.swift`），网络与 UI 在 App（`App/Net/AppUpdateSupport.swift`、`App/Views/AppUpdateViews.swift`），入口在「日志」页顶部分段 **运行日志 / 关于与更新**。

### 检查来源与回退顺序

1. **GitHub Releases API** 直连 `https://api.github.com/repos/Boos4721/MiOSFlasher/releases/latest`；
2. 同一 API 经可代理线路（`gh-proxy.com`、`cdn.gh-proxy.org`，URL 形式 `https://<proxy>/https://api.github.com/...`）；
3. `https://github.com/Boos4721/MiOSFlasher/releases/latest` 重定向 → 从最终地址解析 tag（避开 API 限流/配额），再按命名约定构造资产地址 `https://github.com/Boos4721/MiOSFlasher/releases/download/<tag>/MiOSFlasher-<上游版本>-build<N>-adhoc-hotspot.ipa`。

- tag 约定 `v<上游版本>-build<N>`：`<上游版本>` 为点分数字（如 `1.6.2`）作为 versionName，`N` 为正整数作为 versionCode。
- 发布 JSON 中的偏好资产为 `MiOSFlasher-<上游版本>-build<N>-adhoc-hotspot.ipa`（找不到精确名称时回退匹配同 build 的 `…-adhoc-hotspot.ipa`）；`browser_download_url` 只在与约定地址完全一致时才采纳，`digest`（`sha256:<hex>`）用于下载后校验。
- 比较规则：最新 build `N` 大于当前 `CFBundleVersion` 即视为有更新。
- 成功结果缓存 7 天（UserDefaults，含版本、摘要、标签与原始发布说明）；检查失败时显示缓存版本状态。
- 自动检查默认开启，**每次启动都会检查**（已移除 24 小时节流；仅受「自动检查更新」开关控制）；自动检查失败保持静默、不弹窗，手动「检查更新」不受限制。

### `update.json` 清单（build32）

每个 Release 额外上传 `update.json` 资产（与 IPA 同目录，可走相同下载线路）：

```json
{
  "versionName": "1.6.2",
  "versionCode": 32,
  "tag": "v1.6.2-build32",
  "releaseNotes": "更新内容摘要（前 6 行可读文本）",
  "minBuild": 32,
  "forceUpdate": false,
  "assets": [
    { "name": "MiOSFlasher-1.6.2-build32-adhoc-hotspot.ipa", "size": 12345678,
      "sha256": "<64 hex>", "downloadURL": "https://github.com/Boos4721/MiOSFlasher/releases/download/v1.6.2-build32/MiOSFlasher-1.6.2-build32-adhoc-hotspot.ipa" },
    { "name": "MiOSFlasher-1.6.2-build32-unsigned.ipa", "size": 12340000,
      "sha256": "<64 hex>", "downloadURL": "https://github.com/Boos4721/MiOSFlasher/releases/download/v1.6.2-build32/MiOSFlasher-1.6.2-build32-unsigned.ipa" }
  ]
}
```

- 检查流程：先解析最新 tag（API 直连/代理 → releases/latest 重定向），再按下载线路回退顺序请求 `https://github.com/Boos4721/MiOSFlasher/releases/download/<tag>/update.json`；清单有效且 tag/版本/SHA-256/大小/downloadURL 校验通过时**优先于 API 结果**。
- 清单缺失、解析失败或与目标 tag 不一致 → 回退 GitHub Releases API 的 asset `digest` 路径（仍可选 releases/latest 仅构造下载地址）。
- 清单提供摘要 → 下载后 SHA-256 **强制校验**，不一致直接拒绝保存并自动尝试下一线路；全部线路失败时提示切换线路重试。
- 清单与 API 均无摘要 → 下载后进入「无法校验完整性」确认态，必须由用户二次选择「仍然保留（自行承担风险）」或「删除未校验文件」，绝不静默通过；未确认前不提供分享入口。
- `minBuild > 0` 时低于该 build 的客户端强制更新；`forceUpdate=true` 等价于强制到该 Release 的 versionCode；与 Release 说明中的 `min-build:` / `[force]` 取较大值。
- CI：tag 构建在生成 Release 说明后由 `.github/scripts/update_manifest.py generate` 计算两个 IPA 的 SHA-256/大小并生成 `update.json`，随两个 IPA 一起作为 Release 资产上传（保留原有说明文件优先 `docs/release-notes-<tag>.md`、否则上游脚本生成的说明与资产哈希表）。
- 历史 Release 回填：在 Actions 手动运行 `Build IPA`，把 `backfill_tag` 填为已有 tag（如 `v1.6.2-build31`）；`backfill_update_manifest` 任务只下载该 Release 现有 IPA、计算 SHA-256、生成 `update.json` 并仅替换同名 `update.json` 资产（若已存在先删除该资产再上传），不触碰任何已有 IPA 资产，可安全重复执行。

### 强制更新标记（Release 说明约定）

在 GitHub Release 的正文里**单独一行**写入以下任一标记（可在列表项、加粗或行内代码中）：

- `min-build: N` —— 低于 build `N` 的客户端为强制更新；
- `[force]` —— 等价于 `min-build: <该 Release 的 build>`；两者同时出现取较大值。

当生效的最低 build 大于当前 `CFBundleVersion` 时，更新提示标记为强制更新：不提供「忽略此版本」，不可下拉关闭，只能「下载更新」或「稍后」（稍后会关闭本次提示，但忽略记录不生效，下次启动再次提示）。标记行不会出现在更新摘要里。

示例 Release 正文：

```markdown
## MiOSFlasher 1.6.2 (build 32)
- 修复 …
min-build: 32
```

### 下载线路与回退

| 线路 | 说明 |
| --- | --- |
| `github` | 直连 GitHub（不改写 URL） |
| `gh-proxy.com` | **默认**；代理 `github.com` / `raw.githubusercontent.com` |
| `github.tbap.top` | 备用代理 |
| `ghm.078465.xyz` | 备用代理 |
| `cdn.gh-proxy.org` | CDN 代理 |

- 用户可在「关于与更新 → 下载线路」或下载页内选择首选线路（持久化）；下载按「首选线路 + 其余线路按定义顺序」依次尝试。
- 代理 URL 构造：`proxyBase + "/" + 原始 GitHub URL`（只改写 `github.com` / `raw.githubusercontent.com`；其他 host 保持原样）。
- 分块下载带 150ms 进度节流、已收/总大小显示、大小上限（128 MiB，且不超过发布声明大小）、超限即中断与取消支持；单线路失败或 SHA-256 不符时自动尝试下一线路。
- 下载完成后计算 SHA-256：清单或发布 `digest` 提供摘要时必须一致（不一致则拒绝保存，该线路视为失败并自动回退/报错）；两者都未提供摘要时展示实际哈希并要求二次确认「无法校验完整性」。
- 保存到 `Documents/Updates/`（「文件」App → 我的 iPhone → MIOS Flasher → Updates 可见，保留最近 3 份 IPA），提供分享/导出入口。

### 自签说明（诚实文案）

下载的是 **adhoc-hotspot IPA**（仅带 `HotspotConfiguration` entitlement 的 ad-hoc 签名，或未重签状态），iOS **不允许 App 自动安装**任何 IPA。下载并校验后需用户自行用 Sideloadly / AltStore / SideStore / TrollStore 或自己的开发者证书签名安装；免费 Apple ID 签名 7 天过期需重签。App 只负责下载、校验、保存与展示哈希。

### 提示行为

- 更新提示卡片：新版本号（上游版本 + build）、更新内容摘要（跳过标题/表格/标记行，取前 6 行）、按钮「下载更新 / 稍后 / 忽略此版本」。
- 「忽略此版本」持久化被忽略的 build，之后同一 build 不再提示；更高 build 发布后照常提示。
- 强制更新：仅「下载更新 / 稍后」，无「忽略此版本」且不可滑动关闭；下次启动再次检查并提示。
- 手动检查已是最新时在「关于与更新」卡片显示「当前版本已是最新」；检查失败时显示失败原因或缓存版本。

---

## 🎨 内置主题自动更新（build35）

内置自制主题（当前为 `pure_minimal`，`pure_island` 为预留槽位，随包文件存在后自动激活）可在不发布新版 App 的情况下通过仓库 `main` 分支清单更新。逻辑在 Core（`BundledThemeUpdate.swift`），网络与界面在 App（`App/Net/BundledThemeUpdateSupport.swift`、`App/Views/BundledThemeUpdateViews.swift`）。

### 清单格式（`builtin-themes/<name>.json`）

```json
{
  "name": "pure_minimal",
  "title": "简约 · pure_minimal",
  "version": "20261221-684000",
  "size": 684000,
  "sha256": "b3295581a4044c3e0271011d4b422da701b6a088084e84127a8111d0191b1505",
  "crc32": "0xee4e4f7d",
  "url": "https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/builtin-themes/pure_minimal.ntm"
}
```

- 清单固定地址 `https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/builtin-themes/<name>.json`，通过 App 下载线路（首选线路 → 其余线路按定义顺序，代理规则同应用更新）拉取并回退；`url` 必须与固定 `main` 分支主题包地址完全一致，否则整份清单拒绝。
- 有更新判定：清单 `sha256` 与当前生效主题（沙盒更新优先，其次内置副本）的 SHA-256 不同。
- 下载 `.ntm` 同样走线路回退；下载完成后强制校验 **大小 + SHA-256**（不一致硬拒绝并尝试下一线路）、**CRC32** 与 **NTM 包结构**；全部通过才写入沙盒 `Application Support/MiOSFlasher/BundledThemeUpdates/<name>.ntm` 与 `<name>.json` 元数据。沙盒副本损坏/元数据损坏时自动回退内置副本。
- 主题解析（主题卡大小与版本、模拟器/演示视频/体检/A-B 对比/遥测回放/分享，一键启用与手动上传）均优先使用校验通过的沙盒更新副本。
- 主题卡显示 `内置 v<version>` 或 `已更新 v<version>`；发现更新时显示「更新可用」徽标，点击即下载并显示进度；「日志 → 关于与更新」中应用更新卡片旁提供「检查主题更新」入口。
- 启动时自动检查（与「应用更新」共用「自动检查更新」开关；每次启动检查，失败静默不弹窗）；发现更新弹出主题更新提示（立即更新 / 稍后 / 忽略此版本）。「忽略此版本」按主题分别持久化：同一版本不再提示，更高版本仍会提示。

### 发布内置主题更新

1. 替换 `builtin-themes/pure_minimal.ntm`；
2. 更新 `builtin-themes/pure_minimal.json` 的 `version`（约定 `<yyyyMMdd>-<size>`）、`size`、`sha256`、`crc32`（`url` 保持固定 `main` 分支地址）；
3. 同步更新 `builtin-themes/builtin-themes.json` 索引中对应条目的 `version` / `size` / `sha256` / `crc32`；
4. 在 `Packages/MiOSFlasherCore` 运行 `swift test`：一致性测试会校验清单与仓库内 `.ntm` 的 size/SHA-256/CRC32 逐项匹配，不匹配会直接失败（CI 同样执行）；
5. 提交到 `main` 分支。App 下次启动（或手动「检查主题更新」）即可通过清单发现并下载更新，无需重新发版 App。

---

## 🔄 自动同步上游

本仓库的固件与主题资产来自上游 [ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) 的 Release APK，同步全自动：

1. `sync-upstream` 工作流每天检查上游最新 Release；
2. 发现新版本 → 下载 APK → 提取 `assets/` 中的固件与三套主题 → 计算 SHA-256 更新清单；
3. 跑全量协议测试（含新固件校验用例，**任何失败或跳过都会中止发布**并开 Issue）；
4. 测试全绿 → 提交、打 tag `v<上游版本>-build<N>` → 构建两个 IPA 与 `update.json` 清单 → 发布 Release，说明中附上游版本与资产哈希表。

仓库 Git 历史**不包含**第三方固件/主题二进制；CI 构建时临时从上游下载并打入 IPA。你也可以按下面「自己编译」用本地资产构建。

---

## 🛠 自己编译

### 云端（推荐）

Fork 本仓库后，在 Actions 里手动运行 `Build IPA`，或推送到 `main` / 打 `v*` tag 自动构建。产物即上面两个 IPA。

### 本地

```bash
brew install xcodegen
xcodegen generate
open MiOSFlasher.xcodeproj
```

- scheme `MiOSFlasher`：默认配置，不含 Hotspot entitlement，免费 Team 可直接编译真机包；
- scheme `MiOSFlasher-Hotspot`：含 Hotspot entitlement，需付费账号并在 App ID 开启对应 capability，仓库不硬编码任何个人 Team ID。

只跑协议层测试（纯 Foundation，macOS / Linux 均可）：

```bash
cd Packages/MiOSFlasherCore
swift test
```

---

## 🧩 项目结构

```
App/                          SwiftUI App（刷机 / 主题 / 文件 / 日志）
  AppModel.swift              业务编排：状态机、操作互斥、流水线
  BLE/                        CoreBluetooth GATT + Encryption2 会话
  Net/                        OTA / MTH1 通道、热点加入、应用内更新检查与下载
  Simulator/                  NTM 主题模拟器（离线 JS VM + WKWebView、A/B 对比、演示导出）
  Telemetry/                  只读遥测录制/回放/副仪表/GPS
  Views/                      卡片式 UI、日夜主题、体检与分享面板（主题分享上传/二维码/历史）
Packages/MiOSFlasherCore/     纯协议核心（可独立测试）
  Sources/MiOSFlasherCore/    加密、帧格式、固件/主题校验、OTA、MTH1、车型识别
  Tests/                      协议与校验回归测试
.github/workflows/
  build-ipa.yml               构建两种 IPA + 发布 Release
  sync-upstream.yml           每日同步上游固件/主题
```

协议细节（BLE 帧格式、Encryption2、OTA、MTH1）见 [docs/PROTOCOL.md](docs/PROTOCOL.md)。

---

## ❓ 常见问题

**设备列表里看不到我的车？**
新版按 14 位序列号识别，不再依赖车型白名单；列表顶部有「显示全部设备」开关可兜底。找到后点「记住我的车」即可置顶。

**点「加入热点」没反应 / 让我手动连？**
你的签名不含 Hotspot 能力（免费账号常见）。按提示手动连接车机热点后回 App 即可自动继续，功能不受影响。

**刷机中途断了怎么办？**
重新连接后 OTA 支持断点续传；主题上传中断会从已确认偏移续传。不要在刷写中途断电仪表。

**主题上传后没生效？**
新主题不会覆盖启用中的槽位。用「一键启用」会自动处理；手动上传请先切内置或删旧槽位再激活新槽位。

**App 卡住 / 无响应？**
先导出日志再反馈。刷写类操作有互斥与超时保护，取消应在 3 秒内生效；若复现请附日志与步骤。

---

## 📜 免责声明

本项目是对公开 APK 的协议级互操作实现，不含任何厂商私有密钥或后端服务。刷机、改主题可能造成仪表无法启动或车辆功能异常，风险自负；请勿在行车状态下操作（主题服务本身也有行车锁）。

原 Android 项目与固件版权归其作者所有。Release 中的固件与主题资产来自上游对应版本的 Release，版本号与哈希见各 Release 说明。

## ❤️ 赞赏支持

如果这个项目对你有帮助，欢迎赞赏支持维护：

- **EVM 通用链地址**：`0xe7308b335feD762e57d557c2A9c825d29732D17A`

支持所有 EVM 兼容链（Ethereum / BSC / Polygon / Arbitrum / Base 等），请确认网络与资产后再转账。

## 🙏 致谢

- iOS 原版作者：[Wwwht123](https://github.com/Wwwht123/mios-flasher-ios)
- 固件与主题上游：[ampm801031-ux](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware)
- 本仓库维护：**Boos4721**

## 📄 许可证

本仓库新增代码以 MIT 许可证发布（见 [LICENSE](LICENSE)）；上游代码与资产的权利归其原作者所有，详见 [NOTICE](NOTICE)。

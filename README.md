# MiOSFlasher · iOS

**九号 TFT 2.5.15「米系」仪表固件 / NTM 主题刷写器（iOS 版）**

[![Build IPA](https://github.com/Boos4721/MiOSFlasher/actions/workflows/build-ipa.yml/badge.svg)](https://github.com/Boos4721/MiOSFlasher/actions/workflows/build-ipa.yml)
[![Latest Release](https://img.shields.io/github/v/release/Boos4721/MiOSFlasher?label=release)](https://github.com/Boos4721/MiOSFlasher/releases)
![Platform](https://img.shields.io/badge/platform-iOS%2015%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6-orange)
![Upstream](https://img.shields.io/badge/upstream%20firmware-v1.6.2-blue)
[![Theme Market](https://img.shields.io/badge/theme%20market-themes%2F-orange)](themes/README.md)
[![Web Editor](https://img.shields.io/badge/web%20editor-online-2ea44f)](https://ntm-theme-editor.boos6.workers.dev/)

把 Android 版 MiOS Flasher（`com.mios.flasher`）**完整逆向后重写为 Swift / SwiftUI 的 iOS 实现**：BLE Encryption2 认证、固件 OTA、NTM 主题管理与 Android 原实现逐字节一致，云端自动编译产出可自签的 IPA。在此之上增加了**主题市场、只读车况页、路测数据看板、带通知场景的主题模拟器**，以及配套的[网页主题编辑器](https://ntm-theme-editor.boos6.workers.dev/)（浏览器里改主题、分享只读预览）。

| 简约 · Pure Minimal（市场） | ktm_990（市场） |
| --- | --- |
| ![Pure Minimal 预览](themes/pure_minimal/preview.png) | ![ktm_990 预览](themes/ktm_990/preview.png) |

> ⚠️ 刷机有风险。操作前请确认仪表 TFT 版本为 **2.5.15（0x025F）**，并保证车辆静止、电量充足。仅供自己车辆的固件升级与主题维护使用。

> 致谢：iOS 原版作者 [Wwwht123](https://github.com/Wwwht123/mios-flasher-ios) · 固件与主题上游 [ampm801031-ux / ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) · 本仓库维护：**Boos4721**

---

## ✨ 功能一览

### 刷机
- **一键刷机流水线**：连接 → 自动登录 → 读取车机 Wi-Fi → 自动加入热点 → 校验固件 → 刷前体检 → 刷前确认 → 分阶段刷写 → 冷却 → 重连验证版本，全程自动，仅在配对按键与刷前确认时停下等你。
- **刷前只读车辆体检**：手动刷机 / 一键刷机 / 一键启用主题确认前，先只读核对 TFT 版本（2.5.15 硬门槛）、BLE 链路 RSSI、已连接 SN 与目标 SN 一致性、当前激活槽位主题、充电状态（build46 起不再用电量读数拦截刷写，充电中仍会警告）；只读取已验证寄存器，未验证项标记「未验证」且绝不硬阻止；红色仅限硬事实（TFT 版本不符、SN 不一致），黄色警告/未验证需勾选显式确认；结果逐项写入可导出日志。
- **刷机中断守卫**：刷写/主题上传期间关闭自动锁屏，离开页面需二次确认；监听前后台与电量，切后台/锁屏/低电量时显示警告横幅并记日志；完成/失败发本地通知。文案如实说明 iOS 无法阻止锁屏/来电中断。
- **固件包深度校验**：D2X5 四分区 + MD5 + 结构校验，坏包刷不进去；**TFT 2.5.15 硬门槛**，版本不对直接拦下。
- **断点续传 + 提交恢复**：OTA 中断可续、进度单调不回退；主题上传在提交阶段断开时自动重连并按 slug/体积/CRC 核对槽位目录，结果分级提示（已写入待启用 / 未写入可重试 / 无法确认），不会盲目重传覆盖。

### 主题与主题市场
- **主题市场（build44）**：App「主题」页内置市场，浏览社区主题（预览图/作者/体积/版本），模拟器预览后导入或一键刷入；市场数据托管在本仓库 [`themes/`](themes/README.md)，新主题上架无需等 App 发版。当前上架：**简约 · Pure Minimal**（Boos4721）、**ktm_990 v1.0.2**（douyin哈哈哈哈哈）。
- **打开自动刷新（build47）**：每次打开市场先缓存秒开，再强制拉取最新索引；新主题标「新」、版本或校验变化标「已更新」，刷新失败保留旧列表并提示离线缓存。
- **多镜像竞速下载（build47）**：主题文件、索引与预览图走 7 条镜像链（jsDelivr 三节点 / gh-proxy / GitHub raw 等）并行竞速，先完成且通过 SHA-256 / CRC32 / 体积 / NTM 结构校验的链胜出，其余自动取消；下载显示进度与速度。校验标准不因竞速降低。
- **一键启用主题**：先过只读车辆体检并显式确认，再自动切内置 → 上传 → 激活新槽位 → 验证，不用手动腾槽位。
- **本地主题文件管理**：导入、重命名、分享、删除 `.ntm`，导入即校验；主题卡片显示模拟器渲染的真实帧预览。
- **分享主题与扫码导入**：主题可生成二维码卡片（匿名直链上传 catbox / filebin / uguu 冗余双链，或粘贴 HTTPS 直链）；对方扫码 / 从相册选二维码图 / 打开 `miosflasher://theme?...` 深链即可导入，带 SHA-256 时强制比对、不匹配硬拒绝，显式确认后才导入，绝不自动刷写。
- 内置上游 EVA / BMW / KTM 主题随上游固件同步；自制主题不再随包内置，统一从市场获取。

### 主题模拟器
- **真字节码离线模拟器**：刷之前先在手机上预览驾驶舱、Boost、换挡、倒车、充电、来电（响铃/通话双态）、导航、音量 HUD、底栏功能页与夜间模式；可调车速、档位（P/R/H/A/E/D/S/X1/X2）、电量、天气、昼夜等遥测，载入自动播放开机动画，支持滚轮/确认/返回输入注入与画布手势驾驶。
- **通知与报警场景（build48）**：「通知与报警」卡逐项开关胎压报警、电池高温报警、电机过热/故障、ABS 故障、整车故障码、低电量、保养提醒、边撑未收起、龙头锁未解锁，映射与固件 ABI 一致（消息槽 + 顶部弹窗 + 指示灯），来电弹窗优先于报警弹窗；一键预览巡游含胎压/高温/故障/提醒四幕（共 21 幕）。
- **一键预览与演示视频**：自动巡游全部场景，可导出 854×480 H.264 MP4（30 / 60 fps 可选、默认 60，可选烧录字幕，保存到相册）。
- **场景预设 / A/B 对比 / 主题体检**：一键保存还原遥测场景；双引擎同遥测左右分屏对比两个主题；一键跑共享向量矩阵检测空白帧、缺页与渲染异常（仅警告，永不阻止导入/刷写）。
- **EXT281 日夜**：打开时默认跟随手机本地时间（19:00–07:00 夜间），手动切换后本次会话保持选择。

### 车况与路测
- **只读车况页（build47）**：刷机页连接卡「查看只读车况」汇总连接/认证、车型与脱敏 SN、TFT/DIS/表盘/彩屏/中控版本、电量/仪表电量/电池电压/总容量/剩余容量/充电/电机温度、速度/档位/里程、灯光状态、当前激活主题与寄存器应答情况，附电量/电压历史小曲线。全程只读、绝不写寄存器；读不到或不合理的值显示「未读取」，不推算不补假值。
- **遥测录制 / 回放 / 副仪表 / GPS**：只读 BLE 探测后仅轮询应答寄存器并录制，模拟器 1x/2x/4x/循环回放（内置合成示例），横屏实时副仪表，路测可同步记录 GPS 轨迹。
- **路测数据看板（build47）**：单次汇总（里程来源标注、时长、最高/平均速、电量变化与 %/km 能耗估算、速度/电量曲线、档位分布）、历史多次对比；合成视频可附加片尾数据图表页。无数据明确标「无数据」，不编造数值。

### 连接
- **记住我的车**：保存序列号置顶标记，可选自动连接；按完整序列号认车，车型表之外的序列号也能识别（23DG 识别为 M3）。
- **自动加入车机热点**：读到 Wi-Fi 参数后自动连接（可关），连不上自动复制密码引导手动连接，连上后自动继续（能力与签名有关，见「一键热点与签名」）。
- **直连自愈（build45）**：缓存的外设直连失败时自动重新扫描发现并透明重试，不必先手动扫描；后台 GPS 录制已修复授权与后台模式问题（build45 重发版）。
- 配对密钥存 **Keychain**；瞬时失败不误删密钥，只有确认失效才清除。

### 其他
- **日夜主题**：跟随系统 / 浅色 / 深色三档，EVA 橙 + NERV 青双色体系。
- **应用内更新检查**：每次启动自动检查 GitHub Releases（可关），优先读 Release 的 `update.json` 清单（含双 IPA 的 SHA-256），多条下载线路自动回退，摘要不一致硬拒绝；IPA 仍需自签安装。
- **自动同步上游**：CI 每天检查上游固件新版，自动同步固件与主题、跑全量测试、发布新 Release。
- **日志可导出**：脱敏日志一键导出 `.txt` 分享（含刷前体检逐项结论）。

---

## 🎨 主题市场

App「主题」页内置主题市场：浏览社区主题（预览图/作者/体积/版本），模拟器预览后导入或一键刷入。市场数据托管在本仓库 [`themes/`](themes/README.md)：索引 `themes/index.json` 经 GitHub raw + jsDelivr 等多镜像竞速分发，**每次打开市场自动刷新**（新主题标「新」、更新标「已更新」），新主题上架无需等 App 发版。

| 主题 | 作者 | 说明 |
| --- | --- | --- |
| 简约 · Pure Minimal | Boos4721 | 极简仪表：大数字车速、C/F 档位档案、主副色调自定义、日夜双色（跟随车辆）、mac 风格自动隐藏 Dock、行程能耗与双态来电页 |
| ktm_990 v1.0.2 | douyin哈哈哈哈哈 | 橙黑赛道仪表：大字车速、黑白配色切换、ECF/EDS 档位、双轮胎压与 NOS 余量 |

**投稿入口**：Fork 本仓库 → 在 `themes/<slug>/` 放 `<slug>.ntm` + `preview.png`（854×480 真实渲染帧）+ `theme.json` → 把条目追加到 `themes/index.json` → 跑 `python3 themes/validate_themes.py` → 开 PR。CI（`validate-themes`）自动校验 NTM1 头、体积 ≤1 MiB、SHA-256/CRC32 一致性；给 AI agent 的投稿说明见 [`themes/AGENTS.md`](themes/AGENTS.md)，详见 [themes/README.md](themes/README.md)。App 内市场页也有「提交我的主题」入口直达投稿指南。

## 🖥️ 网页主题编辑器

**[ntm-theme-editor.boos6.workers.dev](https://ntm-theme-editor.boos6.workers.dev/)** —— 浏览器里打开 `.ntm` 即可编辑，无需安装：

- **编辑**：调色板颜色、静态文字（任意长短）、精灵图片替换、元素位置、添加署名（多条，文字/页面/字号/颜色/对齐/位置可调，缺字自动补字形、中文可）、Slug/标题；导出 `.ntm` 过严格校验（超 1 MiB 阻止导出）。
- **预览**：真字节码实时渲染，开机动画播放、滚轮切换模拟、点击选中元素定位编辑项、一键预览巡游；场景控件与 App 模拟器对齐（转向/双闪/氮气/巡航/回收/充电/来电/昼夜，以及胎压/电池高温等通知报警组）。
- **分享预览**：点「分享预览」上传当前主题生成链接，别人打开即**只读预览**（不能编辑导出），**链接 7 天有效**，过期自动失效。

编辑器导出的主题可导入 App 模拟器复核后再刷入；真机刷入前建议先在模拟器看一遍。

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
   - 点「开始刷机」或流水线「确认开始刷机」前，会先运行只读车辆体检清单（TFT 版本 / BLE RSSI / SN 一致性 / 当前槽位 / 充电状态）；绿色直接确认，黄色警告或未验证项需勾选显式确认，红色硬性异常会被阻止并给出原因；
   - 刷完等待冷却，App 会自动重连并验证新版本。
3. **换主题**：
   - 在「主题」页打开**主题市场**（自动刷新到最新列表）下载主题，或点已有主题的「一键启用」（先过只读车辆体检并显式确认）；也可以先点「模拟器」手动调参（含通知报警场景）、或点「一键预览」自动巡游全部场景；想改主题可用[网页编辑器](https://ntm-theme-editor.boos6.workers.dev/)编辑后导入；
   - 主题卡片 `⋯` 菜单选「与…对比」，或在模拟器内点「对比 · 选择主题 B」打开 A/B 分屏对比；
   - 也可以导入自己的 `.ntm` 文件（文件页导入 → 校验通过后一键启用）。
4. **看车况 / 路测**：连接后在刷机页点「查看只读车况」看版本、电量、容量与历史曲线；录制路测后在看板里看单次汇总与历史对比。
5. **出问题时**：到「日志」页导出脱敏日志，附上操作步骤反馈。

> 新主题不会自动覆盖正在启用中的旧槽位——一键启用已自动处理这一步；手动上传时请先切回内置或删除旧槽位。

---


## 🧪 真机验证状态

以下功能已通过单元测试与模拟器实拍，但**尚待真机（实车）验证**，使用时请留意并欢迎反馈：

- build47：市场多镜像竞速下载的实际耗时、打开自动刷新的「新 / 已更新」标记、只读车况页数值与仪表读数对照（乐干面只读寄存器语义未经真机确认，未应答字段会显示「未读取」）、路测看板里程/电量/档位与车辆对照、合成视频片尾数据页。
- build48：模拟器通知场景与固件真实报警呈现的一致性（指示灯/弹窗/消息页），以及真车触发真实报警时的主题呈现。
- build45/46 修复项：直连自愈、后台 GPS 录制、刷前体检不再用电量拦截——已在模拟与日志层验证，实车复测进行中。
- 网页编辑器导出包已过固件同规则严格校验，真机刷入验证进行中。

## 📖 详细说明（点击展开）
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

<details>
<summary><b>🎛️ 模拟器详解（通知报警 / 日夜 / 档位 / 底栏 / 预设 / A/B / 演示视频）</b></summary>


### 通知与报警场景（build48）
- 模拟器「通知与报警」卡逐项开关：胎压报警、电池高温报警、电机过热/故障、ABS 故障、整车故障码、低电量提醒、保养提醒、边撑未收起、龙头锁未解锁，另有全部关闭；按等级着色（红/琥珀/蓝）。
- 映射与固件 ABI 一致（与网页主题编辑器同表）：消息槽 `EXT_MSG 100–119`（kind 0=胎压 / 1=故障 / 3=边撑 / 4=龙头锁，level 0/1/2）+ 顶部弹窗 `EXT_POPUP 130–135`（src：TPMS=4、MCU=3、OBD/VCU=2、system=5）+ 指示灯（胎压错误 EXT186、故障码 EXT187、ABS EXT189=4 红色故障态、边撑 EXT184、龙头锁 EXT185）；胎压报警同时把前轮胎压降至 1.8 bar，低电量把电量压到 8%。
- 电池/电机高温与保养在 ABI 无专用位，按固件方式以故障消息 + 弹窗呈现。多项同时激活时弹窗显示最高等级一项（同级按优先级），**来电弹窗优先于报警弹窗**，挂断后自动恢复；消息页按等级与优先级列出全部活跃通知。
- 一键预览巡游在转向/双闪后新增胎压报警、高温报警（前半电池、后半电机）、故障报警（ABS + 故障码）、提醒通知（低电量 + 保养）四幕，共 21 幕 / 64 秒，演示视频导出同步包含通知幕。
- 验证范围：寄存器映射、弹窗仲裁与巡游幕有单元测试覆盖，主题弹窗标题经 JS VM 无头渲染实测；与固件真实报警呈现的一致性待真机验证（见「真机验证状态」）。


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
- 帧率贯穿端到端：拆解计划 `TourVideoPlan(fps:)` 的帧间隔 `dt = 1/fps` 驱动模拟器固定步长与 `PreviewTour.tick(dt:)`，`frameCount = round(时长 × fps)`（build48 起 21 幕 64 秒：60 fps → 3840 帧，30 fps → 1920 帧），AVAssetWriter 以所选 fps 为时间刻度写入每帧 PTS。
- 验证：Core 单测断言两种帧率的 `frameCount = 时长 × fps`；`TourVideoFileProbe` 读回导出文件的 AVAsset 轨道 `nominalFrameRate` 与逐帧解码计数（DEBUG 环境变量 `MIOS_TOUR_EXPORT_PROBE=both` 可用真实导出器导出 1 秒短片并以真实主题帧验证）。
- 导出面板实时显示所选帧率、帧数、时长与分辨率（如 60 fps · 3840 帧 · 64.00 秒 · 854 × 480 @ 60 fps）。

### 导出视频保存到相册（build32）
- 演示 MP4 导出完成页新增「保存到相册」按钮：使用 `PHPhotoLibrary` 仅申请 `.addOnly` 添加权限（Info.plist `NSPhotoLibraryAddUsageDescription`：「用于将导出的主题预览视频保存到相册」），不读取相册内容。
- 保存成功 / 失败显示 toast；权限被拒绝时弹出引导弹窗，点「去设置」跳转系统设置中本 App 的相册权限页。
- 原有的「分享 / 保存」系统分享面板保留；遥测回放目前不产出视频文件，因此保存到相册入口仅在演示 MP4 导出完成页（二维码卡片同样复用该相册保存能力）。

---


</details>

<details>
<summary><b>🔍 刷前车辆体检</b></summary>


在以下操作确认前运行只读体检（`VehicleHealthSupport.swift` + Core `VehicleHealthCheck.swift`）：

- 手动刷机「开始刷机」；
- 一键刷机流水线「确认开始刷机」；
- 主题卡片 / 本机主题文件「一键启用」。

**检查项与数据来源**

| 检查项 | 来源 | 说明 |
| --- | --- | --- |
| TFT 固件版本 | BLE 只读版本寄存器探测 | 必须为 2.5.15 (0x025F) |
| BLE 链路质量 | 实时 `readRSSI()` | ≥ -70 dBm 正常；更弱为黄色警告（从不红色） |
| 车辆 SN 一致性 | 已连接 SN vs 目标 SN | 不一致为红色硬阻止；缺失为未验证 |
| 当前激活槽位主题 | 只读主题目录（已有缓存或 Wi-Fi 就绪时读取） | 仅显示；读取不到为未验证 |
| 充电状态 | F6 probe 管线候选寄存器 | 固件刷写未充电为黄色警告；主题启用仅提示 |

**判定规则**

- **绿色（正常）**：全部项验证通过，可直接确认继续。
- **黄色（警告 / 未验证）**：未验证项标记为「未验证」，绝不硬阻止；必须勾选「我已核对以上警告 / 未验证项，仍要继续」并点击「仍要继续」才会执行原操作。
- **红色（异常，阻止）**：只针对硬事实——TFT 版本不是 2.5.15、已连接 SN 与目标 SN 不一致（build46 起电量读数不再作为拦截项）。界面给出阻止原因，继续按钮禁用。
- 所有体检读取均为只读，绝不写入车辆寄存器；体检逐项结论会写入日志，并随「日志」页导出 `.txt`（`[刷前体检]` / `[启用前体检]`）。

---


</details>

<details>
<summary><b>🎮 画布手势与输入注入</b></summary>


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


</details>

<details>
<summary><b>📤 分享主题（上传线路 / 二维码）</b></summary>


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


</details>

<details>
<summary><b>🔗 深链与二维码格式</b></summary>


- 深链格式：`miosflasher://theme?url=<enc>&sha256=<hex>&name=<enc>`
  - `url`（必填）：目标 `.ntm` 的 HTTPS 直链（需百分号编码）；
  - `sha256`（可选）：64 位十六进制 SHA-256（大小写不敏感，也接受 `sha256:` 前缀）；格式非法直接拒绝解析；
  - `name`（可选）：主题名（百分号编码），用于接收页头部展示；
  - **向后兼容**：旧版仅含 `url` 的深链仍可正常解析与导入；空 `sha256` / `name` 视为未提供；
  - 仅接受 `https://`，`http://`、`file://`、`data:` 等一律拒绝并给出原因。
- 处理流程：扫码相机（本地识别，不上传画面）或 `onOpenURL` 收到链接 → 解析载荷 → HTTPS 下载（**上限 1,048,576 + 65,536 = 1,114,112 字节，即 1088 KB**，Content-Length 与实收字节双重检查）→ 若链接带 `sha256` 则先比对（不匹配硬拒绝并提示「文件校验失败：SHA-256 不匹配，已拒绝导入」）→ NTM1 包校验 → 展示分享名称（如有）/ 主题名 / slug / SHA-256 / 大小 → **只有用户点击「确认导入」** 才保存到 Documents；绝不自动启用、上传或刷写。无效包会展示真实校验失败原因。
- 分享端可用「分享主题 → 粘贴直链」或「上传分享」生成上述深链二维码；接收端不提供任何本地 HTTP 服务，始终只通过 HTTPS 下载。

---


</details>

<details>
<summary><b>📈 遥测录制 / 回放 / 副仪表 / 路测看板 / 只读车况</b></summary>


### 路测数据看板（build47）
- 单次汇总：里程（标注来源：总里程表增量 / 单次里程增量 / GPS 轨迹 / 速度积分，含清零与跳变过滤）、行驶/停车时长、最高速、时间加权平均速、电量起止与下降百分点、能耗估算 %/km（只用电量百分比变化，不换算 Wh）、速度/电量曲线、档位分布（按时长，缺口归「未知」）。
- 历史对比：总览累计卡 + 历史列表（最新在前），每条与上一条比里程/平均速/最高速/能耗差值，任一侧无数据差值显示「无数据」。
- 数据诚实性：电量走 BMS-only 解析（哨兵值不显示）；无电量/无速度/无里程明确标「无数据」；合成示例在看板与数据页均标注「合成示例」。

### 只读车况页（build47）
- 入口：刷机页连接卡「查看只读车况」。汇总连接/认证、车型（23DG=M3）与脱敏 SN、TFT/DIS/表盘/彩屏/中控版本（附原始十六进制）、BLE RSSI、加密计数余量、Wi-Fi 通道、电量/仪表电量/电池电压/总容量/剩余容量/充电/电机温度、速度/档位/骑行模式、总里程/单次里程、转向/双闪/大灯、当前激活主题与寄存器应答清单（已验证/未应答）。
- 容量/电压/仪表电量等来自乐干面协议只读寄存器，带合理性守卫（容量异常、电压越界、仪表电量 >100、剩余容量 > 总容量×1.05 一律显示「未读取」）；历史读数最多 200 条落盘本机，底部电量/电压小曲线只连接真实读数。
- 全程只读：绝不写寄存器；录制/副仪表进行中复用当前采样不抢 BLE；刷写进行中只显示已知状态。寄存器语义与数值对照待真机验证。


- **只读探测管线（F6）**：连接并认证车辆后，先对候选寄存器表（车速、档位、电量、转向/双闪/大灯、充电、电压、电机温度、里程、小计里程）逐个做普通读取探测，记录应答者清单；之后录制/实时模式只轮询已验证的寄存器。**任何模式下都绝不写入车辆寄存器。**
- **录制**：时间线 JSON（带时间戳采样 + 已验证寄存器 manifest + 车辆 SN），保存在 `Documents/Recordings/*.json`，schema 1，最多 108,000 个采样（5Hz 采样约 6 小时）。UI 明确标注「驻车演示 / 录制，骑行中请勿操作手机」。
- **回放**：模拟器回放页支持 1x / 2x / 4x 倍速、拖动进度条、循环；仓库内置 24 秒合成示例录制（起步/巡航/转向/充电），无车也能体验。若录制带 GPS 轨迹，画布右下角显示地图路线与同步移动标记。
- **实时副仪表（W1）**：横屏全屏模拟器，由实时只读 BLE 遥测驱动当前主题，画面带「驻车演示 · 实时只读遥测」水印，需要已连接并认证车辆。
- **GPS 路测轨迹（W2）**：录制时可同步记录 GPS；前台定位使用「使用期间」授权；后台记录仅在用户主动开启且授予「始终」定位后运行，会明显增加耗电。
- **诚实限制**：
  - 候选寄存器地址是尽力而为的启发式表，不同车型/固件可能只应答部分项；未应答字段不会出现，也不会猜测或写入；
  - 实时副仪表受 BLE 轮询延迟限制，不是实时 CAN 总线；
  - 地图 + 仪表合成 MP4 已交付（build36，build41 提速至快于实时）；build47 起合成视频可附加片尾数据图表页（指标卡 + 速度/电量曲线 + 档位分布，可开关）。
- **音乐页 W5 探测结论**：全量检索 `vm.js` / NTM ABI 后确认不存在频谱 / 电平 / 节拍 / 低音等实时音频寄存器——`EXT_*` 只有 `MUSIC_HAS_LYRIC (129)` 与歌词文本源，`NR_*` 只有音乐连接/播放/进度/时长/比例（24...28），内置主题也只读进度与歌词。因此音乐页只做实时进度推进 + 播放/暂停 + 拖动，不接入麦克风或本地音频电平（无寄存器可消费，接入只会空耗权限与电量）。

---


</details>

<details>
<summary><b>⬆️ 应用内更新检查</b></summary>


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

</details>

<details>
<summary><b>🔄 自动同步上游</b></summary>


本仓库的固件与主题资产来自上游 [ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) 的 Release APK，同步全自动：

1. `sync-upstream` 工作流每天检查上游最新 Release；
2. 发现新版本 → 下载 APK → 提取 `assets/` 中的固件与三套主题 → 计算 SHA-256 更新清单；
3. 跑全量协议测试（含新固件校验用例，**任何失败或跳过都会中止发布**并开 Issue）；
4. 测试全绿 → 提交、打 tag `v<上游版本>-build<N>` → 构建两个 IPA 与 `update.json` 清单 → 发布 Release，说明中附上游版本与资产哈希表。

仓库 Git 历史**不包含**第三方固件/主题二进制；CI 构建时临时从上游下载并打入 IPA。你也可以按下面「自己编译」用本地资产构建。

---


</details>

<details>
<summary><b>🛠 自己编译</b></summary>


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


</details>

<details>
<summary><b>🧩 项目结构</b></summary>


```
App/                          SwiftUI App（刷机 / 主题 / 文件 / 日志）
  AppModel.swift              业务编排：状态机、操作互斥、流水线
  BLE/                        CoreBluetooth GATT + Encryption2 会话
  Net/                        OTA / MTH1 通道、热点加入、应用内更新检查与下载
  Simulator/                  NTM 主题模拟器（离线 JS VM + WKWebView、A/B 对比、演示导出）
  Telemetry/                  只读遥测录制/回放/副仪表/GPS
  Views/                      卡片式 UI、日夜主题、体检/分享面板、主题市场、只读车况、路测看板
Packages/MiOSFlasherCore/     纯协议核心（可独立测试）
  Sources/MiOSFlasherCore/    加密、帧格式、固件/主题校验、OTA、MTH1、车型识别
  Tests/                      协议与校验回归测试
themes/                       主题市场数据（index.json + 各主题包/预览/元数据 + 投稿校验）
docs/                         协议文档与各 build 发布说明
.github/workflows/
  build-ipa.yml               构建两种 IPA + 发布 Release
  sync-upstream.yml           每日同步上游固件/主题
  validate-themes.yml         主题市场投稿校验
```

协议细节（BLE 帧格式、Encryption2、OTA、MTH1）见 [docs/PROTOCOL.md](docs/PROTOCOL.md)。

---


</details>

<details>
<summary><b>❓ 常见问题</b></summary>


**设备列表里看不到我的车？**
新版按 14 位序列号识别，不再依赖车型白名单；列表顶部有「显示全部设备」开关可兜底。找到后点「记住我的车」即可置顶。

**点「加入热点」没反应 / 让我手动连？**
你的签名不含 Hotspot 能力（免费账号常见）。按提示手动连接车机热点后回 App 即可自动继续，功能不受影响。

**刷机中途断了怎么办？**
重新连接后 OTA 支持断点续传；主题上传中断会从已确认偏移续传。不要在刷写中途断电仪表。

**主题上传后没生效？**
新主题不会覆盖启用中的槽位。用「一键启用」会自动处理；手动上传请先切内置或删旧槽位再激活新槽位。

**主题市场里只有 1 个主题 / 看不到新主题？**
build47 起每次打开市场会自动刷新到最新索引（新主题标「新」）；旧版本请点市场右上角刷新图标，或升级到最新版。断网打开时会显示离线缓存列表。

**想自己改主题 / 分享给别人预览？**
用[网页主题编辑器](https://ntm-theme-editor.boos6.workers.dev/)在浏览器里改色、改字、换图、加署名，导出 `.ntm` 后导入 App；「分享预览」生成的链接是只读预览、7 天有效。想上架市场见「主题市场」的投稿入口。

**App 卡住 / 无响应？**
先导出日志再反馈。刷写类操作有互斥与超时保护，取消应在 3 秒内生效；若复现请附日志与步骤。

---


</details>

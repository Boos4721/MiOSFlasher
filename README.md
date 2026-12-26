# MiOSFlasher · iOS

**九号 TFT 2.5.15「米系」仪表固件 / NTM 主题刷写器（iOS 版）**

[![Build IPA](https://github.com/Boos4721/MiOSFlasher/actions/workflows/build-ipa.yml/badge.svg)](https://github.com/Boos4721/MiOSFlasher/actions/workflows/build-ipa.yml)
[![Latest Release](https://img.shields.io/github/v/release/Boos4721/MiOSFlasher?label=release)](https://github.com/Boos4721/MiOSFlasher/releases)
![Platform](https://img.shields.io/badge/platform-iOS%2015%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6-orange)
![Upstream](https://img.shields.io/badge/upstream%20firmware-v1.7.0-blue)
[![Theme Market](https://img.shields.io/badge/theme%20market-themes%2F-orange)](themes/README.md)
[![Web Editor](https://img.shields.io/badge/web%20editor-online-2ea44f)](https://ntm-theme-editor.boos6.workers.dev/)

把 Android 版 MiOS Flasher（`com.mios.flasher`）**完整逆向后重写为 Swift / SwiftUI**：BLE Encryption2 认证、固件 OTA、NTM 主题管理与原实现逐字节一致，云端 CI 自动编译/测试并发布可自签 IPA（Mac 直传脚本为补充发布方式）。在此之上增加了**主题市场（含社区一键投稿）、只读车况页、路测数据看板、带通知场景与自定义预设的主题模拟器、灵动岛实时活动**，以及配套的[网页主题编辑器](https://ntm-theme-editor.boos6.workers.dev/)。

| 简约 · Pure Minimal（市场） | ktm_990（市场） | Ranger · 墨色简约（市场） |
| --- | --- | --- |
| ![Pure Minimal 预览](themes/pure_minimal/preview.png) | ![ktm_990 预览](themes/ktm_990/preview.png) | ![Ranger 预览](themes/ranger/preview.png) |

> ⚠️ 刷机有风险。操作前请确认仪表 TFT 版本为 **2.5.15（0x025F）**，并保证车辆静止、电量充足。仅供自己车辆的固件升级与主题维护使用。

> 致谢：iOS 原版作者 [Wwwht123](https://github.com/Wwwht123/mios-flasher-ios) · 固件与主题上游 [ampm801031-ux / ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) · 本仓库维护：**Boos4721**

---

## ✨ 功能一览

### 刷机
- **一键刷机流水线**：连接 → 自动登录 → 读取车机 Wi-Fi → 自动加入热点 → 校验固件 → 刷前体检 → 刷前确认 → 分阶段刷写 → 冷却 → 重连验证版本，全程自动，仅在配对按键与刷前确认时停下等你。
- **刷前只读车辆体检**：刷机 / 一键启用主题确认前，只读核对 TFT 版本（2.5.15 硬门槛）、BLE RSSI、已连接 SN 与目标 SN 一致性、当前激活槽位主题、充电状态。只读已验证寄存器，未验证项标记「未验证」且绝不硬阻止；红色仅限硬事实（TFT 版本不符、SN 不一致），黄色警告/未验证需勾选显式确认；逐项结论写入可导出日志。build46 起不再用电量读数拦截刷写，充电中仍警告（详见折叠区「刷前车辆体检」）。
- **刷机中断守卫**：刷写/主题上传期间关闭自动锁屏，离开页面需二次确认；切后台/锁屏/低电量显示警告横幅并记日志；完成/失败发本地通知（iOS 无法阻止锁屏/来电中断，文案如实说明）。
- **固件包深度校验**：D2X5 四分区 + MD5 + 结构校验，坏包刷不进去；TFT 版本不对直接拦下。
- **灵动岛 / 锁屏实时活动**（build54，iOS 16.2+）：固件刷写、主题上传与演示视频导出进行中显示阶段、进度、速率与剩余时间，完成/失败保留约 30 秒；后台续传靠系统后台时间与蓝牙后台模式，长刷仍建议保持前台并接电源。
- **本地固件文件管理与强制刷入**（build62）：本机 `.bin` 可导入、重命名、分享/导出、删除（二次确认，限定 App 沙盒）；本地自定义 bin 可开启「强制刷入（不检查包头）」跳过 D2X5 包头/结构/分区/MD5 校验，手动与一键刷机前都必须阅读免责声明并等待 10 秒倒计时，换文件后确认自动失效。⚠️ 加密包（如无明文 D2X5 头的包）只能靠强制刷入写入，有变砖风险，刷前务必备好回滚/原厂包。
- **断点续传 + 提交恢复**：OTA 中断可续、进度单调不回退；主题上传提交/切换 Poll timed out 或断开时自动重连回查目录对账，按 slug/体积/CRC 核对槽位目录，结果分级提示（[试跑未转正] 已写入待启用 / 未写入可重试 / 无法确认），不盲目重传覆盖。

### 主题与主题市场
- **主题市场**（build44，详见下节）：浏览社区主题，预览后导入或一键刷入；打开自动刷新、多镜像竞速下载（build47）。
- **一键启用主题**：先过只读车辆体检并显式确认，再自动切内置 → 上传 → 激活新槽位 → 验证，不用手动腾槽位。
- **本地主题管理**：导入、重命名、分享、删除 `.ntm`，导入即校验；卡片显示模拟器渲染的真实帧预览。内置上游小米澎湃 OS · 光域（置顶）/ EVA / BMW / KTM 主题随固件同步；自制主题不再随包内置，统一从市场获取。
- **车把自定义键与赛道测速**（v1.7.0 固件，build68 同步）：自定义快捷键独立短按（<1s）/长按（≥1s）配置并掉电保存，长按默认开关 25 码限速，短按新增「切换仪表主题」与「主题自定义」，按键事件经 `EXT292..296` 开放给主题（确切子分配上游未公开）；内置小米澎湃 OS · 光域全量版更新 SU7 Ultra「赛道测速」弹射秒表（0-25/50/75/100）、四栏功率/电压卡与真实平均能耗 `EXT290/291`（Wh/km）。🏁 赛道测速入口：仪表「设置 → 车辆控制 → 自定义快捷键」把短按切到「主题自定义」，驻车按一下自定义键；无自定义键车型走「设置 → 仪表设置 → 赛道测速 ULTRA」。⚠️ 更新 `xiaomi_os.ntm` 前先切回内置或删旧槽位，重新上传不会覆盖正在启用的旧槽位。EVA/BMW/KTM 内置主题与 v1.6.5 字节相同。
- **固件级「主题管理」一级菜单**（v1.6.5 固件）：设置左侧第 5 项独立一级菜单，全屏主题列表滚轮浏览、确认才切换；旧主题经「仪表设置 -> 主题管理」同样弹出全屏列表。TCS 关闭切 X1/X2 不再误显开启（EXT164 值 2 = 赛道关闭）；大主题切换内存竞争误报 `status=4` 已由固件修复，坏槽位自动跳过。⚠️ 更新主题前先切回内置或删旧槽位，重新上传不会覆盖正在启用的旧槽位。
- **/data 容量与残留清理**（v1.6.4 固件）：主题页显示 /data 分区总容量/已用/剩余与 MiOS 占用，可一键清理未被槽位引用的旧 A/B 主题与 `stage.tmp` 残留；旧固件自动降级提示不支持。大主题防碎片原子提交由固件完成，上传大包不再因内存碎片 `COMMIT status=4` 失败。
- **/data 文件管理器**（build59）：浏览车机 `/data` 目录文件，删除前二次确认；与容量卡、残留清理配合腾空间。
- **分享与扫码导入**（详见折叠区）：二维码卡片分享（匿名直链冗余双链或粘贴直链）；扫码/深链导入，SHA-256 不匹配硬拒绝，确认后才导入，绝不自动刷写。

### 主题模拟器
- **真字节码离线模拟器**：刷前预览驾驶舱、Boost、换挡、倒车、充电、来电（响铃/通话双态）、导航、音量 HUD、底栏功能页与夜间模式；可调车速、档位（P/R/H/A/E/C/F/D/S/X1/X2，C/F 靠 EXT199 原始档位区分）、电量、天气、昼夜，载入自动播放开机动画，支持滚轮/确认/返回输入注入与画布手势驾驶。
- **通知与报警场景**（build48）：逐项开关胎压报警、电池高温、电机过热/故障、ABS 故障、整车故障码、低电量、保养提醒、边撑未收起、龙头锁未解锁，映射与固件 ABI 一致，来电弹窗优先于报警弹窗。
- **动能回收**（build64）：回收开关与强度可调，下滑手势刹车自动回收、加速或停稳自动关闭；内置「动能回收」预设，演示视频换挡尾段与回驾驶舱减速段同步呈现回收。
- **一键预览与演示视频**：自动巡游多幕场景（含通知四幕与回收减速段），可导出 854×480 H.264 MP4（30 / 60 fps 可选、默认 60，可选烧录字幕，保存到相册，导出进度上灵动岛）；导出可选用默认场景、内置预设或自定义预设作演示基底，预设长按也可直接「用此预设播放演示」。
- **场景预设 / A/B 对比 / 主题体检**（build65/66 自定义预设做全）：「我的自定义预设」与「内置预设」分区展示，可一键保存当前场景，也可完整编辑新建——表单覆盖车速/全档位/电量/里程/电压/时钟/READY、电源充电、回收、灯光信号、天气日夜、来电、页面与设置、音乐音量、胎压胎温、动画开关等全部可编辑字段；已有自定义预设可原地编辑（保留 id），内置预设可复制为自定义；双引擎同遥测左右分屏对比；共享向量矩阵检测空白帧、缺页与渲染异常（仅警告，永不阻止导入/刷写）。
- **EXT281 日夜**：默认跟随手机本地时间（19:00–07:00 夜间），手动切换后本次会话保持选择。

### 车况与路测
- **只读车况页**（build47）：连接卡「查看只读车况」汇总版本（TFT/DIS/表盘/彩屏/中控）、电量/电压/容量、速度/档位/里程、灯光与历史小曲线。全程只读；读不到的值显示「未读取」，不补假值。未连接时显示上次连接车辆的缓存信息并标注捕获时间（build55），不冒充实时数据，连接刷新后自动换实时值。
- **遥测录制 / 回放 / 副仪表 / GPS**：只读探测后仅轮询应答寄存器并录制，模拟器 1x/2x/4x/循环回放（内置合成示例），横屏实时副仪表，路测可同步记录 GPS 轨迹。
- **路测数据看板**（build47）：单次汇总（里程/时长/最高与平均速/能耗估算/曲线/档位分布）、历史对比；合成视频可附加片尾数据页。无数据标「无数据」，不编造。

### 连接与其他
- **记住我的车**：保存序列号置顶，可选自动连接；按完整序列号认车，车型表之外的序列号也能识别（23DG 识别为 M3）。
- **自动加入车机热点**：读到 Wi-Fi 参数后自动连接（可关），连不上自动复制密码引导手动连接，连上后自动继续（能力与签名有关，见「一键热点与签名」）。
- **直连自愈**（build45）：缓存外设直连失败时自动重新扫描发现并透明重试，不必先手动扫描；后台 GPS 录制已修复授权与后台模式问题（build45 重发版）。
- 配对密钥存 **Keychain**；瞬时失败不误删，只有确认失效才清除。
- **日夜主题**：跟随系统 / 浅色 / 深色三档，EVA 橙 + NERV 青双色体系。
- **应用内更新检查**：每次启动自动检查 Releases（可关），优先读 `update.json` 清单，多线路回退，摘要不一致硬拒绝；IPA 仍需自签。
- **自动同步上游**：CI 每天检查上游固件新版，自动同步固件与主题、跑全量测试、发布新 Release；Mac 直传脚本为补充（见「自己编译与发布」）。
- **日志可导出**：脱敏日志一键导出 `.txt` 分享（含刷前体检逐项结论）。

---

## 🎨 主题市场

App「主题」页内置市场，数据托管在本仓库 [`themes/`](themes/README.md)，新主题上架无需等 App 发版。**每次打开自动刷新**（先缓存秒开，再强制拉最新索引；新主题标「新」、版本或校验变化标「已更新」，刷新失败保留旧列表并提示离线缓存）。索引、主题文件与预览图走 7 条镜像链（jsDelivr 三节点 / gh-proxy / GitHub raw 等）并行竞速，先完成且通过 SHA-256 / CRC32 / 体积 / NTM 结构校验的链胜出，其余自动取消，显示进度与速度。

| 主题 | 作者 | 说明 |
| --- | --- | --- |
| 简约 · Pure Minimal | Boos4721 | 极简仪表：大数字车速、C/F 档位档案、主副色调自定义、日夜双色（跟随车辆）、mac 风格自动隐藏 Dock、行程能耗与双态来电页 |
| ktm_990 v1.0.2 | douyin哈哈哈哈哈 | 橙黑赛道仪表：大字车速、黑白配色切换、ECF/EDS 档位、双轮胎压与 NOS 余量 |
| Ranger · 墨色简约 v1.2.5 | Jov3 | 纸墨配色：中央大数字车速与 PARKING 横幅、手绘公路与小车、电量/胎压/挡位/总里程、投屏导航卡片、充电呼吸带与来电横幅 |

**投稿**：Fork 本仓库 → 在 `themes/<slug>/` 放 `<slug>.ntm` + `preview.png`（854×480 真实渲染帧）+ `theme.json` → 条目追加到 `themes/index.json` → 跑 `python3 themes/validate_themes.py` → 开 PR。CI（`validate-themes`）自动校验 NTM1 头、体积 ≤1 MiB、SHA-256/CRC32 一致性；给 AI agent 的说明见 [`themes/AGENTS.md`](themes/AGENTS.md)，详见 [themes/README.md](themes/README.md)。App 市场页「提交我的主题」可一键选本地主题投稿到社区市场（build60：预览图模拟器自动渲染、原创声明勾选、ownerToken 本机钥匙串保存；投稿经服务端校验后自动公开进市场（slug 先到先得，同一 IP 每日成功投稿上限 5 个）；社区条目合并进列表带「社区投稿」角标，下载主链+备用链竞速。build63 起社区索引落盘缓存 + ETag 条件请求，打开市场先合并双缓存秒开、双源增量刷新，60 秒内不重复拉取。仓库 PR 投稿与旧分享节点（catbox / filebin / uguu）全部保留备用。build70 起社区市场主域名改 `market.kto.cc.cd`（workers.dev 国内经常连不上），且启动弹窗文案、市场域名列表、投稿开关、市场横幅走服务端热配置 `/config.json`：管理页改完保存即生效，App 下次启动拉取，不用发新 IPA；域名连不上自动依次切换备用域名。

## 🖥️ 网页主题编辑器

**[ntm-theme-editor.boos6.workers.dev](https://ntm-theme-editor.boos6.workers.dev/)** —— 浏览器里打开 `.ntm` 即可编辑，无需安装：

- **编辑**：调色板颜色、静态文字（任意长短）、精灵图片替换、元素位置、添加署名（多条，文字/页面/字号/颜色/对齐/位置可调，缺字自动补字形、中文可）、Slug/标题；导出 `.ntm` 过严格校验（超 1 MiB 阻止导出）。
- **预览**：真字节码实时渲染，开机动画、滚轮切换模拟、点击选中元素定位编辑项、一键预览巡游；场景控件与 App 模拟器对齐（转向/双闪/氮气/巡航/回收/充电/来电/昼夜，以及胎压/电池高温等通知报警组）。
- **分享预览**：点「分享预览」上传当前主题生成链接，别人打开即**只读预览**（不能编辑导出），**链接 7 天有效**，过期自动失效。

编辑器导出的主题可导入 App 模拟器复核后再刷入；真机刷入前建议先在模拟器看一遍。

## 📥 下载与安装

到 [Releases](https://github.com/Boos4721/MiOSFlasher/releases) 下载最新 IPA，每个 Release 提供两个包：

| 包 | 说明 |
| --- | --- |
| `…-unsigned.ipa` | 未签名，适合 TrollStore 或自签工具 |
| `…-adhoc-hotspot.ipa` | 带 HotspotConfiguration entitlement，**一键加入车机热点需要这个**（且需付费开发者账号签名，见下） |

安装任选其一：**Sideloadly / AltStore / SideStore** 导入自签；**TrollStore** 直接装 unsigned 包；有开发者证书则用 Xcode 打开工程选自己的 Team 编译，或 `codesign` 后 `ios-deploy`。未签名包不能直接双击安装（iOS 签名机制决定）；免费 Apple ID 自签 7 天过期，需定期重签。两个 IPA 的大小与 SHA-256 见该 Release 的 `update.json`。

### 一键热点与签名（重要）

「自动加入车机热点」依赖受限能力 `HotspotConfiguration` entitlement：

- **付费 Apple Developer 账号**（99 美元/年）+ 在 App ID 开启 Hotspot Configuration：真一键加入；
- **免费账号 / AltStore 等**：无法获得该能力，App 自动降级为「复制密码 + 打开 Wi-Fi 设置」引导手动连接，其余功能不受影响。

---

## 🚗 使用步骤

1. **连接车机**：仪表上电 → 打开 App → 在设备列表里按**序列号**找到你的车（已记住的车置顶）→ 连接。首次连接需在 60 秒内按一下车把按键完成配对，之后自动登录。
2. **刷固件**（先刷固件，再刷主题）：点「一键刷机」走流水线，或手动：读取 Wi-Fi 参数 → 加入热点 → 校验固件包 → 开始刷机。确认前会先运行只读车辆体检（TFT 版本 / BLE RSSI / SN 一致性 / 当前槽位 / 充电状态）：绿色直接确认，黄色警告或未验证项需勾选显式确认，红色硬性异常阻止并给出原因。刷完等待冷却，App 自动重连并验证新版本。
3. **换主题**：市场下载或对已有主题点「一键启用」（先过体检并确认）；可先在「模拟器」调参、「一键预览」巡游，或用[网页编辑器](https://ntm-theme-editor.boos6.workers.dev/)改好后导入。A/B 对比从主题卡片 `⋯` 菜单或模拟器内进入；自己的 `.ntm` 从文件页导入。
4. **看车况 / 路测**：连接后在刷机页点「查看只读车况」；录制路测后在看板里看单次汇总与历史对比。
5. **出问题时**：到「日志」页导出脱敏日志，附操作步骤反馈。

> 新主题不会自动覆盖启用中的旧槽位——一键启用已自动处理；手动上传请先切回内置或删除旧槽位。

---

## 🧪 真机验证状态

以下功能已通过单元测试与模拟器实拍，但**尚待真机（实车/实机）验证**，使用时请留意并欢迎反馈：

- build67：IPA 体积压缩（strip 符号表 + Swift `-Osize` + 资源优化，adhoc 包约 14.57 MB → 12.65 MB，内置固件保留）后的安装、流畅度与演示视频导出；build63–67 尚未打 tag / 发 Release，最新已发布 Release 以 Releases 页为准。
- build64–66：模拟器动能回收、自定义预设完整表单与编辑后预设在模拟器/演示视频中的实际效果。
- build62：强制刷入与本地文件管理实操（刷前务必备好回滚包）。
- build54/55/59/60/63：灵动岛刷写/上传/导出与后台续传、上次连接车况缓存、/data 文件管理器真车目录、社区投稿全链路与市场加载体感。
- build47/48：市场竞速下载实际耗时、只读车况页数值与仪表对照（未应答字段显示「未读取」）、路测看板对照、模拟器通知场景与固件真实报警呈现的一致性。
- 网页编辑器导出包已过固件同规则严格校验，真机刷入验证进行中。

## 📜 免责声明

本项目是对公开 APK 的协议级互操作实现，不含任何厂商私有密钥或后端服务。刷机、改主题可能造成仪表无法启动或车辆功能异常，风险自负；请勿在行车状态下操作（主题服务本身也有行车锁）。原 Android 项目与固件版权归其作者所有；Release 中的固件与主题资产来自上游对应版本的 Release，版本号与哈希见仓库根目录 `assets.json`。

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

## 📖 详细说明（点击展开）

<details>
<summary><b>🎛️ 模拟器详解（通知报警 / 日夜 / 档位 / 底栏 / 预设 / A/B / 演示视频）</b></summary>

### 通知与报警场景（build48）
- 「通知与报警」卡逐项开关：胎压报警、电池高温报警、电机过热/故障、ABS 故障、整车故障码、低电量提醒、保养提醒、边撑未收起、龙头锁未解锁，另有全部关闭；按等级着色（红/琥珀/蓝）。
- 映射与固件 ABI 一致（与网页编辑器同表）：消息槽 `EXT_MSG 100–119`（kind 0=胎压 / 1=故障 / 3=边撑 / 4=龙头锁，level 0/1/2）+ 顶部弹窗 `EXT_POPUP 130–135`（src：TPMS=4、MCU=3、OBD/VCU=2、system=5）+ 指示灯（胎压错误 EXT186、故障码 EXT187、ABS EXT189=4 红色故障态、边撑 EXT184、龙头锁 EXT185）；胎压报警同时把前轮胎压降至 1.8 bar，低电量把电量压到 8%。
- 电池/电机高温与保养在 ABI 无专用位，按固件方式以故障消息 + 弹窗呈现。多项同时激活时弹窗显示最高等级一项（同级按优先级），**来电弹窗优先**，挂断后自动恢复；消息页按等级与优先级列出全部活跃通知。
- 一键预览巡游含胎压报警、高温报警（前半电池、后半电机）、故障报警（ABS + 故障码）、提醒通知（低电量 + 保养）四幕，共 21 幕 / 64 秒，演示视频导出同步包含。
- 验证范围：寄存器映射、弹窗仲裁与巡游幕有单元测试，主题弹窗标题经 JS VM 无头渲染实测；与固件真实报警呈现的一致性待真机验证。

### EXT281 日夜默认（N1）
- 打开模拟器时默认跟随手机本地时间：**19:00–07:00 为夜间（0）**，其余白天（1）；手动拨动「白天模式（EXT281）」后本次会话保持用户选择，关闭重开恢复跟随本地时间。开关旁始终显示当前配色标签与状态（「跟随本地时间 · 19:00–07:00 夜间」或「已手动选择」）。
- 演示视频以「开机动画」为第 0 幕，固定叙事幕（巡航/全屏/换挡/倒车/充电/来电/通话/音量/转向）后接主题探测到的底栏页幕（每页只出现一次），再以「夜间模式」（白天 → 夜间 → 回到白天）与「回到驾驶舱」收尾；MP4 导出复用同一计划并烧录对应标题字幕。

### 开机动画与电源控制（build32）
- 主题载入后自动播放 `PROG_BOOT`（固件真实 2.80s 计时，VM 每帧推进 `NR_BOOT_TIME`），到时自动交接驾驶舱；「重新开机」与电源控制「开机」重置 VM 并重新播放。播放期间画布底部显示「点击画面跳过开机动画」遮罩，点画布或「跳过」立即跳到驾驶舱（重置主题状态，不残留半截画面）。
- 电源控制组：**开机**（播放开机动画）、**关机**（黑屏待机，不执行任何主题程序）、**待机充电**（`charging=1` + `standby_charging=1`，进入 `PROG_CHARGE`；主题无 `FLAG_HAS_CHARGE` 时显示占位文案）。
- 选项对齐 Python `render_frame(..., power_on=)` 语义：`powerOn` 仅表示是否处于开机（非待机）状态；`standby` / `standby_charging` 决定进入 `PROG_CHARGE`；`powerOff` 另用于关机黑屏。vm.js 在开机结束或跳过时通过 `bootComplete` 消息通知宿主清除遮罩。

### 档位与功率语义（build32）
- 档位选择器含 **P R H A E C F D S X1 X2**，对应固件 ABI `NR_GEAR_ID`：0=P/H、1=A、2=E、3=D/C、4=S/F、5=X1、6=X2，C/F 与 D/S 靠 `EXT199` 原始档位区分（E=0、C=1、F=2、D=3、S=4）；R 通过 `EXT198 reverse_state`（`GEAR_ID` 保持 3、`READY=1`），`ready=1` 适用于 A/E/D/S/X1/X2。
- 每档功率/氮气语义：A 空挡无驱动功率（0 W）、E 低功率（0.55×）、D 正常（1.0×）、S 高功率（1.35×）、X1/X2 氮气档（额外 +800 W，`nos_pct=100`；X1 就绪 `nitro_act=0`，X2 触发 `nitro_act=1`）；R 为低速蠕行（0.5×）。
- E 与 S 是两个独立档位，**没有 ES 档**；C 为滑行档（松电门无明显动能回收）、F 为激烈档（高功率、带动能回收），旧主题无 EXT199 时回退显示 D/S。动能回收（build64）开关/强度独立可调，手势刹车自动触发。

### 模拟器底栏探测（build32 通用化）
- 不再硬编码「导航/音乐/设置/电量/电话」5 格；主题载入后由 `vm.js` 解析 NTM 程序表与 flags，Swift Core `ThemeSimulatorDockProbe` 生成底栏条目：**仪表（驾驶舱）恒在，其余只列主题程序表里真实存在的 modal 程序**（`PROG_MODAL_MSG/NAVI/PWR/MUSIC/TRIP/SET` 及未知 ID 的通用「程序 N」页），不存在的页面不生成假按钮，也无「该主题无此页面」占位胶囊。
- 顺序优先采用从主题字节码文本绘制探测到的主题自身底栏顺序与中文标签（`PROG_LEFT_MENU` 优先，否则 `PROG_COCKPIT`；识别消息/訊息、导航/導航、电量/電量/功率/同步率、音乐/音樂、行程、设置/設定）；无法探测时回退 ABI 规范顺序 `NR_DOCK_CURSOR` 0=MSG,1=NAVI,2=PWR,3=MUSIC,4=TRIP,5=SET（仅保留存在的程序）。程序表目录顺序是构建写入顺序，与底栏无关，不作顺序依据。
- 例：EVA 包为 仪表/消息/导航/同步率/音乐/行程/设置；Pure Minimal 包为 仪表/消息/导航/音乐/设置/电量（无电话/行程假条目）。来电页由 `PROG_POPUP` + `FLAG_HAS_POPUP` 提供，两者齐备才进入演示来电场景。
- 底栏光标状态保存在 Core `ThemeSimulatorState`（`dockEntries` / `dockCursor` / `activeDockEntryID`）：点击条目直接打开；滚轮上/下循环移动光标、确认打开当前页、返回回到仪表；画布左右滑动复用同一输入注入路径（左滑=滚轮下/下一项，右滑=滚轮上/上一项，松手=确认打开）。设置页滚轮移行/确认编辑、音乐页确认播放/暂停、来电响铃/通话中语义保持原有优先级。
- 演示视频底栏页场景按探测页面顺序动态生成（含消息/行程/未知程序页；设置页保留行移动与数值翻转，音乐页推进进度，电量/同步率页显示电量）；来电幕仅在主题有来电弹窗时出现，不再有独立电话页。MP4 导出复用同一动态步骤计划。

### 设置页编辑脉冲与共享设置目录（build32）
- 固件 `SET_DEFS`（20 行 × 4 类）提取到共享资源 `App/Resources/Simulator/settings_defs.json`（单一事实来源）：Swift `ThemeSimulatorSettingsCatalog` 解码该 JSON，`ThemeSimulatorEngine` 在页面启动时注入 vm.js（`setSettingsCatalog`）供 VM 的 `EXT_SET_ROW_*` / `DYN_SET_ROW_*` 使用；健康矩阵共用同一 `Simulator` 资源目录。类目与行号与固件完全一致（`EXT_SET_CAT`/`EXT_SET_ROW`/`EXT_SET_ROW_IN_CAT` 对应 cat3 仪表设置全局行 14/16/17/19，即类内第 0/2/3/5 行）。
- 「编辑」按钮递增 `settingsEditPulse` 令牌，经桥接选项 `setEditPulse` 送入 vm.js；VM 将令牌变化转为 `set_edit=1` 保持恰好一帧（主题在 `EXT_SET_EDIT` 上升沿触发），下一帧恢复 `set_edit=0`，等价于 Python sweep 的一帧脉冲。设置面板底部显示当前行提示：`编辑将向主题发送确认脉冲 · <settings_defs.json 中的行语义>`（通用机制，不硬编码主题名；如 背景风格 → 确认主色调语义，氮气触发延时 → 确认副色调语义）。
- 用 Pure Minimal 包逐帧验证：背景风格编辑 → 主色调橙→红；氮气触发延时 → 副色调青→蓝；主题风格 → 外观深色↔浅色整屏切换；退出设置 → 胎压开关翻转。

### 场景预设（build35）
- 「场景预设」面板一键还原整个模拟器场景（单次状态赋值整帧应用，不会出现半帧混合）。内置 5 个预设（不可编辑/重命名/删除，可复制为自定义）：**夜间通勤**（夜间、D 档 42 km/h、电量 64%、多云）、**高速巡航**（X2 104 km/h、电量 78%）、**充电中**（充电中、0 km/h、电量 45%）、**来电响铃**（EXT285=1 与来电弹窗）、**动能回收**（build64）。
- 「保存当前为预设」一键记录当前场景；「完整编辑新建」打开全字段表单（行驶/电源/灯光信号/天气日夜/来电/页面/音乐音量/胎压胎温/动画开关分组，数值按模拟器范围钳制，未暴露高级字段从基底保留不清零）。自定义预设可原地编辑（保留 id/创建时间）、重命名、删除、导出 JSON，内置与自定义都可复制为自定义；演示视频导出面板可新建/编辑自定义预设并选作演示基底，保存后自动选中。
- 预设保存在 `Application Support/MiOSFlasher/simulator-presets.json`，支持系统分享导出 JSON、从文件导入（导入项一律作为用户预设，格式无效拒绝）。主题探测的底栏布局、开机/编辑脉冲等单调令牌与一次性按键事件不写入预设，应用时保留当前值。

### A/B 对比（N2）
- 入口：任意内置 / 本机主题卡片 `⋯` 菜单 → 「与…对比」选主题 B；或模拟器内「A/B 对比」卡片 → 「对比 · 选择主题 B」，可随时「更换 B」或「退出对比」。
- 两侧各运行一个离线 WKWebView 引擎，同一份 `ThemeSimulatorState` 锁定步进；车速/档位/电量/天气/日夜、演示视频、底栏切换、输入注入、手势驾驶同时驱动左右两侧。画布中间为可拖动分隔线（左 A / 右 B，左右各 24pt 命中区内手柄优先接管拖动，不触发手势驾驶；拖动不改变遥测、不打断演示）。
- 性能降级：双引擎持续掉帧（最近 10 次宿主节拍平均低于 20fps）时自动暂停 B 引擎，改用 15fps 固定步长（dt = 1/15s）`captureFrame` 帧捕获渲染 B 侧，A 侧继续实时渲染，卡片内提示降级状态。对比完全离线，不连接车辆或网络。

### 演示视频导出（build32 / build35）
- 导出帧率可选 **30 / 60 fps，默认 60**，选择持久化到 `UserDefaults`（`mios.videoExport.fps`，演示视频与路测合成视频共用）；30 fps 标注「文件更小 · 导出更快」。帧率端到端贯穿：`TourVideoPlan(fps:)` 的 `dt = 1/fps` 驱动固定步长与 `PreviewTour.tick(dt:)`，`frameCount = round(时长 × fps)`（build48 起 21 幕 64 秒：60 fps → 3840 帧，30 fps → 1920 帧），AVAssetWriter 以所选 fps 为时间刻度写入 PTS。验证：Core 单测断言 `frameCount = 时长 × fps`；`TourVideoFileProbe` 读回轨道 `nominalFrameRate` 与逐帧解码计数（DEBUG 环境变量 `MIOS_TOUR_EXPORT_PROBE=both` 可用真实导出器导出 1 秒短片验证）。导出面板实时显示帧率、帧数、时长与分辨率。
- 导出完成页「保存到相册」仅申请 `.addOnly` 添加权限（Info.plist `NSPhotoLibraryAddUsageDescription`：「用于将导出的主题预览视频保存到相册」），不读取相册；成功/失败 toast，权限被拒绝时引导去系统设置。原「分享 / 保存」系统分享面板保留；遥测回放不产出视频，保存到相册入口仅在演示 MP4 导出完成页（二维码卡片复用同一能力）。

</details>

<details>
<summary><b>🔍 刷前车辆体检</b></summary>

在手动刷机「开始刷机」、一键刷机「确认开始刷机」、主题「一键启用」确认前运行只读体检（`VehicleHealthSupport.swift` + Core `VehicleHealthCheck.swift`）：

| 检查项 | 来源 | 说明 |
| --- | --- | --- |
| TFT 固件版本 | BLE 只读版本寄存器探测 | 必须为 2.5.15 (0x025F) |
| BLE 链路质量 | 实时 `readRSSI()` | ≥ -70 dBm 正常；更弱为黄色警告（从不红色） |
| 车辆 SN 一致性 | 已连接 SN vs 目标 SN | 不一致为红色硬阻止；缺失为未验证 |
| 当前激活槽位主题 | 只读主题目录（已有缓存或 Wi-Fi 就绪时读取） | 仅显示；读取不到为未验证 |
| 充电状态 | F6 probe 管线候选寄存器 | 固件刷写未充电为黄色警告；主题启用仅提示 |

判定：**绿色**全部通过可直接确认；**黄色**（警告/未验证）绝不硬阻止，须勾选「我已核对以上警告 / 未验证项，仍要继续」并点「仍要继续」；**红色**只针对硬事实（TFT 版本不是 2.5.15、SN 不一致；build46 起电量读数不再拦截），继续按钮禁用并给出原因。所有读取只读、绝不写寄存器；逐项结论写入日志，随「日志」页导出 `.txt`（`[刷前体检]` / `[启用前体检]`）。

</details>

<details>
<summary><b>🎮 画布手势与输入注入</b></summary>

### 画布手势（F10）
- **上下拖动**：向上加速 / 向下刹车，带平滑惯性（加速 48 km/h/s、刹车 96 km/h/s；240pt 约对应 0–120 km/h 全量程）。
- **左右滑动**：移动底栏光标（左滑=下一项/滚轮下，右滑=上一项/滚轮上），**松手发送确认打开所选页面**；与输入注入共用同一 VM 输入寄存器路径。
- **长按**：切换双闪。手势写入与滑块相同的 `ThemeSimulatorState`，滑块始终权威并实时反映结果；首次进入画布显示可关闭且记住的提示条；手势算交互，会暂停正在播放的演示。

### 输入注入事件（W4）
模拟器「输入注入（车把按键）」面板注入以下事件，经 opts 映射到主题 VM 扩展寄存器：

| 事件名（rawValue） | code | VM 寄存器 | VM 读取 |
| --- | --- | --- | --- |
| `wheel_up` | 1 | `EXT_INPUT_EVENT (287)` / `EXT_INPUT_COUNT (288)` / `EXT_INPUT_LAST (289)` | `input_event` / `input_count` / `input_last` |
| `wheel_down` | 2 | 同上 | 同上 |
| `confirm` | 3 | 同上 | 同上 |
| `back` | 4 | 同上 | 同上 |

宿主按键语义：**设置页**滚轮移行、编辑态滚轮改值、确认进/出编辑、返回退出编辑或回仪表；**来电响铃**（EXT285=1）滚轮下接听、滚轮上拒接；**通话中**（EXT285=2）确认挂断、滚轮调音量（EXT137 音量 HUD）、返回结束通话；**音乐页**确认播放/暂停、滚轮切歌（进度 ±15 秒）、返回回仪表；**探测底栏**（驾驶舱/通用页）滚轮循环移动光标（驾驶舱上仅高亮 `NR_DOCK_CURSOR` 槽位不打开页面）、确认打开所选页、返回回仪表，画布左右滑动发送同一事件；**无探测底栏**（旧状态）确认打开设置页、返回回仪表。

</details>

<details>
<summary><b>📤 分享主题（上传线路 / 二维码）</b></summary>

纯主题分享，完全在 App 内完成，无需账号；不提供局域网传输 / 本地 HTTP 服务，接收端始终只走 HTTPS。入口：「主题」页主题卡片 `⋯` 菜单 → **分享主题**（内置主题同样提供）；或模拟器顶部栏分享按钮。

三种模式：**上传分享**（上传 `.ntm` 到匿名直链主机生成二维码卡片）、**粘贴直链**（填 HTTPS 直链，可选 `sha256` 与主题名，不上传直接生成卡片）、**最近分享**（本地保存最近 50 条：主题名、线路、直链、SHA-256、时间、有效期；可重新显示二维码 / 复制深链 / 复制直链 / 删除 / 清空）。

| 线路 | 端点 | 返回直链域名 | 有效期（UI 如实标注） |
| --- | --- | --- | --- |
| `catbox` | `https://catbox.moe/user/api.php`（multipart：`reqtype=fileupload`, `fileToUpload=<file>`） | `files.catbox.moe` | 标注永久保存（匿名主机仍可能随时清理） |
| `filebin` | `https://filebin.net/{bin}/{filename}`（原始字节 POST，`application/octet-stream`；bin 为 `miosflasher-{slug}-{hash8}`） | `filebin.net`（下载 302 跳 `storage.filebin.net`） | 临时保存，**6 天后自动过期** |
| `uguu` | `https://uguu.se/upload`（multipart，文件字段 `files[]`） | `h.uguu.se` 等 `*.uguu.se` | 临时保存，**约 3 小时后自动过期**（短时效 · 未验证国内可达） |

- 线路选择：自动或指定单条。自动默认**冗余上传**（可关）：catbox 与 filebin 同时上传，深链带主链 `url` + 备用链 `alt`（可多条）；双链均失败才回退 uguu。关闭冗余时按 catbox → filebin → uguu 顺序回退。界面逐线路显示等待中 / 上传百分比 / 成功直链 / 失败原因（如「catbox 服务异常（HTTP 500），已自动切换下一线路」），支持取消。build35 起移除 litterbox（服务端持续 500/412）与 0x0.st（已停服）；pixeldrain 需 API key、tmpfiles 无直链、x0.at 停服、bashupload/fars.ee 不可用，均未采用。
- 响应校验：各线路须返回预期域名 HTTPS 直链且大小一致（catbox 正文单行直链；filebin JSON `file.bytes`；uguu JSON `files[0].url`）；HTML、错误文案、非 HTTPS、错误域名、大小不符均判失败并尝试下一线路。
- 接收端多链回退：按主链 → 备用链逐条下载（GitHub 直链先试 jsDelivr 镜像 `cdn.jsdelivr.net/gh/{user}/{repo}@{branch}/{path}`），任一链成功且 SHA-256/NTM1 校验通过即进入确认导入；全部失败才逐条列明主机与原因。旧二维码（单 `url`）兼容；filebin 跟随 302 到 `storage.filebin.net`。粘贴直链的 GitHub 链接自动附 jsDelivr 备用链。
- 上传文件名固定为 `<slug>-<sha256 前 8 位>.ntm`（slug 清洗为小写字母/数字/下划线/连字符，最长 32 字符，空则 `theme`）。
- **诚实说明**：上传到匿名公共直链主机后，任何拿到链接的人都能下载，匿名主机可能随时删除文件；长期分享请自行托管 HTTPS 直链并使用粘贴模式。

二维码卡片用 `CIQRCodeGenerator` 生成：EVA 橙 `#FF7A1A` + NERV 青 `#22D3EE` 双色，适配浅色/深色；含主题名、大小、SHA-256 短值、二维码、线路与有效期。动作：**保存到相册**（仅申请添加权限）、**系统分享**（深链 + 卡片图片）、**复制链接**（`miosflasher://theme?...` 深链）、**复制直链**（HTTPS 直链）。二维码内容为 `miosflasher://theme?url=<enc>&sha256=<hex>&name=<enc>`，接收方校验 SHA-256 与 NTM1 后仍需手动确认导入。

</details>

<details>
<summary><b>🔗 深链与二维码格式</b></summary>

- 格式：`miosflasher://theme?url=<enc>&sha256=<hex>&name=<enc>`。`url` 必填（目标 `.ntm` 的 HTTPS 直链，百分号编码）；`sha256` 可选（64 位十六进制，大小写不敏感，也接受 `sha256:` 前缀，格式非法直接拒绝）；`name` 可选（主题名，用于接收页头部）。**向后兼容**：旧版仅含 `url` 的深链可正常导入，空 `sha256` / `name` 视为未提供；仅接受 `https://`，`http://`、`file://`、`data:` 等一律拒绝并给出原因。
- 处理流程：扫码（本地识别，不上传画面）或 `onOpenURL` 收到链接 → 解析载荷 → HTTPS 下载（**上限 1,048,576 + 65,536 = 1,114,112 字节，即 1088 KB**，Content-Length 与实收字节双重检查）→ 带 `sha256` 时先比对（不匹配硬拒绝：「文件校验失败：SHA-256 不匹配，已拒绝导入」）→ NTM1 包校验 → 展示分享名称（如有）/ 主题名 / slug / SHA-256 / 大小 → **只有用户点「确认导入」**才保存到 Documents；绝不自动启用、上传或刷写。无效包展示真实校验失败原因。接收端不提供本地 HTTP 服务，始终只通过 HTTPS 下载。

</details>

<details>
<summary><b>📈 遥测录制 / 回放 / 副仪表 / 路测看板 / 只读车况</b></summary>

### 路测数据看板（build47）
- 单次汇总：里程（标注来源：总里程表增量 / 单次里程增量 / GPS 轨迹 / 速度积分，含清零与跳变过滤）、行驶/停车时长、最高速、时间加权平均速、电量起止与下降百分点、能耗估算 %/km（只用电量百分比变化，不换算 Wh）、速度/电量曲线、档位分布（按时长，缺口归「未知」）。
- 历史对比：总览累计卡 + 历史列表（最新在前），每条与上一条比里程/平均速/最高速/能耗差值，任一侧无数据差值显示「无数据」。数据诚实性：电量走 BMS-only 解析（哨兵值不显示）；无电量/无速度/无里程明确标「无数据」；合成示例均标注「合成示例」。

### 只读车况页（build47）
- 入口：刷机页连接卡「查看只读车况」。汇总连接/认证、车型（23DG=M3）与脱敏 SN、TFT/DIS/表盘/彩屏/中控版本（附原始十六进制）、BLE RSSI、加密计数余量、Wi-Fi 通道、电量/仪表电量/电池电压/总容量/剩余容量/充电/电机温度、速度/档位/骑行模式、总里程/单次里程、转向/双闪/大灯、当前激活主题与寄存器应答清单（已验证/未应答）。
- 容量/电压/仪表电量等来自乐干面协议只读寄存器，带合理性守卫（容量异常、电压越界、仪表电量 >100、剩余容量 > 总容量×1.05 一律显示「未读取」）；历史读数最多 200 条落盘本机，底部电量/电压小曲线只连接真实读数。
- 全程只读：绝不写寄存器；录制/副仪表进行中复用当前采样不抢 BLE；刷写进行中只显示已知状态。寄存器语义与数值对照待真机验证。

### 录制 / 回放 / 副仪表 / GPS
- **只读探测管线（F6）**：连接并认证后，先对候选寄存器表（车速、档位、电量、转向/双闪/大灯、充电、电压、电机温度、里程、小计里程）逐个普通读取探测，记录应答者清单；之后录制/实时模式只轮询已验证寄存器。**任何模式下都绝不写入车辆寄存器。**
- **录制**：时间线 JSON（带时间戳采样 + 已验证寄存器 manifest + 车辆 SN），保存在 `Documents/Recordings/*.json`，schema 1，最多 108,000 个采样（5Hz 约 6 小时）。UI 标注「驻车演示 / 录制，骑行中请勿操作手机」。
- **回放**：1x / 2x / 4x 倍速、拖动进度、循环；内置 24 秒合成示例录制（起步/巡航/转向/充电），无车也能体验。带 GPS 轨迹时画布右下角显示地图路线与同步移动标记。
- **实时副仪表（W1）**：横屏全屏模拟器，由实时只读 BLE 遥测驱动当前主题，带「驻车演示 · 实时只读遥测」水印，需已连接并认证车辆。
- **GPS 路测轨迹（W2）**：录制时可同步记录 GPS；前台定位用「使用期间」授权；后台记录仅在用户主动开启且授予「始终」定位后运行，会明显增加耗电。
- **诚实限制**：候选寄存器地址是尽力而为的启发式表，不同车型/固件可能只应答部分项，未应答字段不会出现、不会猜测或写入；实时副仪表受 BLE 轮询延迟限制，不是实时 CAN 总线；地图 + 仪表合成 MP4 已交付（build36，build41 提速至快于实时），build47 起可附加片尾数据图表页（指标卡 + 速度/电量曲线 + 档位分布，可开关）。
- **音乐页 W5 探测结论**：全量检索 `vm.js` / NTM ABI 确认不存在频谱 / 电平 / 节拍 / 低音等实时音频寄存器——`EXT_*` 只有 `MUSIC_HAS_LYRIC (129)` 与歌词文本源，`NR_*` 只有音乐连接/播放/进度/时长/比例（24...28），内置主题也只读进度与歌词。因此音乐页只做实时进度推进 + 播放/暂停 + 拖动，不接入麦克风或本地音频电平。

</details>

<details>
<summary><b>⬆️ 应用内更新检查</b></summary>

逻辑在 Core（`AppUpdate.swift`、`AppDownloadRoute.swift`），网络与 UI 在 App（`App/Net/AppUpdateSupport.swift`、`App/Views/AppUpdateViews.swift`），入口在「日志」页顶部分段 **运行日志 / 关于与更新**。

### 检查来源与回退顺序
1. GitHub Releases API 直连 `https://api.github.com/repos/Boos4721/MiOSFlasher/releases/latest`；
2. 同一 API 经可代理线路（`gh-proxy.com`、`cdn.gh-proxy.org`，形式 `https://<proxy>/https://api.github.com/...`）；
3. `https://github.com/Boos4721/MiOSFlasher/releases/latest` 重定向解析 tag（避开 API 限流/配额），再按命名约定构造资产地址 `https://github.com/Boos4721/MiOSFlasher/releases/download/<tag>/MiOSFlasher-<上游版本>-build<N>-adhoc-hotspot.ipa`。

- tag 约定 `v<上游版本>-build<N>`：`<上游版本>` 为点分数字（如 `1.6.2`）作 versionName，`N` 为正整数作 versionCode；先比 versionName 再比 build；**build 号永不重置**（1.6.3 build5 后跳到 build50 并持续递增），因为只比 build 号的旧版本靠它检测更新，重置会让旧版永远看不到新版。
- 偏好资产为 `MiOSFlasher-<上游版本>-build<N>-adhoc-hotspot.ipa`（找不到精确名称时回退匹配同 build 的 `…-adhoc-hotspot.ipa`）；`browser_download_url` 只在与约定地址完全一致时才采纳，`digest`（`sha256:<hex>`）用于下载后校验。
- 成功结果缓存 7 天（UserDefaults，含版本、摘要、标签与原始发布说明），检查失败时显示缓存版本状态。自动检查默认开启、**每次启动都检查**（已移除 24 小时节流）；关闭「自动检查更新」只静默普通更新提示，**强制更新检查不受开关控制**。自动检查失败静默不弹窗（缓存命中强制更新时离线仍弹），手动「检查更新」不受限制。

### `update.json` 清单（build32）
每个 Release 额外上传 `update.json`（与 IPA 同目录，可走相同下载线路），字段：`versionName`、`versionCode`、`tag`、`releaseNotes`（前 6 行可读文本）、`minBuild`、`forceUpdate`、`minVersionName`、`minVersionBuild`、`announcement`（启动弹窗远程文案），以及 `assets[]`（每项含 `name` / `size` / `sha256` / `downloadURL`，覆盖 adhoc-hotspot 与 unsigned 两个 IPA）。

- 检查流程：先解析最新 tag，再按线路回退请求该 tag 的 `update.json`；清单校验通过时**优先于 API 结果**，缺失/解析失败/tag 不一致则回退 API 的 asset `digest` 路径。
- 清单提供摘要 → 下载后 SHA-256 **强制校验**，不一致拒绝保存并自动尝试下一线路；全部失败提示切换线路重试。清单与 API 均无摘要 → 进入「无法校验完整性」确认态，须用户二次选择「仍然保留（自行承担风险）」或「删除未校验文件」，绝不静默通过，未确认前不提供分享入口。
- `minBuild > 0` 时低于该 build 的客户端强制更新；`forceUpdate=true` 等价于强制到该 Release 的 versionCode；`minVersionName`/`minVersionBuild` 是远程最低版本（版本感知：1.6.2 build48 低于最低 1.6.3 build4 也强制，只比 build 会漏判）；与 Release 说明中的 `min-build:` / `min-version:` / `[force]` 取较大值。
- 当前强制策略（build56 起）：只有低于防倒卖公告引入版 **1.6.3 build3** 的客户端强制更新，更新的版本只提示普通更新。Release 说明写 `min-version: 1.6.3-build3`（版本感知客户端，1.6.3 build4 起）+ `min-build: 50`（只比 build 号的旧客户端：1.6.2 build49 及更早、1.6.3 build1-3，50 为过渡编号门槛），不写 `[force]`；update.json 对应 `forceUpdate=false`、`minVersionName/minVersionBuild=1.6.3/3`、`minBuild=50`。
- 发布：CI tag 构建生成 Release 并上传两个 IPA 与 `update.json`；维护者也可用 Mac 上 `scripts/release-mac.py` 直传补充发布（CI runner 排队时），脚本调用 `.github/scripts/update_manifest.py generate` 计算两个 IPA 的 SHA-256/大小生成 `update.json`，与 IPA 一起上传并在发布后核实（用法见「自己编译与发布」）。
- 历史 Release 回填：Actions 手动运行 `Build IPA`，`backfill_tag` 填已有 tag（如 `v1.6.2-build31`）；`backfill_update_manifest` 只下载该 Release 现有 IPA、计算 SHA-256、生成 `update.json` 并仅替换同名资产（已存在先删再传），不触碰已有 IPA，可安全重复执行。

### 强制更新标记（Release 说明约定）
在 Release 正文**单独一行**写入任一标记（可在列表项、加粗或行内代码中）：`min-build: N`（低于 build `N` 强制更新）、`min-version: 1.6.3-build4`（低于该版本号+build 强制更新）或 `[force]`（等价于最低版本为该 Release 本身）；多者同时出现取较大值。当前版本低于生效最低版本时标记为强制更新：**弹窗不可关闭**，不提供「稍后」/「忽略此版本」，不可下拉关闭，只能「下载更新」或「打开 Release 页下载」，更新到最低版本后自动消失。标记行不出现在更新摘要里。

</details>

<details>
<summary><b>🔄 自动同步上游</b></summary>

固件与主题资产来自上游 [ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) 的 Release APK，同步全自动：

1. `sync-upstream` 工作流每天检查上游最新 Release；
2. 发现新版本 → 下载 APK → 提取 `assets/` 中的固件与三套主题 → 计算 SHA-256 更新清单；
3. 跑全量协议测试（含新固件校验用例，**任何失败或跳过都会中止同步**并开 Issue）；
4. 测试全绿 → 提交 `assets.json`、打 tag `v<上游版本>-build<N>` → 构建两个 IPA 与 `update.json` → 发布 Release，说明中附上游版本与资产哈希表（Mac 直传为补充，见「自己编译与发布」）。

仓库 Git 历史**不包含**第三方固件/主题二进制；CI 构建时临时从上游下载并打入 IPA。也可以按「自己编译与发布」用本地资产构建。

</details>

<details>
<summary><b>🛠 自己编译与发布</b></summary>

### 云端（推荐）
Fork 本仓库后，在 Actions 里手动运行 `Build IPA`，或推送到 `main` / 打 `v*` tag 自动构建。CI 做构建、协议测试，tag 构建发布 Release，产物即上面两个 IPA。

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

### 发布补充（维护者，Mac 直传）
本地构建出两个 IPA 后（adhoc 放 `adhoc<build>/`、unsigned 放 `out<build>/`，或用 `--adhoc` / `--unsigned` 显式指定），一键直传：

```bash
# 先 dry-run 看计划（不调用 gh、不发布）
python3 scripts/release-mac.py --version <版本> --build <build> \
    --changelog "MiOSFlasher v<版本> build<build>：<本次变更>" --dry-run
# 确认无误后去掉 --dry-run 正式发布
python3 scripts/release-mac.py --version <版本> --build <build> \
    --changelog "MiOSFlasher v<版本> build<build>：<本次变更>"
```

- 脚本自动生成 Release 说明（首行防倒卖文案 + `min-build: 50` + `min-version: 1.6.3-build3`，不写 `[force]`）与 `update.json`（复用 `.github/scripts/update_manifest.py`，落盘 `out<build>/update.json`），用已登录的 `gh` 创建/补传 Release（tag `v<版本>-build<build>`，资产为 adhoc-hotspot、unsigned、`update.json` 三件）。
- **幂等**：Release 已存在时不重复创建，只补传缺失/大小不一致的资产并同步标题/说明；重复运行结果一致。
- 发布前后会取消同 tag 排队/运行中的 Build IPA CI（找不到不报错），防止 CI 覆盖直传资产；发布后核实远端资产大小，并下载 `update.json` 与本地生成内容逐字段比对，不一致自动补传后复核。
- 变更说明也可用 `--notes-file <文件>` 传入；`--help` 看全部参数。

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
scripts/
  release-mac.py              Mac 一键直传发布 Release（补充方式，见「自己编译与发布」）
.github/workflows/
  build-ipa.yml               构建两种 IPA + 发布 Release
  sync-upstream.yml           每日同步上游固件/主题 + 发布 Release
  validate-themes.yml         主题市场投稿校验
```

协议实现（BLE 帧格式、Encryption2、OTA、MTH1）见 `Packages/MiOSFlasherCore/Sources/MiOSFlasherCore/` 下的 `NinebotFrame.swift`、`NinebotEncryption2.swift`、`TftOtaSession.swift`、`MthClient.swift`，回归测试在 `Packages/MiOSFlasherCore/Tests/`。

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

</details>

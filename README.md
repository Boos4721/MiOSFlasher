# MiOSFlasher · iOS

**九号 TFT 2.5.15「米系」仪表固件 / NTM 主题刷写器（iOS 版）**

[![Latest Release](https://img.shields.io/github/v/release/Boos4721/MiOSFlasher?label=release)](https://github.com/Boos4721/MiOSFlasher/releases)
![Platform](https://img.shields.io/badge/platform-iOS%2015%2B-lightgrey)
![Upstream](https://img.shields.io/badge/upstream%20firmware-v1.7.1-blue)
[![Theme Market](https://img.shields.io/badge/theme%20market-online-orange)](https://market.kto.cc.cd/market/index.json)
[![Web Editor](https://img.shields.io/badge/web%20editor-online-2ea44f)](https://ntm-theme-editor.boos6.workers.dev/)

给九号 TFT 仪表车主用的 iOS 工具：一键刷固件、换 NTM 主题、逛社区主题市场、刷前模拟器预览、只读看车况。当前正式版 **1.7.1 build81**，内置上游 v1.7.1 固件与主题，最低 iOS 15。build81 含跨版本刷机（低版本升级 2.5.15 与高版本强制降级均强警告加二次确认，A/B 分区自动写非激活分区）与刷机勾选「不保留主题数据」（默认不勾，勾选后刷前删除 /data/mios 下全部 .ntm 并逐个复查、没删净中止刷机）；跨版本、A/B 分区与删主题真车路径仍待验证。（build82 为预览包（同号重发，含 sidebar 长滑动修复）：继续修复 iOS 17 以下拖滚动条长滑动残影闪动，旧系统刷机页回 VStack 无回收、卡阴影降档、SectionCard 合成隔离，iOS 17+ 视觉不变；未正式发布，待 iOS 16 真机复测。build77 号保留给暂停中的 TFT 原生校验轨道，本版不含该校验补丁。build83 为蓝牙刷 TFT 预览包：刷写传输可选 Wi-Fi（默认）或蓝牙，蓝牙经 BLE IAP（板 0x23）跳过热点、复用全部校验/跨版本强警告/断点续传，含 Encryption2 counter 预算防护；主题仍只能 Wi-Fi 上传、DIS 仍只能蓝牙刷、「不保留主题数据」勾选时蓝牙路径阻止并说明需 Wi-Fi。未正式发布、未打 tag，待真车验证。）

**[⬇️ 下载最新 IPA](https://github.com/Boos4721/MiOSFlasher/releases/latest)** · [主题市场](https://market.kto.cc.cd/market/index.json) · [网页主题编辑器](https://ntm-theme-editor.boos6.workers.dev/)

| 简约 · Pure Minimal（市场） | ktm_990（市场） | Ranger · 墨色简约（市场） |
| --- | --- | --- |
| ![Pure Minimal 预览](themes/pure_minimal/preview.png) | ![ktm_990 预览](themes/ktm_990/preview.png) | ![Ranger 预览](themes/ranger/preview.png) |

> ⚠️ 刷机有风险。确认仪表 TFT 版本为 **2.5.15（0x025F）**，车辆静止、电量充足，备好回滚包；行车中不要操作。

> 致谢：iOS 原版作者 [Wwwht123](https://github.com/Wwwht123/mios-flasher-ios) · 固件与主题上游 [ampm801031-ux](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) · 本仓库维护：**Boos4721**

## ✨ 功能

**刷机**
- 一键流水线：连接 → 登录 → 读车机 Wi-Fi → 加入热点 → 校验 → 只读体检 → 确认 → 刷写 → 重连验证。build83 预览新增蓝牙传输：跳过热点经 BLE IAP 刷 TFT（明显慢于 Wi-Fi），主题/DIS 传输边界不变。
- 固件深度校验（D2X5 + MD5 + 结构），版本不对拦下；1.7.0 刷写 `status=3/4` 有界回退重试。
- 中断守卫：状态写前落盘，被杀后回来只读核对，**不自动继续危险写入**，恢复须重新确认手动开始。
- 本地 `.bin` 管理与强制刷入（跳过包头校验，免责声明 + 10 秒倒计时；加密包只能强制刷，有变砖风险，备好回滚包）。
- 灵动岛 / 锁屏实时活动显示刷写、上传、导出进度（iOS 16.2+）。

**主题与市场**
- 主题市场打开自动刷新，双列网格、长按放大预览；R2 主存储 + 边缘缓存、多域名自动切换，弹窗/域名/投稿开关走热配置，改完不用发新 IPA。
- 社区投稿 App 内一键提交，服务端校验后自动公开（slug 先到先得、可改 slug、简介可选、每 IP 每日上限 5 个）；批量管理支持批量导入/删除/投稿。PR 投稿见 [themes/README.md](themes/README.md)。
- 一键启用主题：体检确认后自动切内置 → 上传 → 激活 → 验证。手动上传先切回内置或删旧槽位，重传不覆盖启用中的旧槽位。
- v1.7.1：智能续航 v2、跳过开机动画、长按滚轮 1 秒快捷键；xiaomi_os/eva_system01 内置主题更新。
- v1.7.0：自定义键独立短/长按、按键事件 `EXT292..296`、平均能耗 `EXT290/291`、SU7 Ultra 赛道测速；/data 容量清理与文件管理器。
- 二维码分享与扫码导入，SHA-256 不匹配硬拒绝，绝不自动刷写。

**模拟器与演示视频**
- 真字节码离线模拟器：刷前预览驾驶、Boost、换挡、倒车、充电、来电、导航、夜间等场景，可调车速/档位/电量/天气/昼夜，支持 A/B 双主题对比与主题体检；30fps 渲染优化发热。
- 演示视频导出 854×480 H.264 MP4（30/60 fps、可烧字幕），分段检查点续导；build73 已修复 build72 原生导出丢色与动态文字翻转。

**车况与后台**
- 只读车况：版本、电量/电压、速度/档位/里程、灯光与历史曲线；读不到不补假值，未连接显示上次缓存。
- 后台保活与到期通知；iOS 后台宽限约 30 秒由系统决定，锁屏久了仍可能暂停。**刷机请保持前台、接电源、不锁屏、不远离热点**，切后台只是尽量续命。
- 应用内更新检查（低于 1.6.3 build3 强制更新）；配对密钥存 Keychain，日志脱敏可导出。

## 🖥️ 网页主题编辑器

[ntm-theme-editor.boos6.workers.dev](https://ntm-theme-editor.boos6.workers.dev/) —— 浏览器打开 `.ntm` 即可改调色板、文字、精灵、位置、署名，实时预览，分享链接只读 7 天。导出包过严格校验，刷入前建议先在 App 模拟器复核。

## 📥 下载与安装

到 [Releases](https://github.com/Boos4721/MiOSFlasher/releases) 下载，每版两个包加 `update.json`：

| 包 | 说明 |
| --- | --- |
| `…-unsigned.ipa` | 未签名，TrollStore 或自签工具 |
| `…-adhoc-hotspot.ipa` | 带 HotspotConfiguration entitlement，一键加入车机热点需要这个（需付费开发者账号签名） |

Sideloadly / AltStore / SideStore 自签导入，TrollStore 直接装 unsigned，或用 Xcode 选自己的 Team 编译。免费 Apple ID 自签 7 天过期需重签。免费账号无一键热点时自动降级为复制密码 + 手动连接引导，其余功能不受影响。

## 🚗 使用步骤

1. 仪表上电 → 打开 App → 按序列号连接你的车（首次 60 秒内按车把按键配对）。
2. 先固件后主题：一键刷机，刷完等冷却，App 自动重连验证版本。
3. 市场下载或一键启用主题，刷前先模拟器/编辑器预览。
4. 出问题到日志页搜索错误、导出脱敏日志反馈。

部分功能（模拟器手感、后台恢复、灵动岛续传、赛道测速等）已过测试与模拟器验证，尚待真机回报，欢迎反馈；刷机类请备好回滚包再试。

## 🛠 自己编译

```bash
brew install xcodegen
xcodegen generate
open MiOSFlasher.xcodeproj
```

- scheme `MiOSFlasher` 免费 Team 可编译；`MiOSFlasher-Hotspot` 含 Hotspot entitlement，需付费账号，仓库不硬编码 Team ID。
- 协议层测试：`cd Packages/MiOSFlasherCore && swift test`。
- CI：GitHub Actions（Intel runner）构建双 IPA，release-tag 匹配时自动发布；CircleCI 同步构建验证。内置固件构建时从上游拉取校验打入，随包保留；build 号永不重置。

## 📜 免责声明

本项目是对公开协议的互操作实现，不含厂商私有密钥或后端服务。刷机、改主题可能造成仪表无法启动或车辆功能异常，风险自负。资产版本号与哈希见 `assets.json`。

赞赏（EVM 通用链）：`0xe7308b335feD762e57d557c2A9c825d29732D17A`，转账前请确认网络与资产。

## 🙏 致谢与许可证

- iOS 原版作者：[Wwwht123](https://github.com/Wwwht123/mios-flasher-ios)
- 固件与主题上游：[ampm801031-ux](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware)
- 本仓库维护：**Boos4721**

本仓库新增代码以 MIT 许可证发布（见 [LICENSE](LICENSE)）；上游代码与资产权利归原作者，详见 [NOTICE](NOTICE)。

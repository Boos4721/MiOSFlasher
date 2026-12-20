# MiOSFlasher · iOS

**九号 TFT 2.5.15「米系」仪表固件 / NTM 主题刷写器（iOS 版）**

[![Build IPA](https://github.com/Boos4721/MiOSFlasher/actions/workflows/build-ipa.yml/badge.svg)](https://github.com/Boos4721/MiOSFlasher/actions/workflows/build-ipa.yml)
![Platform](https://img.shields.io/badge/platform-iOS%2015%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6-orange)
![Upstream](https://img.shields.io/badge/upstream%20firmware-v1.6.1-blue)

把 Android 版 MiOS Flasher（`com.mios.flasher`）**完整逆向后重写为 Swift / SwiftUI 的 iOS 实现**：BLE Encryption2 认证、固件 OTA、NTM 主题管理与 Android 原实现逐字节一致，云端自动编译产出可自签的 IPA。

> ⚠️ 刷机有风险。操作前请确认仪表 TFT 版本为 **2.5.15（0x025F）**，并保证车辆静止、电量充足。仅供自己车辆的固件升级与主题维护使用。

> 致谢：iOS 原版作者 [Wwwht123](https://github.com/Wwwht123/mios-flasher-ios) · 固件与主题上游 [ampm801031-ux / ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) · 本仓库维护：**Boos4721**

---

## ✨ 功能一览

### 刷机
- **一键刷机流水线**：连接 → 自动登录 → 读取车机 Wi-Fi → 自动加入热点 → 校验固件 → 分阶段刷写 → 冷却 → 重连验证版本，全程自动，仅在配对按键与刷机前确认时停下等你。
- **固件包深度校验**：D2X5 四分区 + MD5 + 结构校验，校验结果缓存，坏包刷不进去。
- **断点续传 + 重传状态**：OTA 中断可续，进度单调不回退，取消 3 秒内响应。
- **TFT 2.5.15 硬门槛**：版本不对直接拦下，不会误刷。

### 主题
- **一键启用主题**：自动切内置 → 上传 → 激活新槽位 → 验证，不用再手动腾槽位。
- **NTM 主题模拟器**：内置离线模拟器，刷之前先在手机上预览主题的驾驶舱、Boost、倒车、充电、来电、导航、音量 HUD 等全部场景，可调车速、档位、电量、天气、昼夜等遥测。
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
- **日志可导出**：脱敏后的日志一键导出为 `.txt` 分享，方便反馈问题。
- **自动同步上游**：CI 每天检查上游固件新版，自动同步固件与主题、跑全量测试、发布新 Release（见「自动同步」）。

---

## 📥 下载与安装

到 [Releases](https://github.com/Boos4721/MiOSFlasher/releases) 下载最新 IPA。每个 Release 提供两个包：

| 包 | 说明 |
| --- | --- |
| `…-unsigned.ipa` | 未签名，适合 TrollStore 或自签工具 |
| `…-adhoc.ipa` | ad-hoc 签名，适合自签测试环境 |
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
   - 刷机前会弹出确认（目标序列号 + IP + 固件版本），确认无误再开始；
   - 刷完等待冷却，App 会自动重连并验证新版本。
3. **换主题**：
   - 在「主题」页点任意主题的「一键启用」，或先点「模拟预览」在模拟器里看效果；
   - 也可以导入自己的 `.ntm` 文件（文件页导入 → 校验通过后一键启用）。
4. **出问题时**：到「日志」页导出脱敏日志，附上操作步骤反馈。

> 新主题不会自动覆盖正在启用中的旧槽位——一键启用已自动处理这一步；手动上传时请先切回内置或删除旧槽位。

---

## 🔄 自动同步上游

本仓库的固件与主题资产来自上游 [ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) 的 Release APK，同步全自动：

1. `sync-upstream` 工作流每天检查上游最新 Release；
2. 发现新版本 → 下载 APK → 提取 `assets/` 中的固件与三套主题 → 计算 SHA-256 更新清单；
3. 跑全量协议测试（含新固件校验用例，**任何失败或跳过都会中止发布**并开 Issue）；
4. 测试全绿 → 提交、打 tag `v<上游版本>-build<N>` → 构建两个 IPA → 发布 Release，说明中附上游版本与资产哈希表。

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
  Net/                        OTA / MTH1 通道、热点加入
  Simulator/                  NTM 主题模拟器（离线 JS VM + WKWebView）
  Views/                      卡片式 UI、日夜主题
Packages/MiOSFlasherCore/     纯协议核心（可独立测试）
  Sources/MiOSFlasherCore/    加密、帧格式、固件/主题校验、OTA、MTH1、车型识别
  Tests/                      协议与校验回归测试
.github/workflows/
  build-ipa.yml               构建三种 IPA + 发布 Release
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

## 🙏 致谢

- iOS 原版作者：[Wwwht123](https://github.com/Wwwht123/mios-flasher-ios)
- 固件与主题上游：[ampm801031-ux](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware)
- 本仓库维护：**Boos4721**

## 📄 许可证

本仓库新增代码以 MIT 许可证发布（见 [LICENSE](LICENSE)）；上游代码与资产的权利归其原作者所有，详见 [NOTICE](NOTICE)。

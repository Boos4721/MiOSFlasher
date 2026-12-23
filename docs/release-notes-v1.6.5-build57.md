# MiOSFlasher v1.6.5 build57

闲鱼倒卖狗死全家：本软件免费开源，禁止倒卖。

min-build: 50
min-version: 1.6.3-build3

适配上游 [ampm801031-ux/ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) release **v1.6.5**（tag `v1.6.5-build57`）。build 号从 56 继续递增为 57，不按上游版本重新计数，老版本可正常检测更新。强制更新阈值保持不变：只有低于防倒卖公告版 1.6.3 build3 才强制，新版只提示普通更新（update.json 的 `forceUpdate` 为 false、`minVersionName/minVersionBuild` 为 1.6.3/3、`minBuild` 为 50）。

## 变更

- **同步上游 v1.6.5 固件与四套内置主题**：固件 `mios-tft.bin` 4,165,222 B（SHA-256 `7a0cba320f928dc5d0cdc5b36ca7c8ef03cbc5890dc847d625c4c6dfd9bfa3ed`）；`xiaomi_os.ntm` 833,952 B、`eva_system01.ntm` 473,620 B、`bmw_id8.ntm` 961,528 B、`ktm_track_big.ntm` 495,280 B，全部按 assets.json 大小/SHA-256 校验后内置。降级列表新增 v1.6.5 置顶（保留 v1.6.4 等旧版）。
- **固件级全屏「主题管理」列表页**：设置左侧第 5 项独立一级菜单（新 flag `NTM_FLAG_SET_CAT4_THEME`），滚轮浏览、确认才切换；旧主题兼容，经「仪表设置 -> 主题管理」同样弹出全屏列表。
- **TCS 关闭切 X1/X2 误显开启修复**（固件）：`EXT_SYS_TCS_ON=164` 值 2 = 赛道关闭，正确显示关闭；模拟器同步对齐，TCS 关闭且 X1/X2 档时 EXT164 注入 2。
- **大主题切换内存竞争误报 `status=4` 修复**（固件）：CRC32 加速、坏槽位自动跳过。iOS 侧提交/切换 Poll timed out 已有自动回查目录对账（按 slug/体积/CRC 核对），本版补齐「[试跑未转正]」状态提示文案：已写入但未启用时明确标注并引导手动启用。
- ⚠️ **升级提醒**：更新主题前先切回内置或删除旧槽位，重新上传新版主题不会自动覆盖正在启用中的旧槽位。
- 含 build56 全部内容：强制更新阈值（低于 1.6.3 build3 才强制）、只读车况上次连接缓存、灵动岛 / 锁屏 Live Activity、后台刷写保活、/data 容量卡与残留清理、一键刷机实时进度折叠卡、全界面交互优化、老版本过渡编号、降级列表折叠、配对自动热点、防倒卖弹窗热更新、扫描自动连热点、滑动修复、固件降级回退、演示视频优化。

## 下载

- `MiOSFlasher-1.6.5-build57-unsigned.ipa`：未签名版，用你自己的证书/工具签名安装（签名时需一并签 Widget 扩展）。
- `MiOSFlasher-1.6.5-build57-adhoc-hotspot.ipa`：带 Hotspot 能力的 ad-hoc 版（需付费开发者账号签名后一键连热点；免费签名自动降级为复制密码）。

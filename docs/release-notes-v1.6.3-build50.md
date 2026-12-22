# MiOSFlasher v1.6.3 build50

闲鱼倒卖狗死全家：本软件免费开源，禁止倒卖。

[force]
min-build: 50
min-version: 1.6.3-build50

适配上游 [ampm801031-ux/ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) release **v1.6.3**（tag `v1.6.3-build50`）。

## 变更

- **老版本过渡版（build 号接续）**：1.6.2 build49 及更早的旧版更新检查只比较 build 号，检测不到 1.6.3 build1–build5。本版功能与 1.6.3 build5 完全相同，仅 build 号接续为 50（大于旧版最大 build49），旧版检查更新即可发现并强制更新到本版；此后 build 号从 50 继续递增（51、52……），不再按上游版本重新计数，旧版与新版都能正常检测后续更新。已装 1.6.3 build1–build5 的也请更新到 build50 统一编号。
- 含 build5 全部内容：固件降级列表默认折叠、配对成功自动加入热点、刷机须知优化、固件降级下载交互（确认/进度/速度/重试）、老版本强制更新与防倒卖弹窗文案热更新、扫描自动连热点、滑动修复、固件降级回退（v1.6.3–v1.2.0 代理下载）、演示视频优化。

## 下载

- `MiOSFlasher-1.6.3-build50-unsigned.ipa`：未签名版，用你自己的证书/工具签名安装。
- `MiOSFlasher-1.6.3-build50-adhoc-hotspot.ipa`：带 Hotspot 能力的 ad-hoc 版（需付费开发者账号签名后一键连热点；免费签名自动降级为复制密码）。

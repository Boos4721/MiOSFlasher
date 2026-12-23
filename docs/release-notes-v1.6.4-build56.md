# MiOSFlasher v1.6.4 build56

闲鱼倒卖狗死全家：本软件免费开源，禁止倒卖。

min-build: 50
min-version: 1.6.3-build3

适配上游 [ampm801031-ux/ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) release **v1.6.4**（tag `v1.6.4-build56`）。build 号从 55 继续递增为 56，不按上游版本重新计数，老版本可正常检测更新。

## 变更

- **强制更新阈值下调**：防倒卖公告（闲鱼倒卖狗死全家）是 1.6.3 build3 引入的，从本版起只有低于 1.6.3 build3 的版本才强制更新，1.6.3 build3 及之后的新版本只提示普通更新、不再强制。`min-version: 1.6.3-build3` 给版本感知客户端（1.6.3 build4 起）；`min-build: 50` 给只比 build 号的旧客户端（1.6.2 build49 及更早靠过渡编号 50 才能被强制，1.6.3 build1-3 的旧解析器同理，其中 build3 的强制弹窗可点「稍后」）。本版不再写 force 强制标记，update.json 的 `forceUpdate` 为 false、`minVersionName/minVersionBuild` 为 1.6.3/3、`minBuild` 为 50。
- 含 build55 全部内容：只读车况显示上次连接车辆信息、灵动岛 / 锁屏 Live Activity 刷写与主题上传进度、后台刷写保活、上游 v1.6.4 固件与 xiaomi_os 同步、/data 容量卡与残留清理、一键刷机实时进度折叠卡、全界面交互优化、老版本过渡编号、降级列表折叠、配对自动热点、防倒卖弹窗热更新、扫描自动连热点、滑动修复、固件降级回退、演示视频优化。

## 下载

- `MiOSFlasher-1.6.4-build56-unsigned.ipa`：未签名版，用你自己的证书/工具签名安装（签名时需一并签 Widget 扩展）。
- `MiOSFlasher-1.6.4-build56-adhoc-hotspot.ipa`：带 Hotspot 能力的 ad-hoc 版（需付费开发者账号签名后一键连热点；免费签名自动降级为复制密码）。

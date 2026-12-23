# MiOSFlasher v1.6.4 build55

闲鱼倒卖狗死全家：本软件免费开源，禁止倒卖。

[force]
min-build: 55
min-version: 1.6.4-build55

适配上游 [ampm801031-ux/ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) release **v1.6.4**（tag `v1.6.4-build55`）。build 号从 54 继续递增为 55，不按上游版本重新计数，老版本可正常检测更新。

## 变更

- **只读车况显示上次连接车辆信息**：认证只读刷新成功后快照落盘缓存；未连接打开车况页时显示上次连接车辆的版本、电量、里程、档位与当前主题，顶部标注「上次连接车辆信息（缓存）」与捕获时间（跨天带日期），不冒充实时数据。连接并认证后点刷新自动换成实时车况并更新缓存；从未连接过仍显示原空状态。缓存内 SN 为脱敏值。
- 含 build54 全部内容：灵动岛 / 锁屏 Live Activity 刷写与主题上传进度、后台刷写保活、上游 v1.6.4 固件与 xiaomi_os 同步、/data 容量卡与残留清理、一键刷机实时进度折叠卡、全界面交互优化、老版本过渡编号、降级列表折叠、配对自动热点、强制更新与防倒卖弹窗热更新、扫描自动连热点、滑动修复、固件降级回退、演示视频优化。

## 下载

- `MiOSFlasher-1.6.4-build55-unsigned.ipa`：未签名版，用你自己的证书/工具签名安装（签名时需一并签 Widget 扩展）。
- `MiOSFlasher-1.6.4-build55-adhoc-hotspot.ipa`：带 Hotspot 能力的 ad-hoc 版（需付费开发者账号签名后一键连热点；免费签名自动降级为复制密码）。

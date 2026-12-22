# MiOSFlasher v1.6.3 build4

闲鱼倒卖狗死全家：本软件免费开源，禁止倒卖。

[force]
min-version: 1.6.3-build4

适配上游 [ampm801031-ux/ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) release **v1.6.3**（tag `v1.6.3-build4`）。

## 变更

- **老版本强制更新**：update.json 远程配置最低版本（`minVersionName`/`minVersionBuild`，本版设为 1.6.3 build4），低于最低版本启动即弹强制更新弹窗，**不可关闭**（无「稍后」/「忽略」，不可下拉关闭），只能下载更新或打开 Release 页下载，更新后自动消失。最低版本按「版本号+build」比较，1.6.2 build48 这类 build 号更大的旧版同样触发；强制更新检查不受「自动检查更新」开关控制，离线时缓存命中也弹。
- **启动弹窗文案热更新**：防倒卖弹窗文案经 update.json `announcement` 远程下发，旧版在更新弹窗首行显示同文案「闲鱼倒卖狗死全家」。
- 含 build3 全部内容：扫描到车机自动连接热点、启动防倒卖弹窗、滑动修复。

## 下载

- `MiOSFlasher-1.6.3-build4-unsigned.ipa`：未签名版，用你自己的证书/工具签名安装。
- `MiOSFlasher-1.6.3-build4-adhoc-hotspot.ipa`：带 Hotspot 能力的 ad-hoc 版（需付费开发者账号签名后一键连热点；免费签名自动降级为复制密码）。

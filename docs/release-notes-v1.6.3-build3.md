# MiOSFlasher v1.6.3 build3

闲鱼倒卖狗死全家：本软件免费开源，禁止倒卖。

适配上游 [ampm801031-ux/ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) release **v1.6.3**（tag `v1.6.3-build3`）。

## 变更

- **扫描到车机自动连接热点**：「自动连接我的车」默认开启（显式关闭过的保持关闭）。扫描到已记住的车后自动连接、自动登录，认证成功后自动读取车机 Wi-Fi 参数并加入热点验证连通，不再需要手动点「通过蓝牙读取车机 Wi-Fi 参数」。一键刷机流水线与刷后核对期间不抢占；每轮认证只自动触发一次，失败不循环重试，可手动重试。无已保存密钥时仍需临时配对按车把键，配对认证后同样自动继续。
- **启动弹窗**：每次启动弹出「闲鱼倒卖狗死全家」防倒卖声明，确认后关闭；新旧版本 IPA 均带；文案经 update.json `announcement` 远程热更新，旧版在更新弹窗中显示同文案。
- **滑动修复**：刷机首页 LazyVStack 改 VStack、主题页 List 改 ScrollView+VStack，修复旧 iOS 上变高卡片高度估算导致的「往下滑再往上滑滑不完/回不到顶」；主题页下拉刷新保留。

## 下载

- `MiOSFlasher-1.6.3-build3-unsigned.ipa`：未签名版，用你自己的证书/工具签名安装。
- `MiOSFlasher-1.6.3-build3-adhoc-hotspot.ipa`：带 Hotspot 能力的 ad-hoc 版（需付费开发者账号签名后一键连热点；免费签名自动降级为复制密码）。

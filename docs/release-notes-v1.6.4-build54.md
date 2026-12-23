# MiOSFlasher v1.6.4 build54

闲鱼倒卖狗死全家：本软件免费开源，禁止倒卖。

[force]
min-build: 54
min-version: 1.6.4-build54

适配上游 [ampm801031-ux/ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) release **v1.6.4**（tag `v1.6.4-build54`）。build 号从 53 继续递增为 54，不按上游版本重新计数，老版本可正常检测更新。

## 变更

- **灵动岛 / 锁屏 Live Activity**：固件刷写与主题上传开始后自动启动实时活动，灵动岛紧凑态显示图标与百分比，长按展开显示阶段、进度条与速率/剩余，锁屏同步显示；完成变绿、失败变红并保留约 30 秒。需 iOS 16.2+ 且系统开启「实时活动」（设置 > MIOS Flasher > 实时活动），低版本自动降级为仅后台保活，不影响刷写。
- **后台刷写保活**：刷写/上传期间申请 UIKit 后台运行时间并开启蓝牙后台模式，切后台或锁屏后传输继续、进度在灵动岛更新。iOS 后台时间有限（通常几十秒到数分钟），到期日志会提示回到前台；长时间刷写仍建议保持前台并连接电源。
- 含 build53 全部内容：上游 v1.6.4 固件与 xiaomi_os 同步、/data 容量卡与残留清理、一键刷机实时进度折叠卡、全界面交互优化、老版本过渡编号、降级列表折叠、配对自动热点、强制更新与防倒卖弹窗热更新、扫描自动连热点、滑动修复、固件降级回退、演示视频优化。

## 下载

- `MiOSFlasher-1.6.4-build54-unsigned.ipa`：未签名版，用你自己的证书/工具签名安装（签名时需一并签 Widget 扩展）。
- `MiOSFlasher-1.6.4-build54-adhoc-hotspot.ipa`：带 Hotspot 能力的 ad-hoc 版（需付费开发者账号签名后一键连热点；免费签名自动降级为复制密码）。

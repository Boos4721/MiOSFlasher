# MiOSFlasher v1.6.4 build53

闲鱼倒卖狗死全家：本软件免费开源，禁止倒卖。

[force]
min-build: 53
min-version: 1.6.4-build53

适配上游 [ampm801031-ux/ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) release **v1.6.4**（tag `v1.6.4-build53`）。build 号从 52 继续递增为 53，不按上游版本重新计数，老版本可正常检测更新。

## 变更

- **内置固件同步上游 v1.6.4**：`mios-tft.bin` 4,164,709 B，SHA-256 `b768ebd6c8c1f6548fe09d09c4291ad35398a3693c1d1684caf54f4b3ef8eb1b`（与上游 `mios-tft_v1.6.4.bin` 一致）。`assets.json` 同步至 v1.6.4（`miosflasher_v1.6.4.apk`）。固件降级回退列表新增 v1.6.4（内置），v1.6.3 起均为降级。
- **内置主题同步 v1.6.4**：小米澎湃 OS · 光域 `xiaomi_os.ntm` 更新为 892,132 B（实时充电电压/功率、开机零接缝交接、设置文本预烘焙）；EVA / BMW / KTM 与原厂 2.5.15 回滚包不变。提醒：重传新版主题不会覆盖启用中的旧槽位，先切回内置或删旧槽位再上传。
- **/data 容量与一键清理残留**：主题页新增 /data 分区容量卡（总容量/已用/剩余/MiOS 占用/可清理残留），可一键回收未被槽位引用的旧 A/B 主题与 `stage.tmp` 残留（FS_STAT/FS_LIST/FS_DELETE 协议与上游一致）；旧固件自动提示不支持，不影响目录刷新。大主题防碎片原子提交由 v1.6.4 固件完成。
- **模拟器电池电流寄存器**：EXT 287/288/289 改为 DIS 动力电池电流（放电为正、充电为负）与有效位，配合 EXT 190/191 电压可算真实充/放电功率；xiaomi_os 充电页电压/功率显示可在模拟器预览。
- 含 build52 全部内容：一键刷机实时进度折叠卡、全界面交互优化、老版本过渡编号、降级列表折叠、配对自动热点、强制更新与防倒卖弹窗热更新、扫描自动连热点、滑动修复、固件降级回退、演示视频优化。

## 下载

- `MiOSFlasher-1.6.4-build53-unsigned.ipa`：未签名版，用你自己的证书/工具签名安装。
- `MiOSFlasher-1.6.4-build53-adhoc-hotspot.ipa`：带 Hotspot 能力的 ad-hoc 版（需付费开发者账号签名后一键连热点；免费签名自动降级为复制密码）。

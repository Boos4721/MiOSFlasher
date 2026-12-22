# MiOSFlasher v1.6.3 build2

适配上游 [ampm801031-ux/ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) release **v1.6.3**（tag `v1.6.3-build2`）。

## 变更

- **固件降级回退**：刷机卡新增「固件版本（降级回退）」列表 v1.6.3（内置）/ v1.6.2 / v1.6.1 / v1.6.0 / v1.5.0 / v1.4.0 / v1.3.0 / v1.2.0，标注内置/降级、日期与大小；下载走代理线路（gh-proxy.com 首选，失败回退其余代理与直连），可取消并显示当前线路；下载后校验大小与 D2X5 结构，通过才载入为自定义固件，降级包有明确警告（缺 EXT199 等新寄存器）。回原厂仍用「原厂 2.5.15 回滚包」。
- **模拟器演示视频优化**：新增灯光/自动大灯幕（近光→远光→自动）与胎压监测幕（正常→无数据自动隐藏，低压报警幕随后展示）；夜间模式幕同步自动大灯；提醒通知幕带模拟通知；场景时长优化（开机 3.4s 容纳完整开机动画、报警/子页面/回驾驶舱 2.5s、倒车 4s），共 23 幕约 65.4s；字幕默认关闭不变。
- **CI build 号单一事实源**：BUILD_NUMBER 从 project.yml 的 CURRENT_PROJECT_VERSION 派生，升 build 不再需要改 workflow。

## 下载

- `MiOSFlasher-1.6.3-build2-unsigned.ipa`：未签名版，用你自己的证书/工具签名安装。
- `MiOSFlasher-1.6.3-build2-adhoc-hotspot.ipa`：带 Hotspot 能力的 ad-hoc 版（需付费开发者账号签名后一键连热点；免费签名自动降级为复制密码）。

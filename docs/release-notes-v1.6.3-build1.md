# MiOSFlasher v1.6.3 build1

适配上游 [ampm801031-ux/ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware) release **v1.6.3**。版本号随上游：1.6.3，build 号重新计数为 build1（tag `v1.6.3-build1`）。

## 变更

- **内置固件更新为上游 v1.6.3**：`mios-tft.bin` 4,162,727 B，SHA-256 `8aaac7090f0c785706a96bac9c4d962c7eaa532520f1912975cf80536a6dd65b`（与上游 release 产物 `mios-tft_v1.6.3.bin` 一致，已下载校验）。`assets.json` 同步至 v1.6.3（`miosflasher_v1.6.3.apk`）。
- **内置主题同步 v1.6.3**：新增置顶「小米澎湃 OS · 光域」`xiaomi_os.ntm`（886,664 B）；`eva_system01.ntm` 更新为 463,316 B；BMW/KTM 不变。原厂 2.5.15 回滚包不变。
- **模拟器新增 EXT_GEAR_RAW (199) 原始档位**：档位选择器顺序 P R H A E C F D S X1 X2（E 与 S 是两个独立档位，没有 ES 档）。原始值 E=0、C=1、F=2、D=3、S=4（C/F 由上游 1.6.3 eva_system01/xiaomi_os 主题字节码比较值反推确认），C 映射 GEAR_ID 3、F 映射 4，靠 EXT199 与 D/S 区分，1.6.3 主题可正确显示 E/C/F/D/S 全档位。
- **导出演示视频字幕默认关闭**：「烧录场景字幕」每次打开默认关，需要时手动开启。
- **模拟器灯光卡支持远近光 + 自动大灯**：大灯选项 关/近光/远光/自动，下发 NR_BEAM_ON + EXT_IND_BEAM_MODE (180：近光=1、远光=3、自动=4) + EXT_IND_POS_LIGHT (181) + EXT_IND_AUTO_LIGHT (194：自动=1)。
- **更新检查版本比较**：先比 versionName 再比 build，1.6.3 build1 对 1.6.2 build49 正确识别为更新（旧版 App 仅比 build，需手动下载本版一次）。
- README 上游徽章、主题市场 `firmware` 字段更新为 1.6.3。

## 资产校验（v1.6.3）

| Asset | Role | Size | SHA-256 |
| --- | --- | ---: | --- |
| `mios-tft.bin` | firmware | 4,162,727 B | `8aaac7090f0c785706a96bac9c4d962c7eaa532520f1912975cf80536a6dd65b` |
| `Stock_TFT_2.5.15_FullAB_Rollback.bin` | rollback | 3,995,664 B | `5e1ad2ce64c94f03183f2679c8ab5abc6c83dca2040d34332291b1be55db0a6a` |
| `eva_system01.ntm` | theme | 463,316 B | `9014288daf28ea9e7b53bc39df85cc0720cd0a70a237209e0b73a52d73f2bb2b` |
| `bmw_id8.ntm` | theme | 950,664 B | `d0bfc31a0dbbd896e9b9138dab099427e02b62e765ee2d4c56b428e2db511f1a` |
| `ktm_track_big.ntm` | theme | 482,000 B | `de5bf4ad90fb6c656d62e5077027c0d66138dc281a2187200bc4c33e960a2e05` |
| `xiaomi_os.ntm` | theme | 886,664 B | `a2c3bc11779e8335fd0f62eded534e67062fa252ba4404d7ba689531d86a44cb` |

## 下载

- `MiOSFlasher-1.6.3-build1-unsigned.ipa`：未签名版，用你自己的证书/工具签名安装。
- `MiOSFlasher-1.6.3-build1-adhoc-hotspot.ipa`：带 Hotspot 能力的 ad-hoc 版（需付费开发者账号签名后一键连热点；免费签名自动降级为复制密码）。

> 同版重发：本版与上一版同为 1.6.3 build1，校验和已变，App 不会提示更新，请手动重装。

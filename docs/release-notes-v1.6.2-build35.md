# MiOSFlasher v1.6.2-build35

基于上游固件 `v1.6.2`（ampm801031-ux/ninebot-tft-miui-firmware）。本版补上模拟器的 READY 控制、修正 C/F 档位说明与 A 档助力语义，并按实测结果重整主题分享线路。

## 模拟器：READY 开关

- 档位区新增 **READY 开关**（下发 `NR_READY`）：默认随档位（P/H 关、骑行档开），手动切换后保持到下次换档；未 READY 时车速与功率归零，与真车行为一致。
- H 档可手动切到 READY（坡道驻车就绪态：GEAR_ID 0 + READY + 坡道驻车）。
- 演示视频幕序更新：开机幕后先停在 P 档等 READY 点亮，随后挂 D 起步巡航（开机 → READY 点亮 → 巡航），巡航终点车速仍为 88，与全屏幕幕连续。

## 模拟器：C/F 档位与 A 档语义

- C（滑行）/ F（激烈）档位说明补齐：固件映射 GEAR_ID 3/4（与 D/S 同值），主题按其档位字母设置显示 C/F 或 D/S；档位控件标签保持 C/F 并标注固件值。
- A 档修正为**助力推行**语义（低速辅助功率），不再按空挡处理；遥测回放可识别录制中的 C/F 档位字母。

## 主题分享线路重整（实测驱动）

- 移除 **litterbox**（服务端持续返回 500/412，实测不可用）与 **0x0.st**（服务端已停服）。
- 新增 **filebin.net** 线路：原始字节 POST 到 `https://filebin.net/{bin}/{filename}`，响应 JSON 核对 `file.bytes` 与上传大小一致才算成功；直链 6 天过期，界面如实标注。接收端跟随其 302 重定向（storage.filebin.net），仍按 SHA-256 硬校验，不匹配直接拒绝。
- 新增 **uguu.se** 短时效兜底线路（约 3 小时过期，界面标注「未验证国内可达」）：multipart `files[]` 上传，响应 JSON `files[0].url` 校验域名与大小。
- **多线路冗余上传**（自动模式默认开启，可关）：catbox + filebin 同时上传，二维码深链带主链 `url` + 备用链 `alt`；接收端按主链 → 备用链顺序逐条下载，任一链成功且 SHA-256 通过即导入，全部失败才报错并逐条列明原因。旧二维码（单链）完全兼容。双链均失败时自动回退 uguu。
- **jsDelivr 镜像**：GitHub `blob`/`raw` 与 `raw.githubusercontent.com` 直链自动生成 `cdn.jsdelivr.net/gh/{user}/{repo}@{branch}/{path}` 镜像，接收端优先镜像下载、原链备用；粘贴直链生成二维码时同样附带镜像备用链。
- 线路失败文案显示服务端状态，如「catbox 服务异常（HTTP 500），已自动切换下一线路」，不再只报 HTTP 码；多线路结果逐条列出成功/失败。
- 旧版本分享历史中的 litterbox/0x0.st 记录保留显示（线路降级标注），不会因线路移除丢失整表历史。

## 内置简约主题

- 内置主题「简约 · pure_minimal」随包更新至最新交付包：684,000 B，CRC32 `0xee4e4f7d`，SHA-256 `b3295581a4044c3e0271011d4b422da701b6a088084e84127a8111d0191b1505`（与仓库 `builtin-themes/builtin-themes.json` 记录一致，构建时校验）。

## 验证

- `swift test` 354/354 通过（0 失败、0 跳过），新增 READY 默认/覆盖/归零、演示视频 READY 点亮幕序、filebin/uguu 请求构造与响应解析、多链 payload 编解码与旧格式兼容、jsDelivr 转换、接收端多链回退顺序、失败文案、旧历史兼容等用例。
- 模拟器帧验证：READY 关闭时简约主题车速归零；C/F 档位控件与固件标注正确（主题画布 C/F 字母与 READY 药丸随简约主题新包一并验证）。
- 分享线路真机待验证：filebin/uguu 在国内手机网络的可达性（catbox 已由实测确认可用）。

## 下载

- `MiOSFlasher-1.6.2-build35-unsigned.ipa`：未签名版，用你自己的证书/工具签名安装。
- `MiOSFlasher-1.6.2-build35-adhoc-hotspot.ipa`：带 Hotspot 能力的 ad-hoc 版（需付费开发者账号签名后一键连热点；免费签名自动降级为复制密码）。
- `update.json`：应用内更新检查清单（含各资产大小与 SHA-256）。

最低系统版本 iOS 15.0。

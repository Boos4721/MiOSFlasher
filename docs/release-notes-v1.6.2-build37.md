# MiOSFlasher v1.6.2 build37

> 本版为 build36 修订版之后的修复版，版本号提升至 37，App 内更新检查会正常弹窗提示（update.json 校验 SHA-256）。

## 修复

- **分享主题扫码导入误报「SHA-256 不匹配」**：filebin 等分享主机会按 User-Agent 区分浏览器与下载器——iOS 默认标识被当成浏览器，返回 HTML 落地页而非主题文件，于是校验必然不匹配。现下载请求统一使用下载器标识（UA 含 curl 标识 + `Accept: application/octet-stream`，所有线路生效：catbox / filebin / uguu / jsDelivr / 自定义直链），filebin 直链可正常下载并通过 SHA-256 校验。
- **下载到网页时明确报错并自动换链**：下载后先嗅探 Content-Type 与正文、再验 NTM1 魔数；若主机返回 HTML 页面，报「下载到网页而非主题文件」并自动尝试兜底标识与下一条备用链，不再误报 SHA-256 不匹配。非 NTM 包报「文件头不是 NTM1」。

## 安装说明

- Release 提供 unsigned 与 adhoc-hotspot 两个 IPA；adhoc-hotspot 版带 HotspotConfiguration entitlement，需自行签名安装（热点一键连接需要付费 Apple Developer 账号的 Hotspot 能力）。
- 已装 build36（含修订版）的用户：App 打开后会自动检查更新并弹窗，下载后请自行签名安装；也可直接下载本 Release 的 IPA 手动安装。
- 最低系统版本 iOS 15.0。

## 真机待验

- filebin / catbox 分享二维码扫码导入（下载→SHA-256 校验→预览→确认导入）。
- 路测合成视频：实车录制（GPS+遥测）导出、地图瓦片加载、保存相册。
- 60fps 演示视频在真机导出的耗时与文件体积。
- 内置简约更新提示与下载校验；C/F 档位与 READY 在实车显示。

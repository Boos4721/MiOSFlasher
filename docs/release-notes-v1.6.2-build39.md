# MiOSFlasher v1.6.2 build39

> 本版修复分享主题上传全线路失败的问题，版本号提升至 39，App 内更新检查会正常弹窗提示（update.json 校验 SHA-256）。

## 修复

- **分享上传报「SSL 错误」**：catbox / litterbox 的 WAF 会对非浏览器 User-Agent 直接重置 TLS 连接，App 旧上传标识被拦截，表现为「发生了 SSL 错误，无法建立与该服务器的安全连接」。现上传请求改用浏览器兼容标识（与下载请求严格分离，下载仍用下载器标识），multipart boundary 改为随机生成，catbox 上传恢复正常。
- **新增 litterbox 线路（72 小时过期）**：换浏览器标识后 litterbox 恢复可用，重新加入自动线路（catbox → litterbox → filebin → uguu）；冗余上传改为 catbox + litterbox 双链，不足两条成功时自动继续 filebin / uguu 补齐备用链。
- **filebin HTTP 507 如实提示并自动重试**：507 为 filebin 服务端存储不足，现明确提示「服务端存储不足」，并在同一线路间隔 3 秒自动重试一次后再换线；传输层错误（TLS 重置 / 连接中断 / 超时）同样自动重试一次，失败原因按类型给出人话说明。
- **下载标识链扩展**：接收端下载依次尝试下载器标识 → curl 标识 → 浏览器标识，覆盖 filebin 返回 HTML 与 catbox 系 CDN 重置连接两类主机行为。
- 全部线路失败时给出可操作提示（切换网络重试 / 稍后再试 / 改用粘贴直链）。
- 内置简约主题更新至 750,496 B 波形修复版（CRC32 0x10f42746）。

## 安装说明

- Release 提供 unsigned 与 adhoc-hotspot 两个 IPA；adhoc-hotspot 版带 HotspotConfiguration entitlement，需自行签名安装（热点一键连接需要付费 Apple Developer 账号的 Hotspot 能力）。
- 已装旧版的用户：App 打开后会自动检查更新并弹窗，下载后请自行签名安装；也可直接下载本 Release 的 IPA 手动安装。
- 最低系统版本 iOS 15.0。

## 真机待验

- 分享上传：catbox / litterbox / filebin 三条线路在手机网络下上传生成二维码。
- 扫码导入：catbox / litterbox / filebin 二维码下载→SHA-256 校验→预览→确认导入。
- 极简 / 浮岛波形修复版真机：日夜与主副色调切换、Dock 滚轮唤醒、开机与弹窗动画。

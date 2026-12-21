# MiOSFlasher v1.6.2 build42

> 本版将 App 内置的简约主题更新为闪烁修复版，版本号提升至 42，App 内更新检查会正常弹窗提示（update.json 校验 SHA-256）。

## 更新

- **内置简约主题更新至闪烁修复版**（pure_minimal 759,008 B，CRC32 0x1025abc5）：闪烁时钟改为激活锁定——无闪烁源时保持静止，转向激活时从亮相位开始推进，修复时间、档位等静态元素持续闪烁的问题。内置主题清单（builtin-themes/pure_minimal.json 与 builtin-themes.json）已同步新包的 version/size/sha256/crc32，App 启动检查即可发现主题更新；已装旧版的用户也可直接在 App 内更新内置主题，无需重新刷机 App 本身以外的文件。

## 安装说明

- Release 提供 unsigned 与 adhoc-hotspot 两个 IPA；adhoc-hotspot 版带 HotspotConfiguration entitlement，需自行签名安装（热点一键连接需要付费 Apple Developer 账号的 Hotspot 能力）。
- 已装旧版的用户：App 打开后会自动检查更新并弹窗，下载后请自行签名安装；也可直接下载本 Release 的 IPA 手动安装。
- 最低系统版本 iOS 15.0。

## 真机待验

- 简约主题：静止画面下时间、档位等元素不再闪烁；转向/双闪闪烁相位正常（激活即亮）。
- 延续 build41 清单：路测合成视频导出、换电车型体检、分享上传/扫码导入、主题波形切换。

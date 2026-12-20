# 协议要点（逆向结论）


### 3.1 BLE（Nordic UART 或 Ninebot 私有 UART）

- 服务：`6E400001-B5A3-F393-E0A9-E50E24DCCA9E`（TX `…0002` / RX `…0003`），否则 `6E400001-0000-0000-006E-696E65626F74`。
- 明文帧：`5A A5 len dst cmd index payload…`（无校验，完整性靠 Encryption2 的 MAC）。
  - `cmd`：`1` READ、`2` WRITE、`3` WRITE_NR、`4` READ_RESP、`5` WRITE_RESP
  - `board`：`35` TFT、`1` DIS、`62` APP（本机源地址）
- 登录握手：
  1. 发加密 initial 帧 `5AA5003E045B00` → 回 `cmd=4, index=0x5B`，`frame[6]` 表示车辆是否已存密钥，`frame[7..23]` 为 authParameter，`frame[23..37]` 为 14 位 SN。
  2. 首次配对：`0x5C` + 32 B 随机 secret（60 s 内按车把键）→ `frame[6]==1` 成功 → 密钥 = `secret[0..16]`。
  3. 认证：`0x5D` + SN → 回 `index=0x5D`，`frame[6]==1` 为成功。
- 寄存器格式：`rw` 后**小端**（`u16le` / `u32le`），与 IAP 帧的**大端** checksum 相反，实现里严格区分。

### 3.2 Encryption2

```
initialMask = AES128(SHA1(name[0..16] + CONST)[0..16], CONST)      CONST = 97CFB802844143DE56002B3B34780A5D
sessionKey  = SHA1(password16 + auth16)[0..16]
frame       = header[3] + counterXor(body) + MAC[4] + counter(hi,lo)
nonce(13)   = [0,0,cnt_hi,cnt_lo, auth[0..8]]
counterXor  = AES(sessionKey, [1]+nonce+[0]+[blockIndex])      逐 16 B 块
MAC         = AES(sessionKey, [89]+nonce+[0]+[len-3])          首块
tag         = state[0..4] XOR mask[0..4]
```
初次帧没有 MAC，改为 `[0,0,~sumLo,~sumHi,0,0]` 和 `initialMask[i&15]` 掩码——与 Android 输出逐字节一致（`CryptoVectorTests` 用 ecj 编译的原版 Java 生成参考向量）。

### 3.3 固件 OTA（TCP 16868）

```
IAP 帧 = 5A A5 len 3E dst cmd index payload ckLo ckHi
checksum16 = ~sum(buf[2..len+7]) & 0xFFFF
BEGIN(7)  = u32le(size) + md5(16)
WRITE(8)  = 128 B 块，index = packetIndex % batchAck
CRC(9)    = u32le(iapCrc)，iapCrc = ~sum(all bytes)
RESET(10) = [0]，随后等 0.6 s
```
ack 帧 `cmd∈7..11`，`index` 即 status；`payload.u16le(1)` 是批量 ack 包数，`payload[6]&0x80==0` 时 `payload.i32le(3)` 为断点索引；status `5` 表示要求重传（最多 10 次）。

### 3.4 主题（MTH1，TCP/UDP 16869）

包 = `MTH1` magic + ver + op + slot + status + reqId + offset + length + crc + payload，TCP 额外加 4 B 小端长度前缀。
op：`HELLO(1)` `LIST(2)` `BEGIN(16)` `DATA(17)` `COMMIT(18)` `ABORT(19)` `SELECT(32)` `DELETE(33)`；响应 `op|0x80`。
错误码：`2` 车速未归零、`3` 槽位已满、`6` 包非法、`7` 正在 OTA —— 均为致命错误，直接中止。

---

---

## 现场问题修复记录（build 3）

现场三个问题的修复（build 3）

上一版在实车上暴露的三个协议级问题，根因与本版改法：

| 现象 | 根因 | 本版 |
| --- | --- | --- |
| BLE「发现服务 超时」+「握手缺少 14 字节 SN 返回值异常」 | 服务/特征发现无超时也不重试；`precomm` 只认 `frame[23..<37]` 的 14 位 SN，仪表应答一旦截断或错位就整体失败 | 发现链路加 8s 看门狗 + 最多 3 次重试；握手最多 3 次，谓词放宽到 ≥23 B，SN 按 **文档偏移 → 帧内扫描 → 蓝牙广播名** 依次解析，并打印 `[0x5B]` 原始应答便于定论 |
| 目录/切换报「MTH1 包头 应答异常」，删除报 `op=0x21 status=1` | 只走 TCP 且严格单帧校验（Android 的 `tcpExchangeWithReqId` 行为），流里插入一个残留包就整体失败；`DELETE` 只发 slot，offset/length/crc 全 0 → 车机回 `badRequest` | 通道改为 **UDP 优先、TCP 兜底**（对齐 `openSession(preferTcp=false)`）；收发按 `op\|0x80` + `reqId` 匹配，不匹配包丢弃后继续读（UDP 5 次尝试 / 750ms·2800ms，TCP 排空错位帧，帧长合法区间 24..1200）；`SELECT`/`DELETE` 带上 seq + crc |
| 主题上传到 52.1%（196608/377384 B）后失败 | 无断点续传，任何一次丢包都前功尽弃 | 分片 CRC 重试 5 次、断链重连后从已确认偏移续传 6 次、重新对齐上传会话 2 次、整包 CRC 重传 2 次；COMMIT 期间断链抛「提交待确认」而**不盲发 ABORT**，提示刷新目录核对 |

核心层回归测试覆盖帧重组 `len+13`、SN 三级兜底、MTH1 包头匹配、残留包跳过与 MTH1 重试/ABORT 边界；连同固件/主题夹具用例共 **38 项全绿**（带 Fixtures 时无跳过）。

---

## 同步上游更新（上游仓库已到 v1.6.2）

上游每发一版，按下面四步同步即可，本仓库已按此流程对齐到 **v1.6.2**：

1. **拉新包**：`gh release download <tag> --repo ampm801031-ux/ninebot-tft-miui-firmware`，拿到新 APK 与新资产。
2. **判协议是否变了**：`jadx -d src --no-res <apk>`，与上一版反编译结果比对
   —— `static final` 常量、方法集合、字符串字面量、类字段四项全一致即协议未变，只需换资源；
   任一项有差异就要把对应逻辑移植进 `MiOSFlasherCore` 并补测试。
   （jadx 偶尔会把某些方法判为"Method not decompiled"，那是反编译失败不是改动，用 `--fallback` 或比对字面量/常量确认。）
3. **换本地内置资源（可选）**：`unzip -p <apk> assets/xxx > App/Resources/xxx`，并同步更新仓库根目录 **`assets.json`**（唯一来源：`upstream` + 每个资产的 `size` / `sha256` / `role`）。`AppModel` 运行时从打包进来的 `assets.json` 读取固件/主题校验值；CI 通过 `.github/scripts/upstream_assets.py fetch` 按 manifest 下载并校验。`App/Resources/*.bin|*.ntm` 已被 `.gitignore` 忽略，只留在本地，不要提交。
4. **验证 + 云编译**：`swift test`（核心层）→ 推送 → 等 macos-15 Actions → `gh release upload` 更新资产。`.github/workflows/sync-upstream.yml` 每日自动检查上游 Release：有新版本时下载 APK、更新 `assets.json` 与夹具、跑全套无跳过测试；通过后提交 `assets.json`、打 tag `v<上游版本>-build<N>` 并触发 `build-ipa.yml`；失败则开 issue 并中止，不提交、不打 tag。

### v1.6.2 同步记录（2026-12-20）

| 项目 | v1.6.1 | v1.6.2 |
| --- | --- | --- |
| 固件 `mios-tft.bin` | 4,160,663 B · SHA-256 `8af82440…` | 4,160,624 B · SHA-256 `c00844a2…` |
| EVA 主题 `eva_system01.ntm` | 440,768 B · SHA-256 `c89a3921…` | 439,936 B · SHA-256 `549f2597…` |
| BMW / KTM 主题、回滚包 | — | 尺寸与 SHA-256 均未变 |

- **来电通话交互修复**：来电响铃阶段实时弹出可持续操作的来电界面（滚轮下接听 / 上拒接），通话阶段显示联系人与计时（滚轮确认挂断、上下调通话音量联动音量 HUD）。
- **新增 NTM1 通话寄存器**：`EXT_CALL_STATE (285)`（0=空闲、1=来电响铃、2=通话中）与 `EXT_CALL_ELAPSED_S (286)`（通话秒数）；`DYN_POPUP_BODY (4)` 开放 `sub_idx=1` 纯联系人、`sub_idx=2` 通话计时 `MM:SS`。`eva_system01.ntm` 已接入来电响铃与通话中双态弹窗。
- **动能回收文案修正**：三档文案对齐原厂语义为「关闭 / 弱 / 标准」。
- 本仓库同步方式不变：`assets.json` 更新至 v1.6.2（固件 MD5 `99a17341…`，EVA CRC32 `0x6963D93A`），协议测试期望值随之更新，固件校验器接受新固件（四分区结构与 2.5.15 版本标不变）。

### v1.6.1 同步记录（2026-12-20）

| 项目 | v1.6.0 | v1.6.1 |
| --- | --- | --- |
| `mios-tft.bin` | 4,158,692 B / `b8b2cee6…` | **4,160,663 B / `8af82440…`** |
| `eva_system01.ntm` | 414,576 B / `fb5975c7…` | **440,768 B / `c89a3921…`** |
| `bmw_id8.ntm` | 950,664 B / `d0bfc31a…` | 未变 |
| `ktm_track_big.ntm` | 482,000 B / `de5bf4ad…` | 未变 |
| 协议层（BLE / Encryption2 / OTA / MTH1 / NTM1 校验） | — | 与 v1.6.0 一致；本版补齐 MTH1 重试/ABORT 边界测试与固件夹具期望 |

### v1.6.0 同步记录（2026-12-19）

| 项目 | v1.5.0 | v1.6.0 |
| --- | --- | --- |
| `mios-tft.bin` | 4,159,275 B / `a29eb79d…` | **4,158,692 B / `b8b2cee6…`** |
| `eva_system01.ntm` | 376,704 B | **414,576 B / `fb5975c7…`** |
| `bmw_id8.ntm` | — | **950,664 B / `d0bfc31a…`（BMW iDrive 8，APK 内置）** |
| `ktm_track_big.ntm` | 482,000 B（Release 附带） | 482,000 B（APK 内置） |
| 协议层（BLE / Encryption2 / OTA / MTH1 / NTM1 校验） | — | **零改动**：`NinebotEncryption2` / `VehicleBleClient` / `PairingKeyStore` / `WifiP2pHelper` / `VehicleModelCatalog` / `ThemeUploadClient` / `WifiTftOtaClient` 反编译源码逐文件一致 |
| 上游新增 | — | 顶栏全自定义、弹窗自定义、电压扩展寄存器；三套主题一键上传；iOS 侧沿用原有本地导入，保留全部既有修复 |

> 升级提醒：新版 `.ntm` 不会自动覆盖正在启用中的旧主题槽位，上传前先切回内置或删除旧槽位。

### v1.5.0 同步记录（2026-12-17）

| 项目 | v1.4.0 | v1.5.0 |
| --- | --- | --- |
| `mios-tft.bin` | 4,156,756 B / `78c58c3a…` | **4,159,275 B / `a29eb79d…`** |
| `eva_system01.ntm` | 348,004 B（flags `0x0FF`） | **376,704 B（flags `0x1FF`，EVA 10 程序原生自绘）** |
| 原厂回滚包 | 3,995,664 B / `5e1ad2ce…` | 未变 |
| 协议层（BLE / OTA / MTH1 / NTM1 校验） | — | **零改动**：常量、方法集合、字符串字面量、类字段逐项一致；`NinebotEncryption2` / `VehicleBleClient` / `PairingKeyStore` / `WifiP2pHelper` / `VehicleModelCatalog` 字节级一致 |
| 新增主题 | — | 上游 Release 附带 `ktm_track_big.ntm`（482,000 B，APK 未内置），用 App 的「导入 .ntm」加载；需先刷入 v1.5.0 固件 |

新固件与两个新主题均通过核心层 `FirmwareValidator` / `NtmPackage.validate`（旧主题仍向后兼容）。

---

## 附：历史免责声明原文

本项目是对公开 APK 的协议级互操作实现，不含任何厂商私有密钥或后端服务。刷机、改主题可能造成仪表无法启动、车辆功能异常，风险自负；请勿在行车状态下操作（主题服务本身也有 >0.5 km/h 的行车锁）。

原 Android 项目与固件版权归其作者所有。

致谢：iOS 原版作者 Wwwht123；固件与主题上游 ampm801031-ux（ninebot-tft-miui-firmware）；本仓库由 Boos4721 维护。Release 中的固件与主题资产来自上游对应版本的 Release，版本号见各 Release 说明。

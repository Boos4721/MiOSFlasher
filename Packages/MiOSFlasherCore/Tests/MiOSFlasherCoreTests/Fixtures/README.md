# 测试夹具

本仓库不包含第三方固件 / 主题二进制。将以下文件放到本目录后，相关测试会自动启用；缺省时这些用例会跳过（XCTSkip）：

- `mios-tft.bin`
- `Stock_TFT_2.5.15_FullAB_Rollback.bin`
- `eva_system01.ntm`
- `bmw_id8.ntm`
- `ktm_track_big.ntm`

本地已准备好 `App/Resources/` 资产时，可在仓库根目录一键复制（夹具文件已被 `.gitignore` 忽略，不会提交）：

```bash
cp App/Resources/*.bin App/Resources/*.ntm Packages/MiOSFlasherCore/Tests/MiOSFlasherCoreTests/Fixtures/
```

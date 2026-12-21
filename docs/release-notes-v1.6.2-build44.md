# MiOSFlasher v1.6.2 build44

## 新增

- **主题市场**：App「主题」页新增「主题市场」入口。市场索引托管在本仓库 `themes/index.json`（GitHub raw 主链 + jsDelivr 镜像竞速，索引缓存先行展示、离线显示缓存），列表展示预览图/名称/作者/体积；点开主题可先在模拟器预览，下载经 SHA-256 / CRC32 / NTM 包结构校验后导入主题库，或一键刷入（先过只读车辆体检）。
- **社区投稿**：任何人可 Fork 仓库，在 `themes/<slug>/` 放主题包 + 预览图 + theme.json 并更新 index.json 后开 PR 上架；CI `validate-themes` 自动校验 NTM1 头、体积 ≤1 MiB、SHA-256/CRC32 一致性与预览图规格。投稿指南见 `themes/README.md`，市场页有「提交我的主题」入口。
- 首发上架主题：简约 · Pure Minimal（Boos4721，759,008 B）。
- **内置主题移除**：IPA 不再内置 pure_minimal，内置主题更新检查（builtin-themes 清单）一并移除；简约主题改从主题市场下载（首次使用市场需联网拉取列表，之后有缓存可离线浏览）。上游 EVA/BMW/KTM 仍随固件资源内置。
- 投稿文档新增 `themes/AGENTS.md`：面向 AI agent 的结构化投稿说明（schema、校验清单、PR 步骤、CI 自查修复表），与 CI 校验逻辑逐条一致。

## 验证

- 新增 ThemeMarketTests：真实 index.json 解析、theme.json 与索引一致性、坏索引拒绝（非法 id/sha256/超限/路径穿越/重复 id）、真实简约包下载校验通过与篡改/截断/HTML/CRC 错误拒绝、缓存策略与搜索过滤。
- `themes/validate_themes.py` 本地与 CI 同规则校验通过。
- 内置主题相关测试已随功能移除，新增市场路径/校验助手测试；swift test 全过。

## 真机待验

- 市场列表秒开（缓存）与下拉刷新；预览图加载；简约主题模拟器预览、导入主题库、一键刷入全流程；断网时显示缓存并标注离线。

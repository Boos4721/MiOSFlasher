# MiOSFlasher 主题市场

> 给 AI agent 的结构化投稿说明见 [AGENTS.md](AGENTS.md)（schema、校验清单与自查修复表）。

这里是 MiOSFlasher 的社区主题市场。App 内「主题」页的「主题市场」入口会读取
本目录的 `index.json`，展示每个主题的预览图、名称、作者与体积；用户点开主题后
可以先在模拟器里预览，校验通过（SHA-256 / CRC32 / NTM1）后导入主题库，再一键刷入车机。

欢迎把你做的主题提交进来——通过一个 Pull Request 即可。

## 目录结构

```
themes/
├── index.json            # 市场索引（App 读取这个文件）
├── validate_themes.py    # 校验器（CI 自动运行，本地也能跑）
├── README.md             # 本指南
└── <slug>/               # 每个主题一个目录，目录名即主题 id
    ├── <slug>.ntm        # 主题包
    ├── theme.json        # 主题元数据（与 index 条目逐字段一致）
    └── preview.png       # 预览图（854×480 真实渲染帧）
```

## 怎么提交新主题（PR 流程）

1. **Fork** 本仓库（Boos4721/MiOSFlasher），在自己的 fork 上新建分支。
2. 在 `themes/` 下新建目录 `themes/<slug>/`：
   - `<slug>` 是主题 id，只允许大小写字母、数字、下划线与连字符（如 `my_theme`），长度 ≤ 64，
     且不能与已有主题重复；
   - 放入主题包 `<slug>.ntm`；
   - 放入预览图 `preview.png`：用 MiOSFlasher 模拟器（或主题工具链渲染器）
     渲染的真实帧，尺寸 854×480，不要用概念图或拼贴图冒充；
   - 写入 `theme.json`（字段见下）。
3. 把同一个条目**追加**到 `themes/index.json` 的 `themes` 数组（条目与
   `theme.json` 逐字段相同），并更新顶层 `updatedAt` 日期。
4. 本地先跑校验器，确保全绿：

   ```bash
   python3 themes/validate_themes.py
   ```

5. 提交并开 **Pull Request**。CI（`validate-themes` workflow）会对 PR 再跑一遍
   同样的校验；校验失败时 PR 会红并逐条写明原因，按提示改好再推即可。
6. 维护者审核通过后合并，主题随即出现在所有用户的 App 市场列表里（索引经
   GitHub raw / jsDelivr 镜像分发，无需等 App 发版）。

更新已上架主题同理：替换 `<slug>.ntm`（与 `preview.png` 如有变化），同步更新
`theme.json` 与 `index.json` 条目里的 `version` / `size` / `sha256` / `crc32`，
跑校验器，开 PR。

## theme.json / index 条目字段

| 字段 | 说明 |
|---|---|
| `id` | 主题 slug，与目录名一致（大小写字母/数字/下划线/连字符） |
| `name` | 展示名称（如「简约 · Pure Minimal」） |
| `author` | 作者署名 |
| `description` | 一句话简介（功能、特色） |
| `version` | 主题版本号（建议 `YYYYMMDD-<size>` 或语义版本） |
| `size` | .ntm 文件字节数 |
| `sha256` | .ntm 的 SHA-256（64 位小写十六进制） |
| `crc32` | .ntm 的 CRC32（`0x` + 8 位小写十六进制） |
| `preview` | 预览图相对路径，如 `<slug>/preview.png` |
| `download` | 主题包相对路径，如 `<slug>/<slug>.ntm` |
| `firmware` | 适用固件版本（如 `1.6.2`） |
| `license` | 许可证（如 `MIT`）；提交即表示你有权以该许可证分发该主题 |

计算校验值：

```bash
python3 - <<'EOF'
import hashlib, zlib
data = open("themes/<slug>/<slug>.ntm", "rb").read()
print(len(data), hashlib.sha256(data).hexdigest(), "0x%08x" % (zlib.crc32(data) & 0xffffffff))
EOF
```

## 校验规则（CI 强制）

`themes/validate_themes.py` 会逐项检查，任一失败 PR 即被拦下：

- `index.json` 结构合法，`id` 唯一且为 slug；
- 必填字段齐全且非空；
- `download` / `preview` 必须是 `themes/<slug>/` 下的相对路径
  （不允许绝对路径、URL、`..`）；
- `.ntm` 文件头为 `NTM1`，体积 ≤ 1,048,576 B（1 MiB 仪表上限）；
- `size` / `sha256` / `crc32` 与文件实际值逐项一致；
- `preview.png` 是有效 PNG 且尺寸为 854×480；
- `theme.json` 与 `index.json` 条目逐字段一致；
- `themes/` 下每个主题目录都已登记进 index，不允许悬空条目或未登记目录。

App 端下载后还会再做一次同样的校验（体积上限、NTM1、SHA-256、CRC32、
NTM 包结构），任一不过即拒绝导入——索引里的校验值写错，用户端是装不上的。

## 署名与许可证

- `author` 写你希望展示的署名；主题包内如有署名页，请与之保持一致。
- 提交即表示该主题为你原创或你已取得分发授权，并同意以 `license` 字段
  声明的许可证分发。涉及第三方素材（字体、图片、角色形象等）时，请确保
  授权允许再分发，并在 `description` 或主题目录的说明文件中注明来源。
- 维护者有权下架侵权、恶意或与声明不符的主题。

## 现有主题

| 主题 | 作者 | 适用固件 |
|---|---|---|
| 简约 · Pure Minimal | Boos4721 | 1.6.2 |

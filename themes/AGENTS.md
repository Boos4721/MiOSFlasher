# AGENTS.md — MiOSFlasher 主题市场投稿说明（给 AI agent）

本文面向 AI agent：按本文操作即可完成一个主题的投稿 PR。
人类读者请看 [README.md](README.md)（内容等价，本文更精确）。

本文所有标注「CI 强制」的规则与 `themes/validate_themes.py` 的实际校验
逻辑逐条一致；标注「约定」的是投稿规范，CI 不校验但审核时会看。

## 1. 目录结构

```
themes/
├── index.json            # 市场索引，App 读取此文件
├── validate_themes.py    # 校验器（CI 与本地同一份）
├── README.md             # 人类版投稿指南
├── AGENTS.md             # 本文
└── <slug>/               # 每个主题一个目录，目录名 == 主题 id
    ├── <slug>.ntm        # 主题包（文件名约定与 slug 相同）
    ├── theme.json        # 元数据，必须与 index 条目逐字段相同
    └── preview.png       # 预览图，854×480 PNG
```

## 2. Schema

### 2.1 index.json（顶层）

| 字段 | 类型 | 规则 |
|---|---|---|
| `version` | int | CI 强制：必须为 `1` |
| `updatedAt` | string | 约定：`YYYY-MM-DD`，每次改索引时更新（CI 不校验） |
| `themes` | array | CI 强制：必须是数组 |

### 2.2 条目（index 的 themes[i] 与 <slug>/theme.json 完全相同）

以下字段全部必填（CI 强制）：

| 字段 | 类型 | 规则（CI 强制） |
|---|---|---|
| `id` | string | slug：正则 `^[A-Za-z0-9_-]{1,64}$`；全表唯一；等于目录名 |
| `name` | string | 非空 |
| `author` | string | 非空 |
| `description` | string | 非空 |
| `version` | string | 非空 |
| `size` | int | 正整数；等于 .ntm 实际字节数 |
| `sha256` | string | 正则 `^[0-9a-f]{64}$`（小写）；等于 .ntm 实际 SHA-256 |
| `crc32` | string | 正则 `^0x[0-9a-f]{8}$`（小写）；等于 .ntm 实际 CRC32 |
| `preview` | string | 相对路径，规则见 §3；以 `.png` 结尾 |
| `download` | string | 相对路径，规则见 §3；以 `.ntm` 结尾 |
| `firmware` | string | 非空，如 `"1.6.2"` |
| `license` | string | 非空，如 `"MIT"` |

不要添加上表之外的字段（约定）：App 解析时忽略未知字段，但
theme.json 与 index 条目必须逐字段相同，多写一个字段两边都要同步，
徒增出错面。

### 2.3 示例（仓库内真实条目 pure_minimal）

```json
{
  "id": "pure_minimal",
  "name": "简约 · Pure Minimal",
  "author": "Boos4721",
  "description": "极简仪表主题：大数字车速、C/F 档位档案、主副色调自定义、日夜双色（跟随车辆）、mac 风格自动隐藏 Dock、行程能耗与双态来电页。",
  "version": "20261221-759008",
  "size": 759008,
  "sha256": "7c0b752ea60c4418ece1fd033f88887f4925af4495a48aaecfd826fadc10ff54",
  "crc32": "0x1025abc5",
  "preview": "pure_minimal/preview.png",
  "download": "pure_minimal/pure_minimal.ntm",
  "firmware": "1.6.2",
  "license": "MIT"
}
```

## 3. 校验规则清单（CI 强制，validate_themes.py 逐条执行）

索引层：

1. `index.json` 存在、是合法 JSON、顶层是对象；
2. `version` 必须为 `1`；`themes` 必须是数组；
3. 每个条目是对象，`id` 匹配 `^[A-Za-z0-9_-]{1,64}$` 且全表不重复；
4. 必填字段齐全（§2.2 十二个字段）；
5. `name/author/description/version/firmware/license` 必须是非空字符串；
6. `size` 是正整数；`sha256` 匹配 `^[0-9a-f]{64}$`；
   `crc32` 匹配 `^0x[0-9a-f]{8}$`。

路径层（`preview` 与 `download` 都适用）：

7. 必须是非空相对路径字符串：不以 `/` 开头、不含 `://`、不含反斜杠 `\`；
8. 路径段不允许为空、`.` 或 `..`；
9. 第一段必须等于该条目的 `id`（即文件必须放在 `themes/<id>/` 下）；
10. `download` 以 `.ntm` 结尾；`preview` 以 `.png` 结尾。

文件层：

11. `download` 指向的 .ntm 文件存在；
12. .ntm 体积 ≤ 1,048,576 字节（1 MiB）；
13. .ntm 前 4 字节为魔数 `NTM1`（`0x4E 0x54 0x4D 0x31`）；
14. `size`、`sha256`、`crc32` 与文件实际值逐项一致；
15. `preview` 指向的 PNG 存在，PNG 魔数与 IHDR 合法，
    宽高必须恰为 854×480；
16. `themes/<id>/theme.json` 存在、是合法 JSON，且与 index 条目
    逐字段相同（字典相等）；
17. 双向登记：`themes/` 下每个含 `theme.json` 的目录都必须在
    index 中登记；index 中每个 id 都必须有对应目录的 `theme.json`。

任一不满足，校验器以非零码退出并逐条打印原因，PR 的
`validate-themes` 检查变红。

校验值计算（与校验器同一算法）：

```bash
python3 - <<'EOF'
import hashlib, zlib
data = open("themes/<slug>/<slug>.ntm", "rb").read()
print(len(data))                                            # size
print(hashlib.sha256(data).hexdigest())                     # sha256
print("0x%08x" % (zlib.crc32(data) & 0xffffffff))           # crc32
EOF
```

预览图要求：854×480 PNG（CI 强制尺寸与格式）。内容必须是主题的
真实渲染帧（用 MiOSFlasher 模拟器或主题工具链渲染器出图），不得用
概念图/拼贴图冒充（约定，审核时人工核对；CI 无法验证画面真实性）。

## 4. PR 提交步骤（精确）

1. Fork `Boos4721/MiOSFlasher`，克隆自己的 fork。
2. 建分支（约定命名）：`theme/<slug>`，如 `theme/my_theme`。
3. 建目录 `themes/<slug>/`，放入：
   - `<slug>.ntm`（主题包）；
   - `preview.png`（854×480 真实渲染帧）；
   - `theme.json`（按 §2.2 写，先算好 size/sha256/crc32）。
4. 更新 `themes/index.json`：把同一条目对象**追加**到 `themes`
   数组末尾（不要改动、重排已有条目），顶层 `updatedAt` 改为当天
   日期 `YYYY-MM-DD`。条目对象与 `theme.json` 必须逐字段相同，
   最稳妥的做法是生成 theme.json 后把同一份 JSON 对象复制进 index。
5. 本地校验（必须全绿再提交）：

   ```bash
   python3 themes/validate_themes.py
   # 期望输出：OK: 主题市场校验通过（N 个主题: ...）
   ```

6. 提交（约定 commit 信息）：

   ```
   themes: add <slug> (<name> by <author>)
   ```

   更新已有主题用：`themes: update <slug> to <version>`。
7. 推送分支，在 GitHub 上向 `Boos4721/MiOSFlasher` 的 `main` 开 PR。
   PR 标题与 commit 信息一致即可；正文写清主题简介、适用固件、
   预览图来源（模拟器/工具链渲染）。
8. 等 CI：`validate-themes` 检查通过 + 维护者审核合并后，主题即
   出现在 App 市场列表（索引经 raw/jsDelivr 分发，无需等 App 发版）。

更新已上架主题：替换 `themes/<slug>/<slug>.ntm`（预览图有变化时
一并替换），同步改 `theme.json` 与 index 条目中的
`version/size/sha256/crc32`，更新 `updatedAt`，跑校验器，开 PR。

## 5. CI 校验失败时如何自查修复

先在本地复现：`python3 themes/validate_themes.py`，输出逐条列明
问题。常见报错与修复：

| 报错（原文片段） | 原因 | 修复 |
|---|---|---|
| `条目 id 非法` | id 含空格/非法字符/超长 | 改为 `^[A-Za-z0-9_-]{1,64}$`，目录名同步改 |
| `id 在 index 中重复` | slug 已被占用 | 换一个 slug |
| `缺少必填字段 X` | 条目缺字段 | 按 §2.2 补齐，theme.json 与 index 同步 |
| `X 必须是非空字符串` | 文本字段为空或非字符串 | 填非空字符串 |
| `size 必须是正整数` | size 类型/取值错 | 用 §3 的脚本重算 |
| `sha256 必须是 64 位小写十六进制` | 大写或长度不对 | 重算并转小写 |
| `crc32 必须是 0x + 8 位小写十六进制` | 格式错 | 用 `"0x%08x"` 格式化重算 |
| `不允许绝对路径/URL/反斜杠` | 路径写成了 URL 或绝对路径 | 改为相对路径 `<slug>/<file>` |
| `含非法路径段` | 路径含 `..`/空段 | 去掉 `..` 与多余斜杠 |
| `必须位于 themes/<id>/ 下` | 路径第一段不是自己的 id | 文件放进 `themes/<id>/`，路径同步 |
| `下载文件不存在` / `预览图不存在` | 路径与实际文件名不一致 | 核对文件名大小写与路径 |
| `主题包超过上限 1048576 B` | 包太大 | 压缩主题资源到 1 MiB 以内 |
| `文件头不是 NTM1` | 不是 NTM 包或文件损坏 | 重新构建/导出主题包 |
| `size 与文件不一致` / `sha256 与文件不一致` / `crc32 与文件不一致` | 改了包没改索引（或反之） | 用 §3 脚本重算三值，theme.json 与 index 同步改 |
| `预览图不是有效 PNG` | 预览图格式错 | 导出真 PNG |
| `预览图尺寸须为 854×480` | 预览图尺寸不对 | 按 854×480 重新渲染导出 |
| `theme.json 与 index 条目不一致` | 两处条目有字段不同 | 以一份为准复制到另一处，逐字段对齐 |
| `目录 themes/<x>/ 未在 index 中登记` | 建了目录没加条目 | 把条目追加进 index |
| `index 条目 <x> 没有对应的 theme.json` | 加了条目没建目录/文件 | 建 `themes/<x>/theme.json` 或删掉误加条目 |
| `index version 必须为 1` | 顶层 version 被改 | 改回 `1` |

改完重跑校验器直到输出 `OK`，再推送更新 PR 分支（CI 会自动重跑）。

## 6. 禁止事项

- 不得修改、移动或删除他人的主题目录与 index 条目；你的 PR 只能
  新增/修改 `themes/<你的 slug>/` 与 index 中你自己的条目
  （以及顶层 `updatedAt`）。
- 不得提交与声明不符的包：`size/sha256/crc32` 必须对应你提交的
  那个 .ntm 文件本身（CI 会逐项核对，App 端下载后也会再校验，
  不符即拒绝导入）。
- 不得用非真实渲染的预览图冒充主题画面。
- 不得提交你无权分发的主题或素材；`license` 字段即你的分发声明，
  涉及第三方素材（字体、图片、角色形象等）须确保授权允许再分发。
- 不得在主题包或元数据中放入恶意内容、误导性名称或冒充他人署名。
- 不得改动 `themes/validate_themes.py` 或 CI workflow 来绕过校验；
  校验规则如需调整，单独开 PR 说明理由，由维护者决定。

维护者有权下架侵权、恶意或与声明不符的主题。

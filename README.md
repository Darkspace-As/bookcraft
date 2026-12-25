# 书匠 · BookCraft

**暂时冻结（Frozen / Development Paused）** · 2026-12-25（北京时间）

iPhone · iOS 17+ · Swift / SwiftUI · 1.0.7（构建 121）· 智能精修 M5

书匠是一款以中文长篇为重点的本地电子书制作工具。导入已有的 TXT 或 EPUB，整理正文和目录，核对书目，用可视化模板排版，检查成品后导出新副本。目标是让普通用户能快速成书，也让需要逐章精修的人可以逐处确认、撤销和恢复。

[开发状态与成果记录](docs/DEVELOPMENT_STATUS.md) · [未来开发路线图](docs/ROADMAP.md) · [使用指南](docs/USER_GUIDE.md) · [构建 121 验收记录](docs/V1.1_ACCEPTANCE.md)

> 项目保留，开发和自动推进已暂停。维护分支为 [feature/smart-refinement](https://github.com/Darkspace-As/bookcraft/tree/feature/smart-refinement)。构建 121 已完成原生验证，未签名、未正式发布。仓库默认分支与历史发行候选的功能可能不同。

## 从一本书开始

1. 在「书库」导入文件。书匠保留原书快照，为编辑和输出建立独立项目。
2. 打开「智能精修」检查章节、断行、空白、网页残留和注释。查看实际差异，选择要应用的改动。
3. 在「书籍资料」手填信息，或主动使用「在线补全书目」核对作者、版本和封面。没有网络也能继续本地制作。
4. 进入「应用模板」用本书对照排版，再微调封面、扉页和正文。没有书时可在「模板 → 整书风格库」浏览原创样书。
5. 在「预览与导出」检查目录、插图、脚注和回链，保存项目，导出 EPUB 或 TXT 副本。多本书可进入批量队列逐本确认。

## 当前能力

| 工作环节 | 已有实现 |
| --- | --- |
| 书库与版本 | 文件导入、编码选择、搜索筛选、列表与方格、恢复稿、命名版本、冲突检查 |
| 精修与专业编辑 | 八个内置场景、个人方案、文字替换、章节与分卷、可视化分段编辑、受控 EPUB 结构和资源编辑、撤销重做 |
| 设计与模板 | 六套整书风格、六种可组合的来源信息页、封面图层、组件式扉页、字体和排版、模板导入导出 |
| 预览与生产 | 样书、本书套用前后对照、实际 EPUB 成品预览，单本和批量共用处理管线，任务恢复、失败隔离、报告分享 |
| 可选联网 | 明确作品链接或编号补全、部分出版物检索、封面获取、声明式配置导入。平台逐项能力见[状态记录](docs/DEVELOPMENT_STATUS.md) |

「设置 → AI 规则与模板」可以复制制作说明，导入外部 AI 生成的[规则](Examples/clean-txt.json)或[模板](Examples/paper.json)。可用文本、文件或已托管的 HTTPS 配置，先校验和试运行。应用不提供内置聊天服务，不执行配置脚本。

## 平台与架构

目标设备为 iPhone，最低 iOS 17。使用 Xcode 26 与 iOS 26 SDK，旧系统采用兼容的原生控件。工作台、书库、模板、设置四个入口共享设计系统。Swift 包提供跨平台核心与维护用 CLI；macOS 和 Linux 可运行核心测试，尚无独立桌面或 Android 应用。

| 路径 | 职责 |
| --- | --- |
| [App](App) · [资源](App/Assets.xcassets) | SwiftUI、系统文件选择与分享、受控 WebKit 预览、主题、图标和隐私配置 |
| [Sources/BookCore](Sources/BookCore) | 导入、书目、编辑、设计、项目存储、队列、检查与输出 |
| [Sources/CZlib](Sources/CZlib) · [Sources/BookCraftCLI](Sources/BookCraftCLI) | 系统 zlib 桥接、命令行维护与基准入口 |
| [Package.swift](Package.swift) · [BookCraft.xcodeproj](BookCraft.xcodeproj) | SwiftPM 依赖与 Xcode 工程 |
| [Tests/BookCoreTests](Tests/BookCoreTests) · [UITests](UITests) | 核心回归、iPhone 模拟器操作与截图 |
| [Catalog](Catalog) · [Examples](Examples) | 公开书目索引说明和声明式配置示例 |
| [Scripts](Scripts) · [工作流](.github/workflows/validation.yml) | 构建、EPUBCheck、联网检查、故障恢复、性能与发行门禁 |
| [docs](docs) · [技术决策](docs/adr) · [协作规范](AGENTS.md) | 产品、验收、历史证据与交接 |

## 安装、构建与运行

**体验现有构建**　[构建 121 的 Actions 记录](https://github.com/Darkspace-As/bookcraft/actions/runs/51783340064) 提供[未签名 arm64 IPA](https://github.com/Darkspace-As/bookcraft/actions/runs/51783340064/artifacts/17849693714)。下载可能需要登录且受保留期限制。安装到 iPhone 需要有效签名和匹配的描述文件。历史 [1.0.7 RC3](https://github.com/Darkspace-As/bookcraft/releases/tag/v1.0.7-rc.3) 是另一份预发行构建。

**从源码运行**　以下供明确恢复开发后使用。已有工作区先检查修改和分支；只有首次检出才需要克隆。

```sh
git clone --branch feature/smart-refinement https://github.com/Darkspace-As/bookcraft.git
cd bookcraft
open BookCraft.xcodeproj
```

在 macOS 的 Xcode 中选择 `BookCraft` scheme 和 iPhone 模拟器，按 ⌘R。已验证的组合为 Xcode 26.3、iOS 26.2 SDK、Apple Swift 6.2.4。真机调试还需自行选择开发团队并配置签名。

**维护者核心验证**　安装 Swift 6 工具链、系统 zlib 开发头文件和库，在仓库根目录执行以下命令。

```sh
swift build --product bookcraft
swift test
```

完整验证按[路线图](docs/ROADMAP.md)选用相应脚本。Linux 不能验证 SwiftUI 或生成 iPhone 安装包。

## 边界与隐私

- 书稿、项目和模板保存在本机。在线查询会发送必要的作品标识或检索词。七猫查询在官网受限时可使用[书匠索引](Catalog/README.md)，未命中时默认允许把公开作品链接发给 Internet Archive 查询已有存档，可关闭。封面及 HTTPS 配置按需访问相应网站。
- 网页和存档可能不可用。来源页风格不证明已接入该平台。Amazon 仅保留链接和 ASIN。下载正文由独立项目负责。
- TXT 输出丢失图片和版式。复杂 EPUB、任意 CSS、第三方私有标记和不同阅读器的分页不保证完整还原。编辑范围受结构检查限制，不处理 DRM 解密。
- 大书仍有全量处理路径。真实 iPhone、Apple Books、低空间、辅助功能和安装分发验收尚未完成。

## 恢复开发

仅在用户明确要求恢复后，按[开发状态](docs/DEVELOPMENT_STATUS.md)确认已交付范围，再从[路线图](docs/ROADMAP.md)的第一项开始。保留本地修改和远端新增提交，不回退到历史锚点，不自动合并 `main` 或发行。

## 许可证与资源

冻结时仓库没有项目级 `LICENSE`，项目分发许可尚待维护者明确。请勿把仓库可见性或第三方资源许可视为整套应用的再分发授权。外部字体、图片和工具分别遵循各自的授权条件。参见[参考与许可记录](docs/REFERENCES.md)及[依赖决策](docs/adr/0001-core-baseline.md)。

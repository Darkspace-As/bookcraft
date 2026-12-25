# 开发状态与成果记录

**暂时冻结 · 2026-12-25（北京时间）**　[项目入口](../README.md) · [恢复路线](ROADMAP.md) · [原路线图全文](ROADMAP_HISTORY.md)

## 一、交接点

| 项目 | 核对结果 |
| --- | --- |
| 工作分支 | [feature/smart-refinement](https://github.com/Darkspace-As/bookcraft/tree/feature/smart-refinement)。远端另有 `main`、`feature/front-page-studio`，均保留 |
| 冻结前最后提交 | [ec1fb3e766786f4290f13cdae8e29ce294b371cc](https://github.com/Darkspace-As/bookcraft/commit/ec1fb3e766786f4290f13cdae8e29ce294b371cc)，本地和远端相同，仅在构建代码上增加验收和路线图记录 |
| 最后可确认的开发构建 | 1.0.7（121）· [3ff29c505ff87efea5d3bba46e7887ba922ff272](https://github.com/Darkspace-As/bookcraft/commit/3ff29c505ff87efea5d3bba46e7887ba922ff272) · 智能精修 M5。未签名、未安装到真机、未发布 |
| 既有发行 | [v1.0.7-rc.3](https://github.com/Darkspace-As/bookcraft/releases/tag/v1.0.7-rc.3) 为历史预发行，不能用它判断构建 121 的行为 |
| 中断位置 | 121 的网站与存档补查、封面和导出检查已经收尾。没有处于半完成状态的迁移、排队发布或待合并 PR。M5 仍有覆盖缺口 |
| 开始整理时的本地状态 | D 盘工作区无暂存、未暂存、未跟踪文件或 stash；忽略的 `.build/` 是构建缓存。C 盘旧工作副本停在 `2e1e599`，干净且未改动。没有需要另行恢复的未提交源码 |
| 冻结动作 | 改动限于说明、协作规范和交接文档。无运行中的项目开发目标或已启用的相关定时任务；保留手动工作流及历史记录。只在用户明确要求恢复后继续 |

上表固定代码和验收锚点。冻结文档本身的提交可用 `git log -1 --format=%H --diff-filter=A -- docs/DEVELOPMENT_STATUS.md` 取得；当前分支实际最新 SHA 用 `git rev-parse HEAD origin/feature/smart-refinement` 核对。若远端已有新提交，先读差异，禁止按本表回退。

本机工作树为 `D:/BookCraft/m5-120/work/bookcraft`。目录名沿用上轮，构建号以 IPA 和提交为准。同级 `work` 下保留 WSL2、检查工具、操作日志及复测材料，`D:/BookCraft/m5-120/outputs/` 保留 120、121 完整交付包、校验表、模拟器原图、离线图集和试读包。上述材料在仓库之外，不随克隆恢复。Actions 附件有保留期，不把安装包、私有样本、凭证或本机设置提交到 Git。

## 二、产品沿革及仍有效的要求

- **本地制作基础**　V0.1–V0.8 确立原书保护、中文 TXT 与 EPUB 双向转换、书库、专业编辑、书籍设计、模板、批量队列和恢复。普通用户可直接成书，专业用户可检查章节、资源和差异。历史范围见[产品](PRODUCT.md)、[遗留清单](V0.8_BACKLOG.md)和[V1.0 验收](V1.0_ACCEPTANCE.md)。
- **原生体验和可靠性**　1.0.x 设备反馈推动文件选择、日志、资源复用和二级页面。1.1 工程线增加磁盘索引、资产去重、修订冲突、版本、取消和异常退出恢复。仍需真机和阅读器验证，不能依据历史“完成”字样关闭这些门禁。
- **智能精修**　[注释及旧历史兼容](https://github.com/Darkspace-As/bookcraft/commit/d087c4e008f0d48609c0a056dff1fbfe34eee7f8)、[规则二级页面](https://github.com/Darkspace-As/bookcraft/commit/86e2d263ef336a24525ee58cd88ff6bbed859cfc)、[大书与恢复交接](https://github.com/Darkspace-As/bookcraft/commit/8b87a5ebac18ec3657fad720ab18d3ef440a6b74) 是历史检查点。保留人工编辑、逐处审查、组合方案、撤销及不改语义的约束。
- **M1–M5**　先解决开箱即用的规则和字体，再贯通真实模板预览、外部 AI 配置、书目候选和六平台逐项适配。119 验证作品页回调和脚注，120 增加有限索引，121 支持无 canonical 的官网详情和独立的按链接存档查询。下载正文仍由独立项目承担。

## 三、按用户旅程盘点

✅ 已完成并验证，范围以所列样本为限。🟡 部分完成。🔵 已实现但未验证所列情境。⚪ 尚未开发。🔴 存在问题或阻塞。一个模块可以有已验证的主路和独立的未验边界。

| 范围 | 可用成果及证据 | 尚未关闭 |
| --- | --- | --- |
| 导入与书库 | ✅ 系统选择入口、快照、资料识别、缩略图、列表与方格、搜索排序筛选、项目重开。TXT、EPUB 各可输出 TXT 或 EPUB。导入、磁盘输出和项目测试覆盖源文件保护 | 🔵 真机跨文件提供商与权限生命周期。外部分享接收仍待确认。🟡 编码自动识别有歧义，保留手选 UTF-8、UTF-16、GBK、GB18030、Big5 |
| 正文与结构 | ✅ 章节与分卷识别、清洗、简繁转换、受限正则与字面替换、搜索定位、分页编辑、拆分合并、改名移动、跨书纯文本复制。操作可回放、撤销、重做 | 🟡 跨内联标签、复杂结构与带资源跨书迁移受限。TXT 无法承载原 EPUB 图文结构 |
| 智能精修 | ✅ 单本、批量和组合方案复用规则。支持风险候选、前后对照、下载提示逐处隔离、目标过期拒绝、章节编号及断行、重复正文和异常标点提示。保留旧手动操作语义和 TXT 书籍信息 | 🟡 清理词表有限。依赖明确标记保护书评、章评、段评、脚注、尾注及嵌套内容；未知来源需脱敏样本，不凭重复标题删除章节 |
| M1 设置、字体与默认规则 | ✅ 设置使用统一行组件。版本和构建是信息行。旧字体确认开关及业务阻断已移除，保留资源可读性、字库结构与嵌入限制检查。八个内置方案与个人副本分离 | 🔵 真机旧偏好与字体组合、缺字和阅读器替代字体仍待实测。字体使用权取决于资源授权 |
| M2 设计 | ✅ 封面裁切、旋转、背景、文字和绑定图层，重开保留、换图失效；扉页独立副本、组件复制排序、预览与冲突确认。书籍信息、印章、自定义页和注释样式有现有实现 | 🟡 任意布局、自由富文本和复杂 CSS 仍有限；不保证恢复原书任意前置页 |
| M2 模板与排版 | ✅ 完整与子模板、组合、默认项、版本、导入导出、受限样式提取。设置默认及单书覆盖；正文字体、字号、行段距、缩进、留白、混排、标题、开篇、卷页、引文、诗节、分隔、图片题注、注释与回链样式进入生成路径 | 🟡 样式依赖可识别语义和阅读器支持。部分原始样式只保留于原文件；预览不能等同所有阅读器 |
| M2 预览与成品 | ✅ 原创样书、实际书稿原样与套用对照、生成 EPUB 预览。目录、正文、图片、脚注及回链有操作证据。快照变化时拒绝旧结果，成品检查、命名和分享复用准备产物 | 🔵 真机低内存、长目录滚动、连续换书与回链定位。阅读器差异未验收 |
| 专业 EPUB | ✅ 受控段落、样式表、图片插入替换改名和安全删除，目录与锚点关系检查、资源审计、重复候选和问题定位。复杂引用可拒绝 | 🟡 未覆盖所有 CSS、SVG、媒体叠加和非线性阅读顺序。不能把内部检查当完整标准认证 |
| 保存与恢复 | ✅ 恢复稿、命名版本、差异、修订检查、资源摘要、历史重放和可视正文未应用输入恢复。已有旧版数据兼容测试 | 🟡 不是所有子表单都有独立恢复，长历史、精确段落身份和跨进程写冲突仍有限 |
| 单本与批量 | ✅ 冻结输入、模板和封面策略、逐本确认、失败隔离、成品副本、暂停恢复、取消重试、检查报告及分享脱敏。异常进程退出后能恢复到暂停并重试 | 🟡 主要串行、按书暂停。系统后台持续执行、低空间及大片段断点续作未完成 |
| M3 外部 AI 配置 | ✅ 设置中“权限与说明”前提供制作说明、Schema、示例、粘贴、文件、HTTPS、检查、试运行和保存。版本 2 支持规则、排版、扉页和完整模板，兼容版本 1。错误定位字段，未知能力拒绝。核心验证真实托管示例和三种输入，模拟器验证试运行 | 🔵 真机文件选择、粘贴及实际链接导入全流程。⚪ 多资源便携包。当前无内置模型、账号或额度系统 |
| M4 书目 | ✅ 链接、编号或 ISBN 等匹配，候选比较、缺项建议、手填锁定、来源、时间、封面预览、应用撤销和“书名 — 作者”命名。作者或版本冲突可阻止合并 | 🟡 各来源字段不齐，未对所有字段完成原 OPF 往返验证。不能假定任意同名书属于同一版 |

**内置目录**　八个场景为 TXT 基础净化、网文残留整理、段落断行修复、章节与分卷整理、繁简与文字规范、EPUB 保守精修、图文与注释保留、诗歌散文保留。按支持格式执行。六套整书风格为清爽网文、经典宋体、现代简约、大字舒读、纸感典藏、资料批注。保留起点式、七猫式和图文典藏扉页。六个平台的信息页可独立组合，不改真实来源，不补造缺失信息。

## 四、M5 来源与真实网络边界

作品查询、清理来源文件、选择信息页样式是三个独立能力。六种样式均为书匠自制。各平台专有格式及无标记评论没有全覆盖证据。

| 来源 | 已观察的结果 | 限制与下一项 |
| --- | --- | --- |
| 番茄 | ✅ 8 本详情及封面，核对作者、类型、字数、进度和内容更新，拒绝同名异作者 | 🟡 字段随页面变化。内容更新不可作出版日 |
| 七猫 | ✅ 模拟器查询 222767 和 1809361 直接取得官网候选、图像、命名、应用和撤销。另有 18 条独立索引和按编号查询已有网页存档的路径 | 🔴 本机官网 3 次要求验证，独立 WebView 未核实资料。存档 7 本加独立抽查 1672602 成功，1768764 未命中。没有任意作品成功率保证 |
| 微信读书 | ✅ 8 本公开详情与封面，含合集、多作者及特别版 | 🟡 支持明确详情链接或编号，站内候选搜索和更多结构待验 |
| 豆瓣 | ✅ 10 个公开版本条目及封面，核对 ISBN、作者、译者、出版社等可用字段。同名同作者不同 ISBN 的样本拒绝合并 | 🟡 公开页可读不证明有开发者 API 授权；版本搜索、缺 ISBN 与多图情况待验 |
| 起点 | ✅ 10 本，按编号核对移动页、作者、书名、主图，区分上架和更新时间，支持多个 JSON-LD 区块 | 🟡 未保证所有详情布局或任意作品搜索 |
| Amazon / Kindle | ✅ 美国站链接及 ASIN 可核对和保存 | 🔴 缺符合条件的账号、凭证及字段使用核验。⚪ 商品接口未接入 |
| 补充检索 | ✅ Open Library 按 ISBN 及书名作者检索，有缓存与限速，121 样本返回 1 项及 5 项 | ⚪ Google Books 未接入，需应用凭证和地区联通验证。不能替代国内来源 |

七猫优先请求作品页，特定验证或传输失败时查询书匠索引。固定索引由 GitHub Raw 提供，部分传输失败可用 jsDelivr 固定版本，搜索词在本机匹配。索引未命中且允许补查时，把规范化公开链接交给 Internet Archive 查询已有快照。界面默认打开此选项，可关闭。仅保留可核对的静态字段，区分存档日、索引核对日、取回时间及真实出版信息。封面另向对应来源请求。网页识别不绕过验证，复制资料按手填处理。

**示例与原型边界**　《山海之间》、[配置示例](../Examples)、合成长书、原创注释夹具、模拟器测试参数和预填页头只提供可复现输入。截图 `auto-metadata` 与 `auto-filename` 来自测试页；`outside-live` 与 `index-live` 为实际联网分组，121 两次均返回官网数据，截图停在取图之前。Readium、OpenCC 和固定版式仍属候选研究；未发现应作为生产服务计算的模拟后端。

## 五、架构、存储与决策

冻结时按文件清点，App 9 个 Swift 文件，BookCore 42 个，核心测试 26 个，另有一份 UI 旅程入口。具体位置以[源码目录](../Sources/BookCore)为准。

| 入口 | 代码与职责 |
| --- | --- |
| [App](../App) | BookCraftApp 统一工作区、文件访问、四个标签、共享组件和日志；ProjectViews、ProfessionalViews、DesignViews 处理项目、书目、专业编辑和设计；TemplateViews、AutomationViews、SettingsViews 处理模板、队列和设置；PreviewExportView 处理成品；QimaoLookupView 隔离网站识别 |
| [文本与编辑](../Sources/BookCore) | Book、ImportSupport、TextImport、TextTransform、TextQualityHints、SmartRefinement、RefinementScenes、RefinementReview、RefinementProtection、CombinedRefinementPlan、ProfessionalEditor、VisualEditing、AnnotationEditing |
| 结构与资源 | ZIP、IndexedPublication、EPUBStructure、PublicationOutline、PublicationGraph、ResourceAudit、PreviewRenderer 负责有界读取、结构事务、导航、关系、审计和安全预览 |
| 设计与配置 | BookDesign、Edition、FrontPageComponents、FrontPageEditing、CoverCanvas、CoverCropGeometry、EmbeddedFont、StyleExtraction、TemplateStore、BookShowcase、ConfigurationImport |
| 保存与调度 | ProjectStore、ProjectBlobStore、ContentDigest、VisualInputRecovery、VisualTextIndex、AutomationQueue。编辑操作与基础计划分离，草稿和输出分开提交 |
| 联网 | Bibliography、BookSources、QimaoIndex、QimaoArchive、HTTPSInput。按来源限制 URL、类型、大小、超时及跳转。网站交互与禁止任意脚本的成品预览分离 |
| 工程与质量 | [SwiftPM](../Package.swift) 使用系统 zlib，经 CZlib 桥接，未声明远程包。Apple 前端使用 SwiftUI、UIKit、WebKit 等系统框架；CLI 供维护。EPUBCheck 5.4.0 与 Java、Python、Shell、GitHub Actions 是验证工具，不随 App 提供在线后端 |

### 数据如何保存

- 本机 Application Support 下使用目录、JSON 清单、资源文件和偏好设置。当前工程不依赖 SQLite、Core Data、SwiftData 或服务端业务数据库。勿在冻结期搬迁数据或让旧版重存新项目。
- `BookCraft/<项目 UUID>/` 保存源副本、`draft.json`、`recovery.json`、命名版本的 `version.json` 和草稿。资产按内容摘要复用，旧内联数据可读。修订号、锁和原子写入用于拒绝覆盖，资产清理必须考虑全部版本与恢复稿。命名版本最多 20 个，清单累计上限 128 MiB。编辑历史最多 32 项，编码后上限 24 MiB。
- `summary-v1.json`、`reading-offsets-v1.json` 属于派生索引，不能代替源文件。符合条件的大型 UTF-8 TXT 使用稀疏偏移与窗口读取。未应用可视正文输入另存 `visual-input-v1.json`，与已应用恢复稿分开校验。
- `BookCraftQueue` 保存批次 `batch.json`、冻结输入、待确认状态和产物。`BookCraftTemplates/catalog.json` 保存模板目录，`BookCraftAssets` 保存本机资源，`BookCraftLogs/activity.txt` 保存诊断。UserDefaults / AppStorage 保存设置、个人方案等。缓存和临时预览归档不可作为备份。
- 书目包括主副书名、作者、译者、简介、类别、标签、语言、连载状态、来源字数、出版社、封面、来源名和链接。ISBN、平台 ID、ASIN 与旧 bookID、EPUB 标识分别处理。保留日期精度，区分出版、首次上架、更新和本地文件时间。FieldOrigin 记录来源、获取时间、手填标记和可选核对日期。

### 必须沿用的选择

1. [核心边界](adr/0001-core-baseline.md)与[历史重放](adr/0002-refinement-history.md)使单本、批量和一键共用规则、风险确认和导出。保留 `refineLiteral`、`refineProtectedNotices` 与旧手动编辑的区别。保护范围须贯穿扫描、预览、磁盘重放和成品。
2. [阅读与恢复](adr/0003-visual-reading-and-recovery.md)区分预览索引、未应用输入和已提交版本。版本、来源或目标变化时拒绝旧预览，不能靠扩大容量上限掩盖重复重放。
3. [设计与导入](adr/0004-edition-and-import.md)复用 TemplateEngine.prepare、ProjectStore.prepareEPUB 和 OutputPreview。快速示例与实际成品明确分开；样式进入生成管线。配置导入按声明式字段检查，统一入口上限 2 MiB，旧大资源模板另有原入口。早期 ADR 的网页说明按 121 新增的独立交互页面修正理解。
4. [设计系统](DESIGN_SYSTEM.md)规定 iPhone 优先，保留主题、文字与明暗设置。原生 TabView、NavigationStack、List/Form、系统搜索及二三级页面，共用 DesignSystem、BookPageStyle 和 MenuRow。iOS 26 使用原生玻璃操作层，iOS 17–25 走系统兼容路径。信息行无假箭头，正文清晰，诊断留在高级入口或日志。

## 六、证据、问题与交棒

以下结果来自构建 121 的既有记录。冻结整理只核对 Git、源码、历史日志和文档，不重跑构建、测试、网络采样或发行。

| 证据 | 结论 |
| --- | --- |
| [验证明细](V1.1_ACCEPTANCE.md) · [原生运行 51783340064](https://github.com/Darkspace-As/bookcraft/actions/runs/51783340064) | WSL2 Swift 6.1.2 与 Apple Swift 6.2.4 分别 179 项核心测试通过。Xcode 26.3 / iOS 26.2 SDK 构建通过。五项任务成功，发行跳过 |
| [模拟器旅程](https://github.com/Darkspace-As/bookcraft/actions/runs/51783340064/artifacts/17850320375) · [启动检查](https://github.com/Darkspace-As/bookcraft/actions/runs/51783340064/artifacts/17850062698) | iPhone 16 模拟器 8 条旅程、38 张具名截图。两轮脚注往返未复现黑屏。Release 进程、应用内导入导出诊断和文件选择器展示通过，未选择外部文件 |
| [未签名 IPA](https://github.com/Darkspace-As/bookcraft/actions/runs/51783340064/artifacts/17849693714) | arm64，最低 iOS 17.0，SHA-256 为 `2d4d294cfcbf4bfd63977a3a2a8790cfa582089b426c88bc1bb3a03affe5d2fe`。没有安装或人工体验结论 |
| 本机成品与恢复 | EPUBCheck 5.4.0 检查 75 份，零错误与警告。8 份基础与精修、61 份联网、5 份试读、1 本独立抽查。CI 的 7 份基础样本重合。异常退出、恢复暂停、重试与原文件保护通过。单独七猫直查命令仍退出 1 |
| [长书基准](https://github.com/Darkspace-As/bookcraft/actions/runs/51783340064/artifacts/17846939964) | macOS CLI 合成百万字和千万字 TXT 转换分别 2.44、21.79 秒，EPUB 索引检查分别 3.36、29.85 秒。不能据此推定手机流畅度 |

**已修复并有回归依据**　精修对标记注释的误改风险、旧历史重放和 TXT 资料丢失路径、模板试排影响原草稿、失效封面图层、任务异常中断的未提交输出、七猫 WebKit 返回值类型、缺 canonical 的作品页识别等。旧字体偏好不再阻断使用。历史故障与适用范围见[精修记录](SMART_REFINEMENT.md)和[专业开发指南](DEVELOPMENT_GUIDE.md)。

| 未关闭事项 | 当前判定 | 路线图 |
| --- | --- | --- |
| 七猫官网验证、无存档或主图失效 | 🔴 真实失败与正常返回并存，区分网站、内置网页、索引和存档，不能宣称全部支持 | B1、B2 |
| 启动截图、脚注回跳 | 🔴 Release 的 launch.png 是白色面板，picker.png 可见选择器，不能判断首页渲染。🟡 脚注黑屏为历史反馈，121 未复现，真机未排除 | B3、B4 |
| 存储、结构与性能 | 🟡 部分 TXT 解码、编辑与历史回放仍全量。磁盘编辑仍有归档重建成本，缺长期稳定段落映射、全部子表单恢复、完整增量事务和统一错误诊断 | C1–C4、F1–F3 |
| 样本、互操作和权限 | 🔵 真实猫番 EPUB、复杂字体及 CSS、实际阅读器、旧系统、小屏、辅助功能和系统中断场景不足。🔴 项目分发许可、签名环境、Amazon 资格与凭证未闭合 | D1–D4、E1–E3、G1–G3 |
| 后续产品能力 | ⚪ 完整可视工作流编排、通用跨书资源迁移、全库全文索引、可移植全库备份、固定版式与 PDF 研究尚未交付 | C3、D3–D5、H1 |

**下一次开始**　先按[路线图 A1](ROADMAP.md)核对分支、差异和上次验证范围。首个业务问题是 B1 的无存档七猫作品，在目标环境验证正常显示详情后的识别与主图关联。若外部条件仍缺，记录原因并转向 B3、B4 和数据可靠性工作。冻结期间不执行这些任务。

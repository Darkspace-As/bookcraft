# 技术架构

## 方向与边界
Swift + SwiftUI iPhone 原生方案。核心尽量独立 Swift Package，Foundation / 文件 IO 为基础；UI 通过应用用例调用引擎，不直接拼装 EPUB 或更新原始资源。采用 Swift concurrency、隔离可变状态及后台有界处理。最低 iOS、持久化库、渲染库及具体版本待 ADR/验证，不在设计阶段锁死。

## 逻辑模块
| 模块 | 责任 |
| --- | --- |
| BookCore | 元数据、资源、文档结构、稳定 ID、诊断、编辑操作 |
| ImportCore | 文件接入、TXT 编码与流式读取、EPUB OCF/OPF/spine/nav/NCX 解析 |
| TransformCore | 章节识别、文本整理、结构变换、规则执行及差异 |
| TemplateCore | 模板版本、子模板组合、变量、安全校验 |
| RenderCore | 共享样式生成、隔离 WebKit/候选阅读渲染组件、预览 |
| ExportCore | TXT、EPUB3 文件生成、资源/目录/锚点映射、原子提交 |
| ValidationCore | 内容不变量、ZIP/XML/资源及链接检查 |
| ProjectStore | 源快照、草稿、资源、事务、操作日志与恢复 |
| TaskCore | 一键与批量共用管线、进度、取消、检查点及重试 |
| DesignSystem / App | 统一组件、导航、各功能界面及用例协调 |

依赖方向：App → 应用用例/TaskCore → 各引擎 → BookCore 与必要抽象。第三方依赖通过适配器隔离；BookCore 不依赖 UI 或具体 ZIP/HTML 库。验证器和导出器共享结构契约，但检查独立于写入实现。

## 数据模型
BookProject: projectID、sourceFingerprint、revision、sourceSnapshot、metadata、documents、spine、toc、resources、styleProfiles、notes、diagnostics。
Document: stableID、kind（frontmatter/cover/info/review/chapter/appendix/other）、sourcePath、contentRef、semanticBlocks、anchorMap。
Resource: stableID、mediaType、originalPath、hash、storageRef、references。
Note: stableID、anchorID、targetID、backlinks、原始内容引用；不根据模糊文本猜测位置。
TemplateRevision: schemaVersion、id、revision、profiles、assets、rules、outputPolicy。
Job: sourceRevision、冻结模板、阶段、检查点、输出目标、警告/错误、结果摘要。

## 双处理模式
- 保真编辑：原始容器、XHTML、CSS、未知资源、顺序及关系为保真基线；最小范围修改、验证引用。遇到不支持的复杂结构时拒绝不安全改动或显式降级。
- 标准化重制：解析语义结构，用模板生成新的 EPUB3；映射章节、图片、脚注及原有锚点。转换前后差异可见；不默默移除未知内容。
- 不做“所有 EPUB 先转纯文本再重建”的唯一管线。

## 完整链路
文件选择 → 源快照与预检 → 解析/编码确认 → 统一项目 → 选定模式/模板快照 → 执行规则 → 生成差异及预览 → 校验 → 临时输出 → 再校验 → 原子交付 → 报告。
默认源只读，编辑日志支持撤销。长书按章/块存储，避免全文、整 ZIP 与全部图片同时常驻内存。预览和导出由同一有效配置生成 CSS/XHTML；阅读器覆盖样式时不保证像素一致。

## 工程组织（规划）
App/、Packages/（按上述逻辑模块逐步建包）、Tests/Fixtures/、docs/adr/、tool/。先验证一条最小全链路，再扩展；不为每个功能预建空目录。

## V0.7 专业编辑接入

ProjectDraft.editorHistory 是可选 Codable 操作日志，cursor 指向有效操作前缀；ProjectStore.book 从源快照和固定基础整理计划重放有效操作，编辑/撤销/重做返回候选草稿，显式保存后持久化。模板禁止更改已有历史依赖的 TXT 整理规则，批量 freeze 复制整个草稿和源，沿用同一导出路径。ProfessionalEditor 提供 TXT 章节操作、分块编辑与搜索；受支持 EPUB3 局部 XMLPatch、OPF 修改时间、同路径 CSS/图片替换和链接差异检查，不重建正文或重写现有目录。V0.8 增加受控跨文档重组，复杂格式、流式存储、独立稳定 ID 与完整校验仍开放。

## V0.8 交叉完善

EPUBStructure 通过现有 ProfessionalEditor 操作日志重放，受控地更新 XHTML、OPF spine/manifest、nav 和链接；要求支持的结构及原书链接预检通过，失败不提交。ProjectStore 报告损坏项目并检查过期草稿时间戳；非多写者事务保证。PreviewRenderer 消费真实文档路径与受控结构，允许本地限额图片及同页脚注，不执行原书脚本。ZIP 复用系统 zlib 压缩，保持 mimetype 首项 STORE 并验证描述符；批量归档沿用 ZIP 及成品目录。不另造第二条生产链。所有边界见 V0.8 实际记录。

## V1.1 第一批基础改造（待 CI）
ArchiveIndex 复用 ZIP32 结构校验，完整导入逐项 CRC，封面只解压选中资源。ProjectSummary 为可重建目录缓存，校验 draft 文件大小/修改时间；不是权威草稿，打开书时重新读。ProjectIOCoordinator 将交互保存/读取/checkpoint 串行化，冻结任务仍用独立项目目录；视图以变更 token 防抖，不再在 body 编码整个草稿。PreparedEPUB 将预览、资源检查与最终分享绑定同一份成品；保存前验证快照及字节。全书按需编辑、资源 CAS、独立项目事务及长书性能基准仍未完成。

V1.1 第二批：命名版本仅复制已保存配置、共享不可变源；显式恢复通过既有校验及冲突检查。批量取消通知 worker，在协作停点停止当前书并清理未提交产物，暂停仍以书为边界。

V1.1 第三批：PublicationOutline 只读目录树与资源/文档索引，旧平面 navigation 保持；扉页编辑器迁移缺失页面 ID。基准脚本为合成文本 CLI 耗时/RSS 记录，不代表真机性能。

V1.1 第四批：IndexedPublication 复用 BookEngine.scanEPUB 进行单文档解析与索引；不把空正文的元数据 Book 暴露给结构编辑器。只读目录/预览/资源检查走资源 provider；复杂编辑通过显式 materialize 或原 Book 模型处理。TXT 无设计输出使用 lazy entry writer 与临时归档校验；PreparedEPUB 仅持有磁盘索引、报告与 SHA-256。

V1.1 第五批：ProjectBlobStore 按项目 SHA-256 资源寻址，草稿 schema 2 自定义 Data 编解码，旧 schema 1 自动读、显式保存迁移；模板/交换 JSON 不变。新 blob 先写后提交 manifest，失败只留可清理孤儿；显式清理须解码当前/恢复/版本全部引用。ProjectLocks 是同进程递归锁，不声称多进程事务或云同步。未变化的有效设计、正文和历史可复用已保存字数，避免阅读记录修改生成全书。

V1.1 第六批：PublicationGraph 独立只读关系和诊断模型，可从 IndexedPublication 逐资源读取，限制锚点/关系/诊断数量；资源重复只报告。项目 revision 作为 Date 之外的乐观并发令牌，EditorHistory 新操作持久 ID，已有路径/OPF manifest ID 保持。版本比较不内嵌 Base64。

V1.1 第七批：DesignOverlay 统一内存与磁盘设计输出计划；磁盘模式只保留资源索引和改动文件路径，原资源按需读取，逐章正文/目录/逐资源字节验收。ProjectStore.writeEPUB 和 TemplateEngine.prepare 共用验证路径，批处理使用磁盘输出与索引审计；JobProgress 线程安全阶段快照不声称后台持久运行。复杂结构编辑/脚注迁移仍需独立文件支撑编辑器。

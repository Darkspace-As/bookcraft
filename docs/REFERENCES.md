# 参考项目与复用策略

本清单来自前期产品预研，均为候选或行为参考，不表示已集成、已通过编译、许可证已最终审定。首次引入前核查官方源码固定提交、LICENSE、间接依赖、平台支持、维护与安全情况，形成 ADR 和第三方声明。

## 候选依赖
| 项目 | 目标 | 初步许可/决策 |
| --- | --- | --- |
| [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) | OCF/ZIP 读取写入 | MIT 候选；优先验证 mimetype 首项 STORE、无 extra、资源限额 |
| [SwiftSoup](https://github.com/scinfu/SwiftSoup) | HTML 容错解析/清洗 | MIT 候选；严格 XHTML/XML 与序列化另行验证 |
| [EPUBKit](https://github.com/witekbobrowski/EPUBKit) | EPUB 元数据/目录/结构解析 | MIT 候选；与自有保真容器适配对比 |
| [Readium Swift Toolkit](https://github.com/readium/swift-toolkit) | EPUB 阅读/目录/渲染 | BSD-3-Clause 候选；评估体积、接口和本地预览需求 |
| [foliate-js](https://github.com/johnfactotum/foliate-js) | Web 电子书渲染替代方案 | MIT 候选；与 Readium/WKWebView 三选主方案 |
| [OpenCC](https://github.com/BYVoid/OpenCC) / [SwiftyOpenCC](https://github.com/ddddxxx/SwiftyOpenCC) | 简繁转换 | 分别 Apache-2.0/MIT 候选；核查字典与桥接许可 |
| [EPUBCheck](https://github.com/w3c/epubcheck) | 独立标准检查 | BSD-3-Clause 候选；开发机/版本门禁工具，非 iOS 必装 JVM |

Foundation、XMLParser、WebKit、CoreText、SwiftUI、系统文件 API 优先；只引入确有收益的库。简单预览可先用隔离 WKWebView；不同时堆叠三套渲染器。

## 代码/产品参考
- [Calibre](https://github.com/kovidgoyal/calibre)：转换流水线、TXT 导入、目录检测、CSS/字体、批量任务、错误报告。GPL 桌面项目，默认只参考公开功能与标准，不直接复制代码或整体移植。
- [Sigil](https://github.com/Sigil-Ebook/Sigil)：EPUB 容器编辑、目录、资源、元数据、章节拆分、搜索替换与检查。GPL 桌面项目，采用同样边界。
- [猫番 MaoFan](https://github.com/Darkspace-As/qimao-downloader-enhanced)：已记录的扉页、正文、书评、段评、内嵌资源、排版预设、长书及 ZIP 门禁。Flutter/Dart；SSLA 1.0 含非商业约束和署名要求，不能直接假定可迁移为宽松许可。先审计实际 RC25 导出链路，再决定合规移植或独立实现。原项目保持封存。
- [vreader](https://github.com/lllyys/vreader)、[Inkstone](https://github.com/ZHS-XER/Inkstone)、[CrossX](https://github.com/jtvargas/crosspoint-app)：候选 iOS 实现参考；核实仓库、实际功能、架构及许可后方可复用。
- Readingo（用户称 Reading Go）、Galley：参考本地中文书籍处理、编辑入口和信息组织；闭源产品不提取源码或专有素材。用户提到 AEDN，名称尚未准确核实，暂列待确认。

## 选型验证顺序
1. ZIP 读取安全、资源上限及 OCF 合规写出；2. EPUB 保真解析与复杂 XHTML 处理；3. 字符集和中文长书识别；4. 本地预览方案；5. 字体与简繁转换；6. 合规依赖清单。
每项用原创/授权夹具做小型验证，记录成功、失败和未支持场景，固定版本后再接入主链。

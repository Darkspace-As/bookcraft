# 书匠 · BookCraft 1.0.0 RC1

首个 1.0.0 版本号的发行候选，原生 iPhone 应用（iOS 17+、arm64）。

**本发行提供未签名 IPA，不是可直接安装的正式稳定版。** 需要用户自行使用合法、兼容的签名与安装方式。没有 Apple 开发者签名、真机操作和 Apple Books 兼容性实测结果，不保证安装或在所有阅读器中正常显示。

## 核心功能
- TXT/EPUB 导入导出，编码识别、分章分卷、文本清洗、受限替换与简繁转换。
- 扉页、封面、信息页、排版、字体和印章，模板保存、组合、选择性样式提取。
- 书库、草稿恢复、一键排版、批量队列与成品 ZIP。
- 受控 EPUB3 章节/正文/元数据及图片编辑、撤销重做、资源报告与安全预览。

## 验收与限制
发布工作流仅在核心测试、六份独立 EPUBCheck、Release 模拟器启动及无签名设备构建与 IPA 校验全部成功后发布。查看同一提交的 Actions 日志。合成样本不代替真实猫番书籍或真机操作测试。
复杂 EPUB/CSS、完整富文本、全链路流式编辑、后台持续执行、自由画布和完整字体图像解析尚有限制。始终保留原书，重要书籍请先检查导出结果。

## 附件
- BookCraft-1.0.0-unsigned.ipa：未签名 arm64 包
- SHA256SUMS.txt：文件完整性摘要
- BUILD-INFO.txt：版本、构建号、平台及提交

详见 [使用说明](https://github.com/Darkspace-As/bookcraft/blob/main/docs/USER_GUIDE.md) 和 [验收清单](https://github.com/Darkspace-As/bookcraft/blob/main/docs/V1.0_ACCEPTANCE.md)。待实际签名与真机验收后再创建稳定版 v1.0.0。

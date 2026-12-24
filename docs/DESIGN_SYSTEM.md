# UI / UX 设计系统：原生 iOS 控件与 Liquid Glass

## 范围与原则
基于仓库既有设计系统与用户最近要求的通用 iOS 原生 Liquid Glass 规范核心：内容层保持清晰，玻璃集中于导航、搜索及操作层；顶部滚动边缘使用系统模糊。优先 SF Symbols、SwiftUI NavigationStack/TabView/List/Form/Section、系统搜索、菜单、确认弹窗、文件选择器和分享。禁止用手工透明卡片、描边、阴影叠层模拟 Liquid Glass，不在正文或设置表单滥用玻璃。保留自定义主题主色、字号与字体、明暗模式；系统语义色优先，危险操作使用系统 destructive role。

## SDK 与兼容
使用 Xcode 26/iOS 26 SDK 编译，最低 iOS 17 不变。iOS 26+ 使用原生 TabView 的悬浮 Liquid Glass 和系统选中动画，scrollEdgeEffectStyle(.soft,for:.top) 配合原生导航；需要独立操作层材质时使用 glassEffect(.regular,in:Capsule())。iOS 17–25 使用普通系统 TabView 与 regularMaterial，不宣称是 Liquid Glass。设置可关闭顶部模糊，降低透明度使用不透明系统背景；系统动画尊重辅助功能。原自制悬浮栏移除，iOS 26 的浮动样式由系统控制；设置提供滚动时收起选项，旧版本偏好字段保留解码。

## 信息架构
四个一级栏目：工作台（导入、批量转换、一键排版、自动化方案、历史任务、最近项目）、书库（搜索、排序、筛选、左侧封面列表/方格）、模板（默认、我的、子模板、导入、预设、资源）、设置（外观、图标、文本、排版、权限、日志、关于）。一级仅显示入口和简短副标题；二级分类、三级详细配置；复杂字段可用四级。书籍详情展示封面和基本资料，模板、详细编辑、成品及危险操作分区；书籍编辑路径隐藏底部导航，返回恢复。保持所有已有功能及原书安全。

## 组件契约
BookPageStyle：统一导航标题与滚动边缘，书籍编辑路径隐藏 TabBar；BookMenuLabel：一级和普通菜单共享语义字号、动态字体、图标宽度、触控区域、短副标题；NavigationLink 自带箭头，按钮仅必要时补箭头。List/Form 使用系统分组。数值使用紧凑 Stepper、等宽数字与长按恢复默认；避免巨型滑块和重复说明。BookBusyIndicator 为单独控制层，透明度降低时使用实体背景。书库搜索继续用系统 searchable，放在导航抽屉；不自绘搜索框。现有系统警告、确认、文件选择及分享保持不变。

## 验收
不以示意图或编译代替真机。CI 必须检查 iOS 26 SDK、核心回归、七份 EPUBCheck、模拟器启动/导入自检/原生选择器和设备 Release 构建；保存模拟器启动与选择器截图。额外手动检查四栏动画、列表滚动、深浅色、长标题、大字、降低透明度、减少动态效果、键盘及最底部删除行。真机与旧系统布局仍需实际复验。

Apple 参考：
- https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass
- https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views
- https://developer.apple.com/design/human-interface-guidelines/scroll-views

## 智能精修界面补充
规则开关放在二级页面，一级主页面聚焦检查、方案、审核与预览；单本和批量任务使用准确的动作标题。保留原生系统列表、导航与 BookPageStyle。视觉验收仍需真机执行。

### 编辑区适配

共享 BookActionRow 使用 ViewThatFits 处理大字与窄屏。BookProofHeight 在横屏紧凑高度及辅助字号下缩小嵌入式预览。验证时检查最小支持屏幕、横屏和键盘弹出后控件可达性，逐页检查 VoiceOver 阅读顺序与图层状态。编译和启动冒烟不覆盖这些交互。

### 正文定位与中断提示

可视化正文使用原生工具栏、序号输入弹窗和列表滚动定位。TXT 展开样张以分段控件切换当前组和章首，保留横屏、辅助字号与键盘降级。未应用文字与已应用恢复稿分别说明，恢复时让用户再次核对。任务历史用图标、文字和重查按钮呈现中断或不可读状态，不展示内部路径与标识。

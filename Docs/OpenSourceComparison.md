# Winify 同类项目源码对照

按模块记录查阅过的项目。下列表格用于比较实现，鼠标优化的参数参考单独说明。

## 绿灯最大化

Winify 要保留 macOS 自己的填充、还原和拖动行为。判断依据是窗口如何放大、由谁保存上次大小，以及应用缺少「填充」命令时如何处理。视觉上占满桌面不能证明系统已经记录了平铺状态，见[本机对照实验](NativeTiling.md)。

| 项目 | 代码路径 | 对 Winify 的意义 |
| --- | --- | --- |
| Woosh | [保存尺寸与定时动画](https://github.com/notdanna/woosh/blob/431f69312c9cf4242a3a0665f4358839445af5fe/Sources/Woosh/Services/WindowMaximizer.swift#L151-L217)，[写入窗口位置和大小](https://github.com/notdanna/woosh/blob/431f69312c9cf4242a3a0665f4358839445af5fe/Sources/Woosh/Services/WindowMaximizer.swift#L335-L365) | 用定时器插值绘制动画，依赖目标窗口允许修改外框。 |
| FindFix | [命中检测与尺寸切换](https://github.com/j0di3x/FindFix/blob/09562cdc8832eceed921987f4c77ad5220278245/FindFix/Features/MaximizeOnGreenFeature.swift#L50-L84) | 先检查点击位置和辅助功能按钮，再按可用屏幕范围改外框。可以单独研究点击识别。 |
| BetterGreenButton | [分应用处理](https://github.com/Myraas/BetterGreenButton/blob/078a7661238e3d5777b4b33302b5e6931df4feec/Sources/BetterGreenButton/GreenButtonInterceptor.swift#L121-L126)，[访达填充与手动还原](https://github.com/Myraas/BetterGreenButton/blob/078a7661238e3d5777b4b33302b5e6931df4feec/Sources/BetterGreenButton/GreenButtonInterceptor.swift#L149-L185)，[模拟 Option 点击](https://github.com/Myraas/BetterGreenButton/blob/078a7661238e3d5777b4b33302b5e6931df4feec/Sources/BetterGreenButton/GreenButtonInterceptor.swift#L192-L215) | 访达用 Fn-Control-F，其他应用走普通缩放。无法保证两类窗口有相同的还原行为。 |
| Open Right Zoom | [记录与还原](https://github.com/Michele0303/open-right-zoom/blob/159ee9699473a9ac61f072b154f3ced0a3024761/OpenRightZoom/WindowMaximizer.swift#L107-L126)，[调整外框](https://github.com/Michele0303/open-right-zoom/blob/159ee9699473a9ac61f072b154f3ced0a3024761/OpenRightZoom/WindowMaximizer.swift#L210-L228) | 由工具保存和重写外框。 |
| Macsimize | [拖动前核对](https://github.com/apotenza92/macsimize/blob/37e4527158cc3ddaece074fc957327eb59a2689a/Macsimize/MaximizeStrategy.swift#L246-L278)，[计算还原位置](https://github.com/apotenza92/macsimize/blob/37e4527158cc3ddaece074fc957327eb59a2689a/Macsimize/MaximizeStrategy.swift#L315-L332) | 先对比当前外框和上次最大化结果，避免沿用已失效的尺寸。拖动还原由工具自己处理。此仓库仅作为公开源码参考。 |

这五种实现都没有展示如何在目标应用缺少填充命令时，由外部工具静默触发系统填充并保留原生拖动还原。对 QQ 继续保留原绿灯行为。

## 其他模块

| 模块 | 可对照的处理 |
| --- | --- |
| 关窗退出 | DotQuit 在[窗口销毁后延迟核对](https://github.com/nodemt/DotQuit/blob/4355c73abfa0e681ab2c924880cc965f3a771040/DotQuit/Core/WindowWatcher.swift#L236-L289)，并在事件发生时采样 Option，让用户能临时反转名单规则。Woosh 在[多个时间点复查](https://github.com/notdanna/woosh/blob/431f69312c9cf4242a3a0665f4358839445af5fe/Sources/Woosh/Services/AutoQuit/AutoQuitService.swift#L272-L291)。Winify 已有延迟检查，额外复查适合先作为漏报测试。 |
| 新建文件 | FinderRight 把[文本、Office 和自定义模板](https://github.com/funny-dog/FinderRight/blob/1aecd33c2df4ce62bb462ca87bb7d6fccf2d1e3c/FinderRightKit/Sources/FinderRightKit/NewFileTemplateCatalog.swift#L1-L40)放进同一份列表。newfile 将[模板内容写入新文件](https://github.com/mariusgm/newfile/blob/0ee39ada56b1ad4628e1da3bec9806b3dae4c5d8/Extension/FinderSync.swift#L232-L242)，禁止覆盖已有文件。后者适合参考文本初始内容，Office 仍需有效的文档模板。 |
| 常用操作 · 剪切 | Shear 把[剪切、粘贴转换为访达快捷键](https://github.com/flewgg/Shear/blob/8acd42219d3965a359330672802419c7f66b873f/Shear/EventTapManager.swift#L130-L157)。FinderRight 在[键盘粘贴时调用访达移动命令](https://github.com/funny-dog/FinderRight/blob/1aecd33c2df4ce62bb462ca87bb7d6fccf2d1e3c/FinderRight/Services/FinderShortcutInterceptor.swift#L478-L489)，另有[剪切角标](https://github.com/funny-dog/FinderRight/blob/1aecd33c2df4ce62bb462ca87bb7d6fccf2d1e3c/FinderRightSync/FinderSync.swift#L50-L97)和[取消剪切菜单](https://github.com/funny-dog/FinderRight/blob/1aecd33c2df4ce62bb462ca87bb7d6fccf2d1e3c/FinderRightSync/FinderSync.swift#L673-L676)。MacRightClick 的[跨卷移动处理](https://github.com/guyue55/MacRightClick/blob/552effdd3054abcd74dd6dc30e213cd33838da6c/Sources/RightClickAssistant/Core/Actions/FileManageAction.swift#L463-L523)适合对照部分失败时的状态。 |
| 常用操作 · 图片和删除 | Woosh 处理[图片格式和命名](https://github.com/notdanna/woosh/blob/431f69312c9cf4242a3a0665f4358839445af5fe/Sources/Woosh/Services/Finder/FinderPasteImageSupport.swift#L9-L39)。FindFix 会[抑制按键连发并确认永久删除](https://github.com/j0di3x/FindFix/blob/09562cdc8832eceed921987f4c77ad5220278245/FindFix/Features/FinderDeleteKeyFeature.swift#L36-L72)。它用键盘与偏好设置选择操作，和 Winify 的 Shift 点击不同。 |
| 刷新 | [FinderRefresh](https://github.com/jimliddle/FinderRefresh) 提供访达工具栏里的脚本应用。仓库中看到的是打包应用，未核实开源许可或等效的右键实现。Winify 在[右键操作](../Sources/WinifyFinder/FinderExtension.swift)中向系统通知目标路径发生变化。 |

## 值得保留的回归用例

- 进入或离开全屏、切换标签页时，短时间没有可见窗口不应触发误退出。
- 剪切后重新复制、原文件被移动、同名冲突、跨卷失败时，检查剪切状态和实际文件位置是否一致。
- 拖动或手动调节窗口后再点绿灯，不应使用已经失效的还原尺寸。

## 鼠标优化

感谢 Noah Nuebling 的 [Mac Mouse Fix 3.1.0](https://github.com/noah-nuebling/mac-mouse-fix/tree/3.1.0)。滚轮的时间窗口、速度区间和减速参数参考其 [ScrollAnalyzer](https://github.com/noah-nuebling/mac-mouse-fix/blob/3.1.0/Helper/Core/Scroll/ScrollAnalyzer.m)、[ScrollConfig](https://github.com/noah-nuebling/mac-mouse-fix/blob/3.1.0/Helper/Core/Config/ScrollConfig.swift) 和 [Scroll](https://github.com/noah-nuebling/mac-mouse-fix/blob/3.1.0/Helper/Core/Scroll/Scroll.m)。该项目采用自定义 [MMF License](https://github.com/noah-nuebling/mac-mouse-fix/blob/3.1.0/License)，其中包含署名及发布条件。

Winify 使用独立编写的滚轮计算和事件处理，没有引入上游源文件或二进制。标准档以最近三个滚轮间隔估算速度，间隔超过 160 毫秒时重新计算。单次移动先匀速，剩余距离足以完成减速时转为指数衰减。速度为 1 倍、屏幕高度为 1080 时，单独慢拨一格为 60 像素。连续快拨时每格可达 120 像素，长时间快速滚动另有受限的加速。方向、目标应用或修饰键变化时丢弃上次剩余位移。

柔和档使用更缓的衰减。连续拨动的额外加速有上限，未模拟完整的触控板手势和回弹。缩放仍使用应用快捷键。

「iPhone 镜像」的滚轮模拟参考 Mac Mouse Fix 的[触控板模拟参数](https://github.com/noah-nuebling/mac-mouse-fix/blob/3.1.0/Helper/Core/Config/ScrollConfig.swift#L819-L822)、[事件配对](https://github.com/noah-nuebling/mac-mouse-fix/blob/3.1.0/Helper/Core/Touch/GestureScrollSimulator.m#L569-L640)和[惯性切换](https://github.com/noah-nuebling/mac-mouse-fix/blob/3.1.0/Helper/Core/Scroll/Scroll.m#L941-L1015)。模拟手指滑动时，每次位移都发出一对时间戳相同的滚动和手势事件。松手时先用零位移结束接触，再单独发送递减的惯性滚动。Winify 为镜像单独设置每格距离和连续滚动上限，惯性包含在总距离内。

在 Mac Mouse Fix 中，[模拟选项只在高平滑度下显示](https://github.com/noah-nuebling/mac-mouse-fix/blob/3.1.0/App/UI/Main/Tabs/ScrollTabController.swift#L99-L108)。Winify 将其用于镜像，保留独立的速度设置。标准档 1 倍速、显示高度 1080 时，慢拨每格 90 像素。沿用[最近三个间隔的均值](https://github.com/noah-nuebling/mac-mouse-fix/blob/3.1.0/Helper/Core/Scroll/ScrollAnalyzer.m#L211-L247)计算速度，快拨每格最多 180 像素。按[动画阶段判断](https://github.com/noah-nuebling/mac-mouse-fix/blob/3.1.0/Helper/Core/Touch/TouchAnimatorBase.swift#L556-L600)，即使速度已经下降，最后一次拨动后的前 160 毫秒内仍发送手势事件。续拨以最近一帧为起点，单次待滚动距离上限为 4096 像素。镜像模式不叠加跨次快速拨动的额外倍速。

早期试验也参考了 [iphone-mirror-mcp 的手势说明](https://github.com/nickatnight96/iphone-mirror-mcp/blob/14da7d5c244f1bac933874b67d9f9f3dde4ad757/docs/architecture.md#gestures)。模拟仅在 macOS 端生成滚动相关事件，部分手势字段未公开，系统更新可能影响效果。关闭模拟后沿用无手势阶段的像素滚动。

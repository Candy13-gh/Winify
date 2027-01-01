# 参考项目与第三方许可

Winify 的项目许可见 [LICENSE](LICENSE)。下表记录开发时查阅的项目和版本。项目名链接到对应版本的源代码，许可列链接到随应用提供的文本。表中各项目保留各自的版权和许可。

Winify 使用 Apple 系统框架构建。以下项目没有作为库链接进应用。功能对照和实现差异见[开发笔记](Docs/OpenSourceComparison.md)。

| 项目 | 参考内容 | 上游许可 |
| --- | --- | --- |
| [Swift Quit](https://github.com/onebadidea/swiftquit/tree/e79862878defee63c77012b45f1af74cdb02bf72) | 关闭最后一个窗口后退出应用 | [GPL-3.0](Resources/Licenses/GPL-3.0.txt) |
| [Mac Mouse Fix](https://github.com/noah-nuebling/mac-mouse-fix/tree/3.1.0) | 滚轮加速、惯性、修饰键与触控板模拟 | [MMF License](Resources/Licenses/MMF.txt) |
| [Swipewheel](https://github.com/Saba-Burduli/swipewheel/tree/449704e9f7637cd267b0590d7fd7b364a20b11c6) | Saba Burduli 的 Trackpad.swift 和 SwipeEngine.swift，改写设备识别及滑动生成，支持横向、修饰键与窗口遮挡检查 | [MIT](Resources/Licenses/swipewheel.txt) |
| [Mos](https://github.com/Caldis/Mos/pull/1045) | Caldis 的镜像兼容性实验，仅参考研究结论，未引入代码或资源 | [CC BY-NC 4.0](https://github.com/Caldis/Mos/blob/67df39816e76b30eb484bbac0dd510db317c7289/LICENSE) |
| [iphone-mirror-mcp](https://github.com/nickatnight96/iphone-mirror-mcp/tree/14da7d5c244f1bac933874b67d9f9f3dde4ad757) | 对照测试镜像滚动手势，未引入上游代码 | [MIT](Resources/Licenses/iphone-mirror-mcp.txt) |
| [DotQuit](https://github.com/nodemt/DotQuit/tree/4355c73abfa0e681ab2c924880cc965f3a771040) | 窗口关闭后的延迟检查 | [GPL-3.0](Resources/Licenses/GPL-3.0.txt) |
| [Woosh](https://github.com/notdanna/woosh/tree/431f69312c9cf4242a3a0665f4358839445af5fe) | 窗口缩放与关窗退出 | [GPL-3.0-or-later](Resources/Licenses/GPL-3.0.txt) |
| [FindFix](https://github.com/j0di3x/FindFix/tree/09562cdc8832eceed921987f4c77ad5220278245) | 识别窗口绿灯与删除确认 | [GPL-3.0](Resources/Licenses/GPL-3.0.txt) |
| [BetterGreenButton](https://github.com/Myraas/BetterGreenButton/tree/078a7661238e3d5777b4b33302b5e6931df4feec) | 不同应用的绿灯行为 | [MIT](Resources/Licenses/BetterGreenButton.txt) |
| [Open Right Zoom](https://github.com/Michele0303/open-right-zoom/tree/159ee9699473a9ac61f072b154f3ced0a3024761) | 保存和恢复窗口尺寸 | [MIT](Resources/Licenses/open-right-zoom.txt) |
| [Macsimize](https://github.com/apotenza92/macsimize/tree/37e4527158cc3ddaece074fc957327eb59a2689a) | 拖动窗口时还原原始大小 | 未确认 |
| [FinderRight](https://github.com/funny-dog/FinderRight/tree/1aecd33c2df4ce62bb462ca87bb7d6fccf2d1e3c) | 新建文件模板与访达移动操作 | [MIT](Resources/Licenses/FinderRight.txt) |
| [newfile](https://github.com/mariusgm/newfile/tree/0ee39ada56b1ad4628e1da3bec9806b3dae4c5d8) | 文件模板与重名处理 | [MIT](Resources/Licenses/newfile.txt) |
| [Shear](https://github.com/flewgg/Shear/tree/8acd42219d3965a359330672802419c7f66b873f) | 访达剪切与粘贴快捷键 | [GPL-3.0](Resources/Licenses/GPL-3.0.txt) |
| [MacRightClick](https://github.com/guyue55/MacRightClick/tree/552effdd3054abcd74dd6dc30e213cd33838da6c) | 跨磁盘移动文件的处理 | [Apache-2.0](Resources/Licenses/Apache-2.0.txt) |
| [FinderRefresh](https://github.com/jimliddle/FinderRefresh/tree/fb1095ab02342176fd2675fe19c76f00aa0337df) | 刷新访达目录的功能灵感 | 未确认 |

## 鼠标滚动与 Mac Mouse Fix

Mac Mouse Fix © 2019–2023 Noah Nuebling。Winify 参考了 Mac Mouse Fix 3.1.0 的滚轮时间间隔、速度范围、减速参数及[触控板模拟的事件配对方式](https://github.com/noah-nuebling/mac-mouse-fix/blob/3.1.0/Helper/Core/Touch/GestureScrollSimulator.m#L569-L640)。[滚动计算](Sources/Winify/Modules/Mouse/WheelMotion.swift)与事件处理由 Winify 独立实现。上游采用自定义 [MMF License](https://github.com/noah-nuebling/mac-mouse-fix/blob/3.1.0/License)，其中对派生作品的署名和可执行程序的发布有专门条款。此处的致谢不改变上游许可。

## 维护这份清单

- Macsimize 和 FinderRefresh 在查阅的版本中未确认许可，仅作行为参考。请勿假定其源码或资源可自由分发。
- 新增引用时，同步更新[应用内鸣谢](Sources/Winify/App/Credits.swift)、本页和 [Licenses](Resources/Licenses) 中的许可及署名。记录具体版本、文件来源和修改内容，核实可再分发范围后再引入外部代码或资源。

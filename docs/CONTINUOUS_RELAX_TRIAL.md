# Shift 连续松弛试用记录

基于 MQD v1.1.0，面向 3ds Max 2024。试用桥接版本为 `0.17.11-max2024-v16-continuous-relax`，本页记录当时的测量条件。v1.2.0 已将连续松弛集成进 V16，默认半径从试用时的 36 改为 72 个视口逻辑像素。

## 试刷

从已有网格内部按住 Shift，按下左键拖动。小范围来回扫能逐渐整理局部，大范围快速扫会覆盖更多位置。松开左键或先松开 Shift 都可以结束本笔。按 Tab 调节半径、焦距和强度。本轮试用半径为 36 个视口逻辑像素，焦距 50，强度 1。笔刷圈径跟随半径设置，缩放视图会改变它对应的模型范围。

内部起笔以 1 个逻辑像素为阈值。单击补面、边界延展、Ctrl + Shift 整圈延展保留原有路径。外轮廓、隐藏点和松散点保持原位。一笔形成一条 `MQD Relax` 撤销记录，取消时还原原始坐标。已在基础 Editable Poly 以及分别带一层 TurboSmooth 或 OpenSubdiv 的测试网格上检查。其他修改器组合尚未验证。

## 实现

- [笔划采样](../source/native/MayaQuadDrawInternalRelaxV21/RelaxPath.h)按累计路程补齐笔刷落点，跨输入消息保留未走完的距离。间距为半径的 16%，限制在 0.75 到 6 个逻辑像素之间。速度影响单位时间走过的路程，半径由用户控制。静止时不累积。
- [内部识别](../source/native/MayaQuadDrawInternalRelaxV21/RelaxHover.h)复用目标表面加速结构。对边界、散点和难以判定的位置回到原识别器。候选预览仍需经过提交前复查。
- [顶点计算与撤销](../source/native/MayaQuadDrawInternalRelaxV21/RelaxStroke.h)按当前邻接关系同步计算切向位移，限制位移并[重新贴合参考表面](../source/native/MayaQuadDrawInternalRelaxV21/RelaxSurface.h)。取基础多边形对象，记录实际变化的顶点，使用 Max 的 RestoreObj 与 theHold。当前笔划复用已确认的可见性。薄壳与急折处仍需要用真实模型检查。
- [交互脚本](../payload/MayaQuadDraw_Max2024/runtime/MayaQuadDraw_Core.ms)在同一个追踪器中处理按下、移动和松手，按需刷新视口。一次按键松开只收尾一次，避免随后松鼠标触发补面。可通过 `MayaQuadDrawR6.lastRelaxReport` 查阅本次会话最近一笔。

## 实测与限度

全程使用同一台机器原先打开的 3ds Max 2024.2。为保留当前进程，临时加载版本使用独立类 ID、函数名和文件名。测试通过主线程脚本送入坐标和按键释放通知，未模拟系统鼠标。Max 脚本计时不等同于从实体按键到画面呈现的延迟。

| 测试 | 结果 |
| --- | --- |
| 625 点，三趟相同折返路径 | 分别发送 4 条和 217 条坐标，均为 76 次采样，175 个点移动，结果坐标最大差值为 0 |
| 3,721 点，51,200 个目标三角形，偏移 0.1 | 半径 36 和 54 时分别移动 1,104 和 1,723 个点。边界不动。半径 36 时偏移最大误差约 0.0000044 个场景单位 |
| 早期候选双层及球面 | 间距 0.002 个场景单位时前层移动 108 点、背层 0 点。球面约束对实际三角网格的最大误差约 0.0000172 |
| 361 点可见试刷网格 | 中部顶点偏离一环邻点平均位置的均值从 0.450 降到 0.168、0.076、0.040。72 个外缘点保持原位 |
| 起笔与收尾 | 一次可见网格验证中，强制刷新下取消用时 17 毫秒，改成按需刷新后取消和正常松手提交均在毫秒计时器中记录为 0。首次建立表面索引的另一组测试曾用约 10 毫秒 |
| 修改器与历史 | TurboSmooth 和 OpenSubdiv 各自通过精确撤销及重做。原 V4 自检通过 81 项。后续改动仅涉及刷新时机，并单独验证了提交、撤销及实际下一帧 |

[主机测试](../tests/max/MQD_ContinuousRelaxTest.ms)在空白测试场景、已加载试用桥接模块时运行。先调用 `MQDFlowTest.setup()`，再调用 `MQDFlowTest.sweep()`。复现实验半径可改用 `MQDFlowTest.sweep r:36.0`。默认取消笔划并核查原坐标。测试真实提交可调用 `MQDFlowTest.sweep commit:true`，待主线程返回后再分别执行 `MQDFlowTest.history false` 和 `MQDFlowTest.history true`。旧版对照分支需要另行编译的历史测试模块。另有[独立路径测试](../tests/native/continuous_relax_tests.cpp)。

## 对照资料

- [Maya Quad Draw 松弛操作](https://help.autodesk.com/cloudhelp/2025/ENU/Maya-Modeling/files/GUID-171B1A46-C616-4D92-83D8-C6440A51264C.htm)与 [3ds Max Paint Options](https://help.autodesk.com/cloudhelp/2023/ENU/3DSMax-Modeling/files/GUID-4597CABB-7C7F-406C-891E-58D29A0B017F.htm)用于比较公开操作和笔刷参数。Max 2024 SDK 本地样例包括 PolyPaint 和 PainterInterface。无法从这些资料确认 Maya 的内部速度曲线。
- [Blender 笔触机制](https://docs.blender.org/manual/en/3.4/sculpt_paint/brush/stroke.html)与 [paint_stroke.cc](https://github.com/blender/blender/blob/main/source/blender/editors/sculpt_paint/paint_stroke.cc)提供按路程采样的对照，[Relax 笔刷](https://github.com/blender/blender/blob/main/source/blender/editors/sculpt_paint/mesh/brushes/relax.cc)和 [RetopoFlow Relax](https://docs.retopoflow.com/v4/relax.html)用于比较曲面上的连续松弛。仅作行为与源码研究，未将其他项目的 GPL 代码编入 MQD。

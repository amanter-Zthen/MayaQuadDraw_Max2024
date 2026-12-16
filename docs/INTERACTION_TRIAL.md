# MQD 视口交互试用版

2026-12-16，3ds Max 2024.2 中文版。开发桥接标识 `0.17.15-max2024-v16-interaction`。比较对象为上一轮[连续松弛试用版](CONTINUOUS_RELAX_TRIAL.md) `0.17.11`。本页保留试用时的测量条件。v1.2.0 包含下方的即时重绘修复，松弛默认半径为 72 个视口逻辑像素。

## 上手

选中已有参考面的工作网格，启动 MQD。鼠标滑到顶点后立即轻拖，再切到边、面和空处。按住 Shift 经过洞口，试一次亮框后单击，再试一次鼠标停着直接按 Shift 单击。沿洞口内侧靠近边和角也可以补面。拖动开放边仍是延展，从网格内部起笔仍是连续松弛。按 Tab 收放面板，右键退出。

只有光标在洞内、命中的边或点属于这个洞口，且可见性和拓扑检查通过时，闭合洞口才允许提交。封闭四边洞优先使用实际边界顺序，避免被洞外更近的散点挤掉一个角。悬停与点击之间如果改变了对象、目标、时间、视角、点位或圈选结果，旧预览作废。普通散点沿用 Step Build 的最近四点筛选。三个散点仍不能单独构成三角面。

## 具体改动

- [输入分发](../source/native/MayaQuadDrawNativeBridgeV15/MayaQuadDrawNativeBridgeV15.cpp)记录按下坐标，按住 Shift 时在鼠标静止处触发预览。移动首个增量允许按起点复核，确认后交给 Max Move。松弛、延展和单击各自完成本次手势。
- [识别](../payload/MayaQuadDraw_Max2024/runtime/MayaQuadDraw_Recognizer.ms)与[原生查询](../source/native/MayaQuadDrawNativeBridgeV16/InteractionQuery.h)按视口坐标筛选，按需检查目标层深度。普通识别保留点、边、面优先顺序。焊接排除被拖动点。预览标记按样式成组绘制。[空间排序](../source/native/MayaQuadDrawNativeBridgeV16/SpatialOrder.h)加快参考表面索引构建。
- [候选面](../payload/MayaQuadDraw_Max2024/runtime/MayaQuadDraw_CandidatePreview.ms)在一次验证中复用每个角的邻接边。封闭洞口按现有边界检验绕序。[点击提交](../payload/MayaQuadDraw_Max2024/runtime/MayaQuadDraw_Core.ms)只在同一同步调用里复用刚算出的可见点。已经画出来的框每次点击仍复查。原生接口在网格副本上试建，再按相同点序提交给 Editable Poly 并核对撤销记录和面变化。
- 没有上层修改器且从对象级启动时，保持当前层级并临时显示工作顶点。带细分时仍使用基础网格顶点级。手动选择上层会结束绘制并保留新选择。移动期间的诊断留在内存里，退出时批量写日志。会话内的 `MayaQuadDrawR6.lastMoveTimings` 记录最近一次移动的类型、索引、事件数、首个和最慢一次移动的处理时间，单位毫秒。

## 补面后立即显示（2026-12-16 追加）

在已打开的 Max 中，用户的最后一次补洞使面数从 340 变成 341，边数保持 721。复现时，原程序的 `setNeedsRedraw()` 仅登记刷新，临时网格已增加一个面，提交函数返回之前的重绘回调计数为 0，读取视口得到的仍是旧像素。一次增量重绘即可得到与完整重绘一致的采样值。[Max 2024 的刷新接口说明](https://help.autodesk.com/cloudhelp/2024/ENU/MAXScript-Help/files/MAXScript-Tools-and-Interaction/Interacting-with-the-3ds-Max/Viewports/GUID-52E2EA19-D42C-4240-A061-CB0DC364267E.html)区分了延后刷新、立即增量重绘和完整重绘。

[建面提交](../payload/MayaQuadDraw_Max2024/runtime/MayaQuadDraw_Core.ms)现在在成功后清掉旧候选与悬停标记，调用一次 `redrawViews()`。失败、移动、悬停和连续松弛继续使用原有刷新策略。修复仅涉及脚本，原生桥接版本保持不变。

[视口回归](../tests/max/MQD_FaceRedrawTest.ms)在同一固定视角下对比提交前、提交返回时、完整重绘后三次视口采样。先加载交互回归脚本，再加载视口回归脚本。在未命名的空白透视着色场景、退出 MQD 后调用 `MQDFrameTest.run()`。四个散点、四边洞和三角洞分别覆盖预览后提交和直接点击。6 项各即时重绘一次，4 处采样与完整重绘对照的最大色差均为 0。小型测试网格中，含重绘调用的提交耗时为 4.40–5.57 ms。62 项交互检查与 84 项静态检查同时通过。

## 同机测量（立即重绘修复之前）

下表的补面计时不含本次新增的立即增量重绘，不能用作修复后点击到画面显示的总耗时。

同一已打开的 Max，225% 缩放，逻辑视口 1284 × 595。使用主线程 Stopwatch，操作脚本从启动、识别、手势准备或点击入口计时。数字不包含实体鼠标到达、显卡绘制和屏幕呈现。工作树与临时加载副本使用不同的原生函数名、类 ID 和文件名，已逐个核对归一化后的源码。

| 场景 | 样本和结果 |
| --- | --- |
| 379 点，无上层，从对象级进入与退出 | 上轮 3 组中位数 104.83 和 54.28 ms。本轮 6 组中位数 5.18 和 6.22 ms，最大值 7.98 和 8.79 ms |
| 3,721 点，普通识别 | 上轮两个位置强制重查为 82.86 和 68.83 ms。本轮三个顶点位置各测 40 次，热态中位数 0.18–0.20 ms，各组 P95 均低于 0.36 ms。两轮样本量和入口不同 |
| 3,721 点，按下重查和拖动准备 | 三组各 40 次，中位数 0.18–0.20 ms。查焊接目标约 0.13–0.14 ms。这里没有计入 Max 原生移动和细分求值 |
| 3,721 点，移除一个面，鼠标靠近洞口顶点 | 交替运行 40 次，40 次都生成指定面且坐标不变，取消后面序与坐标全部还原 |
| 同一洞口，未预览直接补 | 20 次中位数 8.05 ms，P95 为 9.15 ms，最慢 11.80 ms。19 次低于 10 ms |
| 同一洞口，先预览再补 | 预览单独计时，中位数 5.67 ms。点击 20 次中位数 7.05 ms，最慢 7.97 ms |
| 四个散点，走真实跟踪器分发脚本事件 | 无预览 1.50 ms，已亮框 0.62 ms，各 1 次，均生成原点序。未模拟系统鼠标 |
| 带一层 TurboSmooth 或 OpenSubdiv，已在基础顶点级 | 各一组，进入 2.91 / 3.74 ms，退出 4.46 / 5.21 ms |
| 同样的细分，从基础对象级进入 | 进入 58.09 / 51.87 ms，退出 18.68 / 20.03 ms |
| 从上层细分本身进入 | 进入 210.15 / 217.49 ms，恢复上层 54.90 / 96.98 ms。独立执行 Max 上层切基础网格已耗时 182.68 / 173.25 ms |

**修改器范围**　当前验证范围为基础 Editable Poly，以及单独一层 TurboSmooth 或 OpenSubdiv。大网格、复杂叠层、薄壳急转和其他修改器仍需按具体模型验证。建议保存工作副本。已经位于基础顶点级时切换最快。

## 复测

- [Max 交互回归脚本](../tests/max/MQD_InteractionQueryTest.ms)在载入候选并退出 MQD 的无标题空场景中运行文件，随后在监听器调用 `MQDInteractionTest.run()`。脚本自行构造临时网格。每次提交使用独立的临时撤销范围并取消，最后只移除脚本创建的对象。本次在明确列出既有测试对象的同一 Max 中完成 62 项检查，失败 0。另有 483 项原生测试、84 项静态检查通过。
- [原生用例](../tests/native)包括空间索引、可见性、建面、笔划采样和 Tab 策略。新旧查询对比涉及 144 次命中、144 次焊接查询、73 组最近点排序和 23 组常规候选，结果一致。额外的闭合洞口优先规则由专门用例覆盖。四组松弛笔划与上版逐点比较，最大差值为 0。
- 真实拖动首帧、长时间连续绘制和不同显示设备的体感需要手动验收。上表保留发布前独立试用阶段的测量结果。

## 参考实现与适用范围

对照本机 Max 2024 SDK 的 `samples/maxscript/mxsagni/GraphicsWindow.cpp`、`include/mnmesh.h` 和随 Max 安装的 `PolyTools.ms`，核对 DPI 转换、单侧边顺序与原生工具调用。视口回调参见 [Autodesk MAXScript 文档](https://help.autodesk.com/cloudhelp/2024/ENU/MAXScript-Help/files/MAXScript-Tools-and-Interaction/Change-Handlers-and-Callbacks/GUID-1961F536-7F01-4D72-930C-4B9432952B79.html)。

对比了 [Blender 的网格吸附](https://github.com/blender/blender/blob/main/source/blender/editors/transform/transform_snap_object_mesh.cc) 与 [RetopoFlow 的空间筛选](https://github.com/CGCookie/retopoflow/blob/master/addon_common/common/maths_accel.py)，参考了 [NVIDIA 的 Morton 排序说明](https://developer.nvidia.com/blog/thinking-parallel-part-iii-tree-construction-gpu/) 和 [madmann91/bvh](https://github.com/madmann91/bvh) 的加速结构设计。只对比算法和组织方式。MQD 侧独立实现，本轮实测对象只有 Max 插件。

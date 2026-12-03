# VPet 横屏 UI 验证记录

日期：2026-12-03。

## 环境核对

- Xcode 27.2（27B52），开发目录 `/Applications/Xcode.app/Contents/Developer`。
- XcodeGen 2.46.0，Swift 6.4.2，Node.js v24.16.0。
- 选用模拟器：iOS 27.2 / iPhone 18 Pro，ID `460F98C2-5104-493D-B6D0-CDA49E924987`。
- 已配对 iPhone 15 Pro 在设备清单中显示 `available (paired)`；本记录的 UI 回归不使用真机。
- 本地有有效代码签名身份；工程未固定开发团队，真机部署依赖 `phone/deploy.py --team`。本记录不输出凭据。

## 测试隔离与范围

`phone/UITests/RobotFaceUITests.swift` 启动应用时显式关闭摄像头和随机日常，并使用 `ROBOT_OFFLINE=1`，不连接现有 Brain。保留回环地址 `ws://127.0.0.1:1/face` 与独立测试令牌作为隔离配置，不覆盖保存的配对。测试不会控制 OM6。

当前测试随用户新的“全屏黑色、屏幕边缘直接作为地面和墙、菜单平时隐藏”要求调整，覆盖六条实际使用路径：

1. 横屏全屏显示桌宠，轻点空白打开互动菜单，再打开并关闭连接设置。
2. 从互动菜单选睡觉，再打开菜单触摸后显示摸摸回应。
3. 从菜单暂停活动，再重新打开菜单继续原来的睡觉动作。
4. 切到后台再返回，角色和睡觉状态仍在，仍可从菜单切换为待机动作。
5. 攀边动作实际运行后截图；竖持手机时舞台仍覆盖当前屏幕，菜单可操作，不要求锁死为横屏。
6. 菜单内主要入口可滚动到、可点、边界完整；关闭后只留全屏舞台。

每个测试的关键画面保存到 `.xcresult` 附件。可访问性状态通过只证明控件与状态链路工作；角色是否清晰、脚底接触、切帧效果仍须结合附件或模拟器截图检查，不将其等同于实机帧率、能耗或身体同步验收。

## 可重复命令

先由集成负责人完成资源与工程生成；本测试不自行重写工程文件。

```sh
xcodebuild test \
  -project phone/RobotFace.xcodeproj \
  -scheme RobotFace \
  -destination 'platform=iOS Simulator,id=460F98C2-5104-493D-B6D0-CDA49E924987' \
  -derivedDataPath .build/vpet-ui-validation \
  -resultBundlePath .runtime/vpet-ui-validation.xcresult \
  CODE_SIGNING_ALLOWED=NO \
  -only-testing:RobotFaceUITests
```

再次运行时使用新的结果目录，不覆盖或删除先前的 `.xcresult`。同一模拟器由一项验证独占，避免其他会话同时安装或启动应用。

原项目的非 UI 回归入口为 `npm test` 和 `tools/om6/run check`；本记录不会用运行实体机器人或部署脚本替代离线验证。

## 最终结果

六条用户路径分别取得通过证据，按下表合并记录；不是在同一设备、同一轮一次性运行六条全过。

| 路径 | 通过证据 | 设备与范围 |
| --- | --- | --- |
| 横屏全屏舞台、菜单进入连接设置并返回 | 07 轮，14.792 秒 | iPhone 18 Pro / iOS 27.2 |
| 睡觉后重新打开菜单、摸摸回应 | 05 轮，62.034 秒 | iPhone 18 Pro / iOS 27.2；后续修正未改变该行为 |
| 暂停后仍能打开菜单，再继续原来的睡觉动作 | 07 轮，23.479 秒 | iPhone 18 Pro / iOS 27.2 |
| 后台返回仍保留睡觉，再通过菜单切换待机 | 09 轮，16.077 秒 | iPhone 18 Pro / iOS 27.2 |
| 修正后的攀边、竖持全屏与菜单可操作 | 09 轮，25.047 秒 | iPhone 18 Pro / iOS 27.2 |
| 菜单可滚动、主要入口可点、关闭后回到全屏 | 08 轮，21.576 秒 | iPhone SE 3 / iOS 27.2；深色、最大辅助字号 |

09 轮最后针对性验证为 2 项通过、0 失败，共 41.124 秒。对应结果包为 `.runtime/vpet-ui-validation-20261203-09-final.xcresult`；05、07、08 的结果包按同一命名规则保留，08 名称为 `.runtime/vpet-ui-validation-20261203-08-small.xcresult`。

**小屏后台路径未覆盖。** 08 轮的后台用例在选择睡觉之前因自动化滚动定位失败而中止，没有执行后台阶段；不能用大屏 09 的通过结果声称小屏后台已通过。小屏菜单则有独立通过结果和截图。

应用源码与测试快照分别保留在 `.runtime/vpet-ui-validation-snapshot-05.json`、`-07.json`、`-08.json`、`-09.json`。08 相比 07 只有测试调整；09 相比 08 的应用差异仅为 `PetScene.swift` 攀边修正，已做针对性复验。

## 已导出的实际画面

- [横屏主画面](../../.runtime/vpet-preview-stage.png)
- [修正后攀边](../../.runtime/vpet-preview-climb.png)
- [后台返回后的舞台](../../.runtime/vpet-preview-after-background.png)
- [小屏深色最大字号菜单](../../.runtime/vpet-preview-small-dark-menu.png)
- [小屏关闭菜单后的舞台](../../.runtime/vpet-preview-small-dark-stage.png)

上述主画面、攀边和小屏菜单图片均已实际打开检查。主画面全黑，没有内部卡片框、常驻标题或按钮；角色以屏幕边缘为地面和墙。攀边原先的大面积半身裁切已修正，脸和躯干完整留在屏内。原图少量手脚边缘仍会越界，不宣称全像素无裁切；详见 [设计验收记录](VPET_DESIGN_QA.md)。

## 诊断记录与验证边界

- 旧卡片布局第 2 轮 4 项通过，只作为历史记录，不作为新全屏布局验收。
- 短动画不能先做冗余存在等待再读取状态。摸摸用例改为立即读取；后台恢复用例最终选择持续的待机状态，检验恢复与可操作性，不依赖捕捉短暂的思考帧。未为测试拉长产品动画。
- 第 4 轮睡觉行的 AX frame 为 `{{78,340.3},{718,74}}`，中心可点、整行底部在视口外；原测试把整行完全处于屏幕内作为点击前提，造成定位失败。完整 AX 保留于后续日志和附件。现在以 identifier 查找可点击元素，并单独检查自定义 List 按钮的可见命中区域至少 44pt。
- 原生 toolbar 的可访问框高为 36pt，不能用它代替系统实际命中区域。按联合验收口径，44pt 断言限定自定义 List 按钮；原生关闭按钮用可点击、实际关闭并返回完整舞台验证。
- 第 6 轮发生 `Timed out waiting for AX loaded notification`，0 项执行，属于 XCTest 初始化失败。单主模拟器启动完成后恢复验证；被中断或未封口的结果包不计为通过。
- 自动化 UI 仅在模拟器执行。root 已另行完成最终真机安装、启动与截图查看，见 [实现记录](../VPET_IMPLEMENTATION.md)；本记录不替代真机记录。
- 摄像头、OM6 运动、长期能耗和精确帧率不在本次 UI 验证范围内。

# OM 6 实机验证，2026-12-03

## 最终联动验收

用户在本轮把身体动作从小幅点头改为“手机屏幕在自身平面内左右歪头约 30°”。现已按此方向完成真实 Codex 任务、真 iPhone 表情和 OM 6 实体动作的联动。

- Ba-Chan 表情已签名安装到 iPhone 15 Pro，部署时的配对保存在 Keychain/UserDefaults；不再传配对环境变量重开应用仍可连接。
- 12:23:10 真实 Codex 任务进入 working，12:23:20 完成后手机进入 happy，Mac 启动同连接的 `tilt-30`。
- 三段运动各 3.003、6.002、3.003 秒，每段结束发零速并核对回执。共 76 条速度指令和 4 条零速指令，80 条全部匹配 ACK。单帧速度只能维持约 5° 的动作，持续刷新是达到 30° 的关键；原 GimbalController 也持续刷新速度。
- 第二侧停顿期间，相对起始姿态的四元数角差为 29.960°；最后回到起始姿态的四元数差为 0.029°。第一侧停顿没有恰好采到姿态，停前 183 ms 为 26.867°，反向开始后 361 ms 为 27.929°，不把其极值写成精确实测值。单独的 3 秒连续横滚对照已经测得 30.07°。
- 手机开心状态保持约 15.2 秒，动作第 8 秒的真机截图仍为开心，动作结束后恢复待机。用户确认“完整动作和表情都符合预期”。

完整动作原始日志为 `.runtime/om6/7317B13F-6D08-4A30-AEF4-19C9F3856D78.log`，分析见 `tilt-final-result.json`。任务文本在 `.runtime/codex-tilt-task.log`；状态时间线在 `.runtime/phone-tilt-observer.json`，第 8 秒真机截图为 `.runtime/phone-tilt-happy-8s.png`。Mac 服务日志为 `.runtime/brain-tilt-final.log`。

软件检查包括 16 项 Node 测试、Swift 离线编码/状态机检查、真机签名构建与安装、重开配对、实际任务与实体动作。持续动作固定总截止、旧段计时器隔离、缺 ACK 不续段、取消、重复状态及前一动作收尾时的新任务均有检查。这里是新功能集成验收，未将此前独立审查的旧探针快照当成本轮审查结论。

启动使用项目根目录的 `运行实体机器人.command`。现阶段只接入通过 `brain/codex.mjs run` 启动的 Codex 任务，不会自动监听所有其他桌面聊天；人脸跟随的实体动作仍未接入。约 30° 动作使用已实测的速度与时间，不是精密位置闭环。

当前设备为 OM6G-<device>。项目为本地 unborn main，没有远端，保留已有未提交原型。协议编译固定使用 GimbalController `0520bc40523e476585a633fb313ee1a35ed36a77`；参考 OM Research `b27c9230166346300af24cda95e487de69fddf5a` 和 ControlAnything `9d63c8ceed25617dc0d419f4cebd791498c93705`，没有将固定参考版本宣称为本日远端最新版。

## 已验证

- 已连接 macOS 的云台可能不广播。使用 CoreBluetooth 的已连接设备查询及指定 UUID 缓存回退，随后校验名称与 FFF0/FFF4/FFF5。
- FFF4 自然推送数据，不需要向 FFF5 写控制命令。只读监测期间，用户依次用机身摇杆左右、暂停、上下操作。
- `set=04/id=57` 从手柄 `7:1` 发出，前两个小端 Int16 对应水平、竖直摇杆，范围约 ±660，松手归零。尾四字节在本次记录中为 `01 00 00 00`。
- `set=04/id=05` 从云台 `4:0` 发出，49 字节、约 1 Hz。偏移 4 的 Int16/10 随左右动作改变，偏移 0 的 Int16/10 随上下动作改变，需处理 ±180° 回绕。偏移 24–39 的四个 Float32 具有单位四元数特征，与四段手动动作的角差对照相差不到 1°。完整坐标系、四元数排列及姿态来源仍未完全标定。
- 11:56:17.540，速度命令 `cmdType=40/set=04/id=0C`，payload `64 00 00 00 00 00 80 00`，seq2。31 ms 后收到匹配回执 `80/04/0C`、payload `00 00`。
- 262 ms 后提交零速命令，26 ms 后收到匹配回执。水平字段从 22.0° 增至 24.2°，整体四元数角差约 2.52°。用户确认面对手机屏幕向左转动并自行停止。raw100 的精确角速度及不同安装姿态下的表现尚未标定。

## 未生效的对照

`0x14` 相对水平 30° 在 `cmdType=00`、`40`，以及等待零速回执后再发送非零序号三种条件下均未观察到目标运动。最后一轮有动作前后的姿态样本，水平角变化最多 0.1°、四元数角差最多 0.046°，只收到预检与最终停止的 `0x0C` 回执。没有证据断言 OM 6 永远不支持角度模式，也没有证据需要解锁或校准。

程序只在收到匹配的零速回执后发一个动作。回执不能替代实际转动验证，停止报文提交也不保证链路故障时电机停止。短脉冲当前限制为支持 writeWithoutResponse 的特征。

## 复查入口

```sh
tools/om6/run check
tools/om6/run scan
tools/om6/run monitor UUID
tools/om6/run move UUID speed-pulse
tools/om6/run stop UUID
```

只读记录为 `.runtime/om6/9569793A-DB68-46A2-AFF0-A7600008FBBE.log`，手动标定摘要为 `.runtime/om6/telemetry-summary.json`。角度对照日志为 `15B45009-11C9-43F3-A361-47957AA2CB51.log`，有效速度试转为 `4ECE9B12-4C69-4069-9EA6-D576783D616E.log`，均在 `.runtime/om6/`。两轮精确指令、回执与姿态见 `trial-results.json`。

Mac 原生 iPad 版 [DJI Mimo](https://apps.apple.com/cn/app/dji-mimo/id1431720653?platform=mac) 列有 Apple Silicon 支持，但未针对 macOS 验证。它与 Xcode Simulator 不同。需要恢复官方初始化和控制报文时，可使用 Apple [PacketLogger](https://developer.apple.com/bluetooth/)；iPhone 路线由 Apple 的 [Bluetooth 抓包说明](https://developer.apple.com/videos/play/wwdc2019/901/)介绍。安装可用性不代表 OM 6 连接功能已经测试。

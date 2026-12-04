# WindowPal · 窗伴

A desktop companion living in your iPhone screen, with VPet animations and synchronized DJI OM 6 motion.

把 iPhone 放到云台上，让屏幕成为桌宠的窗口：黑色背景，屏幕下边缘是地面，左右边缘是墙。角色开心摇头时，整部手机跟着轻轻摆动；跳绳落地时，手机给出轻微的俯仰反馈。

这是一个独立的实验项目，由 iPhone 原生应用、Mac 动作调度服务和 OM6 蓝牙执行器组成。不是 VPet、DJI 或其他项目的官方产品。

## 互动目标

已确认的[角色与云台互动目标](docs/CHARACTER_GIMBAL_INTERACTION_GOALS.md)描述最终体验：动作从当前位置衔接，角色容忍一定倾斜，影响活动时才调整；走路呈现有阻力的天平效果。目标与当前实现、实测进度分别记录。

## 云台数据采集

设备冷却后，双击 `采集云台数据.command` 进行 60 秒只读采集，不发送运动或回中命令。支持位置、温度、异常、电量和手柄查询，未验证字段明确保留为未知。实测步骤、字段证据和报告位置见 [OM6 遥测说明](docs/OM6_TELEMETRY.md)。

## 动作验收网页

启动 `./运行桌宠联动.command` 后，打开 [本机动作验收台](http://127.0.0.1:18767/)：选动作、查看原图、调节幅度/早晚、联动重播与停止。参数只在下次演出生效；当前版本取消每次动作前的试转与完成后的统一回位，使用本机已验证的运动换算参数。12 组动作已完成一次完整实体演示，快速动作同步仍在调校；详细记录见 [完整互动与验收](docs/VPET_FULL_INTERACTIONS.md)。

## 实机演示

[![WindowPal 实机演示：iPhone 桌宠与 DJI OM 6 联动](docs/media/windowpal-demo.jpg)](https://github.com/WujunhaoGPU/windowpal/blob/main/docs/media/windowpal-demo.mp4)

[▶ 点击观看完整演示（17 秒）](https://github.com/WujunhaoGPU/windowpal/blob/main/docs/media/windowpal-demo.mp4)

## 已实现

- 12 组原版互动：左右爬墙、顶部攀爬、下落站稳、走路/快走、躲藏/探头、跳绳、蹲坐/起身、擦玻璃、玩水/泡泡、摸头/身体、提起/拖放、开心/音乐。
- 手机菜单可逐项选择，也可运行完整串联与“探头 → 爬墙 → 落地”。
- 横屏为主的原生 SpriteKit 场景，轻点角色互动，轻点空白处打开菜单。
- 开心：沿原动画 1.875 秒周期、约 10° 头部摆幅进行实体横滚跟随。
- 跳绳：按原帧落地事件触发短促俯仰。
- iPhone Core Motion 姿态回传、已验证的轴向/速度参数、从当前位置开始的相对动作、取消和超时停止。
- 可选的 Codex 任务状态桥与旧版固定动作演示。

**当前版本已完成单套设备联动演示，并按实测调整走路、探头、攀爬落地、中央平衡及泡泡边缘。用户已认可动画阶段基本完成；逐项记录和仍待验证的边界见[验收记录](docs/VPET_FULL_INTERACTIONS.md)。** 动作存在跟随延迟和换向误差，不是逐帧精确同步；联动不再每次试转或统一回位；启动需要与设备及夹持方向相符的本机运动参数。语音管家、持久日程和共同记忆尚未实现。

角色和原动画来自 [VPet / 虚拟桌宠模拟器](https://github.com/LorisYounger/VPet)，动画版权归虚拟主播模拟器制作组。素材的独立授权、来源与完整条款随仓库保留，见 [第三方说明](THIRD_PARTY_NOTICES.md)。

## 无硬件预览

需要 Python 3。从仓库根目录运行：

```sh
python3 -m http.server 18902 --bind 127.0.0.1 --directory previews/window-performance
```

打开 <http://127.0.0.1:18902/>，查看开心摇摆和跳绳的交互预览。这个页面不连接或驱动硬件。

安装了完整 Xcode、iOS 18+ 模拟器及 XcodeGen 的 Mac，也可以运行：

```sh
python3 scripts/preview_vpet.py
```

## 真机联动

需要 macOS、Node.js 22+、Python 3、完整 Xcode、XcodeGen、iOS 18+ 的 iPhone 和 DJI OM 6。手机与 Mac 使用同一受信任局域网；当前通信是带配对令牌的本地 WebSocket，没有 TLS。

无试转版本需要本机 `.runtime/om6-motion-profile.json`（或 `OM6_MOTION_PROFILE` 指定路径）。该文件保存已验证的轴向、速度换算、界面方向与设备散列，不随仓库发布；缺失或设备不匹配时仅拒绝运动动作，静止动作仍可使用，不能直接拿其他设备的参数试运行。当前测试设备已从此前认可的开心/跳绳实机记录提取参数。换手机、夹持或云台模式后须重新核验；横屏方向不匹配会拒绝运动。

**外部驱动依赖：** OM6 编译仍使用一个未在本仓库分发的固定上游 checkout。其许可尚待明确，详见 [第三方说明](THIRD_PARTY_NOTICES.md#external-om6-protocol-implementation)。本仓库不发布包含该依赖的编译产物。

```sh
npm ci
# 按 references.tsv 获取固定研究依赖；不覆盖已有 checkout
python3 scripts/fetch-sources.py
# 只做离线协议和状态机检查
./tools/om6/run check
# 查找你自己的 OM6 标识符
./tools/om6/run scan
```

将扫描所得 UUID 保存到 `.runtime/om6-device`，或通过 `OM6_DEVICE` 环境变量提供。此文件不会提交。

在一个终端启动配对/状态服务，首次运行会生成本地令牌：

```sh
ROBOT_HOST=0.0.0.0 npm start
```

在另一个终端启动联动服务：

```sh
./运行桌宠联动.command
```

用自己的 Apple 开发团队、手机 UDID 和 Mac 局域网地址部署：

```sh
xcodegen generate --spec phone/project.yml
python3 phone/deploy.py --device YOUR_IPHONE_UDID --team YOUR_TEAM_ID --url ws://YOUR_MAC_IP:18765/face
```

手机需开启开发者模式并信任开发者；首次本地网络提示请选择允许。联动服务使用同一主机的 **18766** 端口，状态服务使用 **18765**。相机不是动作联动的必要条件。

启动脚本会确认本次手机是否夹稳；自动终端启动须显式提供 `OM6_READY=1`。放稳云台并断开 DJI Mimo，打开「小小窗口」，点空白处选择任一动作或「全部动作依次演示」。长按角色可拖动，松手落地。Mac 也可以执行：

```sh
python3 scripts/pet_performance.py status
python3 scripts/pet_performance.py list
python3 scripts/pet_performance.py happy --wait
python3 scripts/pet_performance.py rope --wait
python3 scripts/pet_performance.py boundary-tour --wait
python3 scripts/pet_performance.py all --wait
python3 scripts/pet_performance.py stop
```

软件包含输入过期、缺回执和失联处理，但无线失联不能保证实体电机立刻停住；实机调试需留出转动空间，并能直接关闭云台。

## 代码分区

| 路径 | 职责 |
| --- | --- |
| `phone/Sources/Pet/PetAnimationPlayer.swift` | 原帧时长、A/B/C 分段与循环 |
| `phone/Sources/Pet/PetScene.swift` | 场景、触摸和动作进度 |
| `phone/Sources/Pet/PetPerformanceLink.swift` | 手机姿态采集与 Wi-Fi 消息 |
| `phone/Resources/VPet/performances.json` | 手机与 Mac 共用的动作、接触锚点、时间线与事件 |
| `brain/performance-director.mjs` | 标定、执行权、反馈跟随、取消和停止确认 |
| `brain/performance.mjs` | HTTP/WebSocket 与真实 BLE 子进程适配 |
| `tools/om6/service/Servo.swift` | 常驻蓝牙、指令回执和独立期限 |
| `tools/assets/` | 原版素材选取、导入与来源校验 |
| `previews/window-performance/` | 不连接硬件的动作预览 |

手机和 Mac 读取同一份声明式动作库，由 `tools/assets/build_performances.py` 按原帧时长生成并校验版本。旧网页保留为开心/跳绳历史预览，不作为本次联动验收入口。

## 验证与记录

```sh
python3 scripts/check-performances.py --build-driver
```

这些自动检查不驱动硬件，也不替代真机验收。

- [实体联动实现与试验边界](docs/VPET_OM6_LIVE.md)
- [动作设计与参考项目](docs/VPET_STAGE2_IMPLEMENTATION.md)
- [产品完整方向](docs/VPET_ROBOT_PLAN.md)
- [原生角色实现](docs/VPET_IMPLEMENTATION.md)
- [Codex 可选事件桥](brain/CODEX.md)

`docs/` 内早期记录按当时版本保留；其中的本地日志、截图、设备信息和签名产物不随仓库上传。当前能力以本 README 和实体联动文档为准。旧「运行实体机器人.command」对应约 30° 固定动作，和当前约 10° 的桌宠联动不同。

## 许可证

WindowPal 自有代码采用 [MIT](LICENSE)。第三方素材和依赖不因放在本项目中而改用 MIT。特别是 VPet 动画须遵守随包保留的原作者条款；请阅读 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

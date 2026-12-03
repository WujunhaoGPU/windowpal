# VPet 第一阶段实现记录

日期：2026-12-03。范围：VPet 资源、原生播放器、全屏窗口与基础互动。完整目标仍见 [产品及技术方案](VPET_ROBOT_PLAN.md)。

## 已确认并落实的画面

用户先确认横屏为主，随后在首次真机预览后进一步明确：整个手机屏幕就是窗口，暂用黑色背景，手机下边缘就是地面，左右边缘就是墙。

当前主界面因此是全屏黑色与角色，没有内嵌房间框、人工地线、常驻标题或按钮栏。轻点角色可摸摸；轻点空白处打开原生互动菜单，可走动、待机、睡觉、思考、开心、攀边、暂停/继续或打开连接设置。菜单关闭后恢复完整画面；暂停期间仍可点击空白处打开菜单。

当前工程仍支持横竖屏，横屏为主要验收方向。舞台覆盖屏幕边缘，菜单控件遵守系统安全区。减少动态效果时取消自主走动和攀爬，保留非位移动作；场景前后台切换不会把离开时间累计成瞬间移动。

## 本轮代码

- `phone/Sources/Pet/`：素材模型、按需加载与缓存、变帧时长播放器、角色场景。
- `phone/Sources/PetWindowView.swift`：全屏舞台、临时互动菜单、配对设置、素材来源说明与生命周期。
- `phone/Sources/RobotConnection.swift`：保留原配对链路，新增 `ROBOT_OFFLINE=1` 独立预览入口；它不连接现有 Brain，也不覆盖已存配对。
- `phone/Resources/VPet/`：116 张原版 PNG，24 个阶段 clip、10 个动作 ID，约 16.72 MB；包含来源索引与授权。
- `tools/assets/`：固定版本获取、精选素材转换、损坏/缺帧/帧序/时长与来源校验。
- `scripts/preview_vpet.py` 与根目录 `预览VPet桌宠.command`：独立构建并打开模拟器，无需启动 Brain 或 OM6。
- `phone/Tests/PetAnimationPlayerTests.swift`、`phone/UITests/RobotFaceUITests.swift`：播放器契约与实际界面交互验证。

原 Ba-Chan 源码退出手机编译目标；原 Mac Brain 和 OM6 Swift 驱动未改动。Mac 外部状态可以持续持有思考或开心，临时摸摸结束后返回该状态，避免既有任务完成动作尚未结束，角色已经回到闲置。

手动动作期间，Mac 状态更新只保留为后续状态，不抢占当前动作；手动睡觉持续到用户选择其他动作。菜单转入设置的整个过程保持场景与相机暂停；离开页面时拆除回调。

## 素材与动作的实际边界

保留原 PNG 字节、画布、帧序和毫秒时长，显式播放 Start/Loop/End。首阶段使用保留目录结构的文件夹资源，尚未打包为编译图集。纹理按需进入 64 MiB 成本预算缓存，不能把 16.72 MB 文件大小视为运行内存。

攀边先走向近侧边缘，用原 `vup.lps` 的左右 LocateLength 定位，播放攀边与有限上移，再释放落回底边。待机统一脚底基准为原画布 0.97；睡眠稳定循环使用 0.962，起卧过渡仍保留 0.97。没有逐帧裁透明边再居中，也没有把原地攀爬姿势当成完整接触路径。

实际截图曾发现攀边准备姿势半身出屏，根因是 A/C 过渡误用了 B 阶段的贴墙位置。已将走路收势与 A/C 定在距墙 0.35 画布宽的站位，B 首尾各约 150ms 接近/离开原手部接触点；屏幕真实边缘仍是墙。左右 A/C 及走路收势的所有原帧在四种屏幕尺寸下投影均留在屏内。B 原画手脚边缘相对接触点约 4% 画布宽的越界保留为素材限制，未内收墙、添框或声称所有像素都无裁切。

内部 `listen` 动作显式复用 idle，未将它作为新语音能力展示。当前没有独立眼球、精确视线、口型、撑墙发力或站稳补绘。相机模块保留，默认关闭；本轮部署与自动化 UI 验证均关闭相机。

## 版本与回滚依据

本地根目录是尚无首次提交的 `main`，未配置远端。本轮没有创建远端、reset、stash 或覆盖他人的工作树。修改前保存了 36 个已有文件及 SHA256：

`.runtime/vpet-baseline-20261203T053913Z/{source.tar.gz,manifest.json}`

VPet 权威远端默认分支 `main` 已成功 fetch 到本轮独有引用，源 SHA 为 `fe7276d66122e8da986fa799244bf1989edab41a`，与方案固定版本一致。提交、树和所选素材对象已取得本地，未下载完整素材库。获取记录见 `tools/assets/upstream-source.json`。

## 验证与部署证据

- 现有 Node 测试：16 项通过。
- 素材导入：12 项测试通过；116 张 PNG 完整解码及来源 hash 校验通过。
- 纯 Swift 播放器：不等帧时长、阶段、循环、取消、长间隔、无效时间输入，以及全部 24 clips / 10 动作通过。
- 所有 Pet 核心针对 iOS 18 目标类型检查通过；模拟器与真机签名构建通过。
- `PetSceneOwnershipTests.swift` 在 iOS 模拟器独立进程运行通过：直接调用真实场景 API，核对手动睡觉跨暂停、断连、重连和人脸存在更新保持，以及手动动作释放后的外部状态接管。此测试不加载纹理，不替代动画视觉验收。
- 全屏黑色版已安装并启动到配对 iPhone 15 Pro，回执为 `.runtime/vpet-fullscreen-device-install.json` 与 `.runtime/vpet-fullscreen-device-launch.json`。
- 已使用 Xcode 的 `devicectl device capture screenshot` 读取真机屏幕并人工查看：全屏纯黑、无内框/地线/常驻操作栏、站立姿势脚底贴下边缘。截图为 `artifacts/vpet-fullscreen-iphone.png`；右侧浮动圆钮属于系统 AssistiveTouch，未修改用户系统设置。
- 真机本次启动设置 `ROBOT_OFFLINE=1`、`ROBOT_TRACKING=0`、`ROBOT_SAVE_PAIRING=0`；不连接 Brain、不拍摄、不写新的配对信息。正常重新打开应用仍可使用此前保存的配对。
- 界面测试、截图和最终图像检查见 [UI 验证记录](validation/VPET_UI_ACCEPTANCE.md)。旧卡片版的测试结果不计为全屏版本通过。
- 全屏版本的六条使用路径分轮通过：第 5 轮睡觉/摸摸，第 7 轮连接设置及暂停/恢复，第 8 轮小屏深色最大辅助字号菜单，第 9 轮修正后的攀边/横竖屏及后台恢复。第 9 轮最终两项 `TEST SUCCEEDED`。小屏后台用例未进入后台阶段，不计为该尺寸下通过。

最后的生命周期修正已重新签名构建、安装并启动；最终日志与回执为 `.runtime/vpet-fullscreen-final-{build.log,install.json,launch.json}`，12 个应用源码/配置文件的 SHA256 快照为 `.runtime/vpet-fullscreen-final-source.json`。旧版真机产物 `.build/phone-device/` 保留，新版使用 `.build/vpet-device-preview/`。安装/启动回执证明部署成功；它们不等于角色逐帧观感、长期功耗或 OM6 联动验收。

可重新运行素材与播放器验证：

```sh
python3 tools/assets/import_vpet.py --check
python3 -m unittest discover -s tools/assets -p 'test_*.py' -v
swiftc phone/Sources/Pet/PetModels.swift phone/Sources/Pet/PetAnimationPlayer.swift phone/Tests/PetAnimationPlayerTests.swift -o .build/vpet-player-tests
.build/vpet-player-tests phone/Resources/VPet/manifest.json
npm test
```

## 后续阶段

本轮没有声称完成语音管家、持久日程、共同记忆、主动邀请、真正眼神追踪或“发力带动 OM6”的新演出编排。下一段工作将围绕已确认的全屏边缘关系，完成一段角色与身体的表演；语音、日程与通知按方案继续推进。性格/音色、语音入口和模型数据路径仍在具体接入前讨论。

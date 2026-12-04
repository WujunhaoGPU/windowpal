# OM6 状态采集与实测

2026-12-04：用户要求先完整实现云台数据接入，完成后通知实测。本轮不播放动作、不自动开启蓝牙采集；角色主动平衡和热降频规则不在本轮伪装为已实现。

## 实测入口

设备冷却后开机，双击仓库根目录 `采集云台数据.command`。默认采集 60 秒，按 Ctrl-C 可提前结束。也可运行 `node brain/telemetry-observer.mjs 120`，范围 10–600 秒。

这个入口使用真实 Servo 的 `--observe` 模式：只查询、接收通知、读取 RSSI，不发送速度、回中、标定、模式切换或电机休眠/唤醒；stdin 的运动命令也被拒绝。它与原联动共享独占锁，不能同时占用蓝牙。若提示占用，在原联动终端退出后再运行。正常演出服务也已接入遥测，但本轮没有重启它连接硬件。

第一次采集先静置约 15 秒，再用 OM6 自带摇杆小幅改变朝向、回中，核对位置字段的方向、量纲和变化。无需让角色演出。手机不必打开 WindowPal；无需重装 iPhone App。

报告保存在忽略目录 `.runtime/telemetry/<本次时间>/`：

- `packets.ndjson`：事件、查询和带协议头字段的原始 payload，便于核实解析。
- `status.json`：采集中每两秒更新的状态快照。
- `report.json`：结束时汇总，包含最近 256 条回包、各类包总数、查询结果和字段来源。结束后连接标记为断开，历史值带过期标记。

原联动服务启动新版后：`python3 scripts/pet_performance.py telemetry` 查询同一采集器；认证 API 为 `GET /telemetry`；本机验收服务为 `GET /api/telemetry`。不另开第二个云台执行器。

## 已接入的查询与能力边界

| 数据 | 实现 | 当前证据级别 |
| --- | --- | --- |
| 三轴位置 | DUML 04/02，严格匹配序号/方向/命令；仅将 6 字节响应按上游 yaw/roll/pitch 解码 | candidate，待 OM6 实测；不会用于控制 |
| 温度 | DUML 04/45 查询、原包和响应状态 | 未确认温度字段及单位；value 为 null，不把 ACK 解释成 0℃ |
| 异常状态 | DUML 04/27 查询及原包 | 位定义未确认，不声称过热或无故障 |
| 电量 | 可选标准 GATT 180F/2A19；DUML 05/06 备用查询 | 标准服务读数为 measured；单字节 DUML 读数仅 candidate；标准读数优先 |
| 摇杆与手柄 | DUML 04/57、04/36 查询及通知捕获 | 原始字段待实测对照，不直接触发行为 |
| 云台类型 | DUML 04/1C | 原始响应待核实 |
| RSSI | CoreBluetooth readRSSI | 实际读数（若成功），有时间与过期状态 |
| 位置推送、云台电量推送、标定状态 | 被动记录 04/05、04/33、04/30 | 保留原始包，不套用其他机型布局 |
| 电机电流、负载、限位余量、模式、电机使能、过载 | 统一字段接口 | unknown；没有可靠 OM6 定义就不填数值 |

字段区分 unknown、unparsed、candidate、measured，并附来源、更新时间、ageMs、stale。这里 measured 说明标准接口读数，不代表已经在当前设备成功读到；实际是否支持要看本次实测回包。温度、电池温度、电机温度不能互相替代。自动热保护明确为 unavailable，尚未接上可信温度或保护标志。

## 调度与隔离

只查询固定白名单，不扫描命令空间。查询为空 payload 的单包 13 字节；同一时间只有一个待响应查询，最多每 500ms 一次。位置成功后约每秒查询，温度/异常约每 5 秒，电量每 10 秒；超时按 10–120 秒退避。查询只在无演出 lease、速度已停且运动 ACK 已确认时发送；演出期间只被动接收。查询不占用运动 sequence/ACK 状态，迟到回包不会确认运动停止。所有包先由现有解析器验证 CRC。

只读入口不向蓝牙发送停止命令，因为它没有开启运动。退出采集也不关闭云台自身电机；不动不等于断电散热。若轴仍明显发热，应结束测试并关机冷却。

## 来源与未采用的假设

- 固定协议依赖：sameeeeeeep/dji-gimbal-mac-control `0520bc40523e476585a633fb313ee1a35ed36a77`，位置请求和六字节解析参考其 GimbalService/GimbalCommand。
- [o-gs DUML 云台解析器](https://github.com/o-gs/dji-firmware-tools/blob/master/comm_dissector/wireshark/dji-dumlv1-gimbal.lua)列出 04/45 Get Temp、04/27 Abnormal 等，但温度格式和支持型号仍 UNKNOWN；本实现只使用查询定义，不捏造解析器。
- Pocket 3、Mavic 等资料中的温度偏移与状态位不可直接套用 OM6。另一个 OM SE 文档的帧头偏移与本机已验证格式不一致，未采用其编码器/电流解释。
- 未复制或分发外部协议源码，原授权边界保持不变。

## 验证记录

本轮远端 main 成功 fetch 至 `refs/codex/baselines/telemetry-20261204-01a23b38`，SHA `81d9075cdb078324f9d968ab5e3aca6c597427b4`；在本任务原有未提交实现上续接，保留其他会话文件。

38 项 Node 测试通过，涵盖认证接口、字段来源/优先级、ACK 与温度区分、候选位置、失联/过期和有界原包记录。Swift 调度测试通过：序号/命令匹配、超时退避、速率限制、只读白名单。真实 Servo 编译签名通过，检查未打开蓝牙。JavaScript、shell 语法和 git diff --check 通过。

待实测：查询是否在本台 OM6 获得有效响应；姿态顺序、单位和坐标基准；手动控制相关字节；温度响应是否存在及具体含义。软件链路可测试，不等于所有字段已读取成功。

## 2026-12-04 手动实测后的解码

续接基线：`refs/codex/baselines/telemetry-decode-20261204`，成功 fetch，仍为 `81d9075cdb078324f9d968ab5e3aca6c597427b4`。保留本会话既有 WIP。本阶段只离线重放，未连接或驱动硬件。

两分钟手动左、右、上、下及回中采集中，收到 121 个 49 字节姿态包、240 个 40 字节电池包、1199 个异常状态包。新解码仅接受实际观察到的发送地址、flags 与精确长度，不将查询 ACK 当成数值。

- `stick`：发送端 7/index1 的 04/57 前两项 int16 对应水平和垂直摇杆，范围本次为 ±660；四段操作与用户顺序一致，observed。单位保留原始量，不宣称角速度。
- `gimbalEuler`：04/05 开头三项按旧协议 pitch/roll/yaw 解码，candidate。yaw/pitch 随手动操作变化；roll 本轮始终为零，尚不能当屏幕倾斜。
- `gimbalQuaternion`：04/05 offset24 的四个 float32 在全部姿态样本中模长约为1；分量顺序与参考系未确认，不强行换成屏幕角度。
- `gimbalProtection`：04/27 的锁定、保护、限位等位作为 candidate 独立输出。未通过制造过热或堵转验证；全零保护位不等于设备不热。
- `batteryRawPercent`、`batteryVoltage`、`batteryCellVoltages`、`batteryTemperature`：05/06 的旧电池布局与实测结构吻合。本轮原始百分比74，整包电压8.236–8.257V，两节电压合理，温度原值3001按0.1K换算约26.95℃。全部 candidate，仍需参考读数核验。旧 Osmo 软件还对百分比作过修正，故不直接替代标准 battery 字段。电池电流/容量槽为零，不作为真实零值输出。
- `gimbalTypeCode`：实际代码86，仅保留代码不推定产品名称。
- `screenTilt`：新增手机重力向量和 UI 横屏方向上报，在 Mac 直接计算相对重力的屏幕倾斜，独立于每次演出归零与 BLE 状态。正值表示屏幕右侧向下；500ms无更新或手机断开即过期，手机近乎平放时为不可观测。需要新版 iPhone App；方向映射尚待实体核验，当前不驱动角色或电机。

电机温度 `temperature` 仍为 null，04/45 没有有效回复。电池温度绝不能替代轴温；自动热保护仍 unavailable，不以候选字段作控制决策。

协议依据（只参考格式，不复制外部源码）：
- [电池原始字段定义](https://github.com/district-michael/fpv_live/blob/master/src/main/java/dji/midware/data/model/P3/DataCenterGetPushBatteryCommon.java)：0偏移百分比、1电压、16起电芯电压、32温度。
- [电池温标换算与旧 Osmo 百分比修正](https://github.com/district-michael/fpv_live/blob/master/src/main/java/dji/sdksharedlib/hardware/abstractions/battery/BatteryAbstraction.java)。这份旧 SDK 代码不代表 OM6 官方接口承诺。
- [姿态字段](https://github.com/district-michael/fpv_live/blob/master/src/main/java/dji/midware/data/model/P3/DataGimbalGetPushParams.java)、[保护位定义](https://github.com/district-michael/fpv_live/blob/master/src/main/java/dji/midware/data/model/P3/DataGimbalGetPushAbnormalStatus.java)。
- [Apple UI 横屏方向](https://developer.apple.com/documentation/uikit/uiinterfaceorientation/landscapeleft)。不能混用 UIDeviceOrientation 的同名方向。

复算：`node scripts/replay-telemetry.mjs <packets.ndjson> <decoded-report.json>`。保留 private 原始日志，不上传设备信息。测试使用无设备标识的短 payload 样本，验证温度来源隔离、错误长度/地址拒绝、四元数有限数与模长、手机断联和时效。

本次新增后验证：42 项 Node 测试通过（含认证接口中的手机倾斜上报）、iPhone 真机目标 `CODE_SIGNING_ALLOWED=NO` 构建通过、`git diff --check` 通过。未指定签名团队的初次签名构建失败，因此新版尚未安装；不计为手机实测通过。

## 2026-12-04 新版安装与倾斜实测

使用本机既有签名配置完成签名构建、安装、启动，三项均成功。手机只读接收器与 OM6 `--observe` 同时采集；动作请求被拒绝，没有发送速度、标定、回中命令。用户完成右侧低→左侧低→水平后，已关闭两个采集进程。

本次界面方向 landscapeRight：手机倾斜正负号与用户指定顺序一致；右低峰值约+20.25°、左低约−10.30°，恢复水平约+1.2°。只验证本次方向与夹持，另一横屏方向尚未实体测试。此读数相对重力，不是软件自动归零后的角度。

OM6 49字节包里的四元数同步变化：手机约+18.89°时，相对初始四元数的旋转幅度约18.00°；手机约−9.60°时，旋转幅度约9.78°。这里四元数比较是无符号三维旋转幅度，并非已解出带方向的屏幕roll。两端按Mac接收时间最近邻匹配，偏差约11–32ms，不作为链路延迟测量。旧布局的roll在整个倾斜过程中仍为0，不能用于屏幕平衡控制。

本轮电池候选温度约25.95℃，尚无外部温度参考；电机轴温仍未知，保护位未进行故障注入验证。原始日志与 `tilt-validation.json` 留在忽略目录 `.runtime/telemetry/2026-12-04T09-42-04.018Z/`。不能将本次倾斜通过扩大为热保护验收通过。

## 四元数坐标与方向实现（继续实测前）

已增加 `brain/om6-attitude.mjs`，采用 Hamilton `w,x,y,z` 与 ZYX 欧拉角约定。输出 `gimbalAttitude` 的 roll/pitch/yaw、重力方向和奇异位标志，完全来自 OM6 的 04/05 offset24 回包，不读取手机角度。该坐标定义是用本机实测确定的可操作映射，不声称厂商未公开的原生世界参考系已被唯一证明，也不把 yaw 当地理北向。

三组记录的约束：
- 手动左摇杆：yaw 约66→43度；向右：约43→70度。
- 手动上摇杆：pitch 约−4→22度；向下：约22→−5度。
- 屏幕倾斜：当前夹持的水平 roll 在±180度附近。明确指定安装偏移180度后，右低样本约+17.88度（手机+18.89），左低样本约−9.90度（手机−9.60）。这是OM6独立解算的有符号角度，不是手机角度回填。

`gimbalScreenTilt` 仅在调用方显式提供 `screenRollOffsetDeg` 时生成；只读CLI可用 `OM6_SCREEN_ROLL_OFFSET_DEG=180 node brain/telemetry-observer.mjs 300`。这个偏移描述此次夹持的坐标关系，不会发送回中、设置机械零点或每次动作重新归零。换夹持/横竖屏后必须重新核验，默认不推断。正式服务工厂接受 `telemetryMounting` 参数；尚未默认将此角度接管运动控制。

单轴重力观测无法唯一确定所有坐标约定：枚举显示部分分量重排/世界轴变换可以得到等价结果。采用wxyz是与DJI公开Hamilton约定一致且能同时解释三种实测轴方向的工程约定；需新一轮改变朝向后的组合动作作为独立验证。旧手动记录roll约−90度，当前记录水平roll约±180度，因此不能把固定180度偏移宣称适用所有安装。

参考项目及边界：
- [alkersan/om-research](https://github.com/alkersan/om-research)：OM系列BLE逆向研究，未找到已验证OM6四元数屏幕坐标的现成实现。
- [sameeeeeeep/dji-gimbal-mac-control](https://github.com/sameeeeeeep/dji-gimbal-mac-control)：当前控制依赖；读取的源码中未找到四元数解码。
- [DJI Payload SDK四元数说明](https://github.com/dji-sdk/Payload-SDK/blob/master/psdk_lib/include/dji_fc_subscription.h)：明确Hamilton wxyz，但其飞行器FRD/NED不能直接当作OM6坐标证明。
- [SciPy Rotation](https://docs.scipy.org/doc/scipy/reference/generated/scipy.spatial.transform.Rotation.from_quat.html)：成熟的旋转约定和数学参考；本实现独立写出标准数学公式，没有引入外部协议源码。

46项Node测试通过，包含已采集的匿名四元数样本、三个轴方向、q与−q等价、±180度环绕、非法模长/NaN、欧拉角奇异位、无安装信息不输出屏幕角度、BLE断联过期。原始数据拟合属于开发验证，不能代替新的独立实体复验。

### 换朝向独立复验：09:57 UTC采集

用户按步骤完成操作。OM6 yaw从约66.5度变至44.1度后，屏幕右低的OM6独立角度约+17.50度（手机+18.07），左低约−17.08度（手机−16.77）；恢复水平OM6约+0.65度。俯仰从约−3度上升至+10度，再下降至−10度，倾斜角保持约+0.64度，说明本次俯仰未被误判为左右倾斜。70组按Mac接收时间配对的样本留存在忽略目录 `2026-12-04T09-57-01.524Z/direction-validation-pairs.json`；接收时刻配对并非传感器同步或延迟测量。

**左右朝向标签尚有矛盾**：请求用户第一步向右，但回包horizontal为负、yaw减少，与上一轮规定的左向负一致。可能是操作/观察视角差异，尚未得到用户澄清。因此确认了数值变化与摇杆符号关联，但不宣布用户视角下的左右标签最终验收。右低/左低的屏幕倾斜正负方向及上/下俯仰趋势在此轮得到独立复验；不扩展为所有夹持/横竖屏或绝对航向验证。

两路只读采集已正常停止，没有下发运动或回中命令。温度边界保持不变。

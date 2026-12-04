# Progress

- Baseline fixed; current files inspected; selected plan initialized.
- All 12 groups pending complete implementation and tests; no hardware run.

- Imported 546 pinned PNGs / 79 clips / 29 asset IDs. FLA/FLB and FRA/FRB end sequences explicitly ordered; bytes and timings preserved.
- Generated performances.json: 25 scripts, 12 groups + boundary tour; single definition for frame stages, contacts, event timing, roll/pitch targets.
- Implemented director, latest-pose feedback, stationary leases, generation/sequence gates, stop ACK, calibration, bounded recovery, suite queue. Added six state-machine tests (pass), no physical hardware used.
- Added native performance rendering, boundary effects, head/body touches, lift/drag/drop, complete menu. First simulator build succeeded. UI checks pending.
- New unrelated untracked docs/CODEX_COMPANION_PLAN_2026-12-04.md appeared during work; not authored or modified by this task.
- Clean art confirmed cloth wiping glass, not broom. User confirmed “沿用原动作，改为擦玻璃”; integration now matches the approved wording.

- Signed generic iPhone build and actual BLE driver build passed; no motor connection opened. First UI run: 5 passed, 2 failed (menu scroll overshoot; paused touch guard). Fix and repeat targeted cases.

- User confirmed clean = wipe glass. Corrected native contact positions after screenshots: inward fall landing, proper clean/squat/pool support, full side hiding.
- Final offline verification: 27 Node, 13 asset tests; 79 clips/29 asset entries; 8475 Swift/JS samples; actual Servo compiled without BLE. Signed iOS build and simulator build succeeded.
- Native UI: full final run 6/7 passed, rotation frame was read during transition. Wait for stable full-screen bounds; targeted rotation + head/body region checks both passed. Combined 8 unique tests passed, not claiming the earlier failed suite was clean.
- Saved iPhone target unavailable, no installation or hardware run. Existing port 18766 old service remains faulted and was not restarted.
- Delivery fetch 2026-12-03T16:47:33Z: refs/codex/baselines/full-interactions-delivery-20261204-01a23b38 still 81d9075cdb078324f9d968ab5e3aca6c597427b4.

- Final delivery checks: 30 Node tests pass; unchanged asset/Swift contracts remain 13 tests / 8475 samples. 10 unique native UI tests have passing records, including a full 22-action native run and a 25-second held drag followed by release. Final 3 gesture tests pass on the last phone changes.
- Signed final iPhone bundle verified, with 546 PNGs and byte-identical shared catalog; codesign strict verification and git diff --check pass. Code/assets difference snapshot: 556bb09d08f31b1c4cae340da6e7443353d70db363f14e8d9d0aa4434e781361. No commit/push, no physical run.
- Delivered scope checklist and exact installation/test procedures in docs/VPET_FULL_INTERACTIONS.md. Hardware acceptance remains separate; original saved phone target was unavailable.

## Physical test session (2026-12-04 afternoon)
- User explicitly confirmed current horizontal mounting, clear gimbal area and Mimo disconnected. Saved iPhone connected; exact signed delivery snapshot installed and launched with autonomy/camera disabled for controlled tests.
- Latest remote fetched to refs/codex/baselines/live-iphone-test-20261204-01a23b38: same 81d9075cdb078324f9d968ab5e3aca6c597427b4. No code changes this session.
- User disabled portrait lock; actual screenshot now landscape. Temporary instrumented wrapper runs the unchanged production director and real Servo, logging raw Core Motion measurements. Only test-owned services started; previous old services were no longer running.
- Water/bubbles static, walk-left, squat, head/body reactions completed with confirmed stop. Actual user drag/drop events also observed. Happy/rope/music executed but fast tracking is not accepted: Happy peak +12.61/-11.94 vs target +10.4/-9.42, RMS 3.21°, max 7.05°. Rope peak pitch 4.19° vs target3°, RMS0.93°; music RMS2.07°. Continue remaining coverage; do not call this perfect synchronization.
- Device screenshot works; CoreDevice screen recording capability is unsupported on this device. Use screenshots + raw pose records; no successful real-device video claimed.

- Full physical all-suite completed all 22 catalog actions in order, idle with confirmed stop. Boundary-tour and user drag/drop also completed. User reports overall effect good, but preparation calibration is visually unrelated.
- User requested right-side web acceptance/tuning panel; explicitly chose to retain current calibration workflow. Added local-only dashboard 18767, original PNG preview, all 23 visible scripts, per-action amplitude 0–100% and timing ±200ms. Parameters freeze per lease; save does not move hardware.
- 34 Node tests passed. Replaced only task-owned idle service after confirmed stop; production director/real Servo now serve dashboard. Phone disconnected during build. Browser QA found an empty-run stop-receipt null guard issue, fixed before delivery.

## Telemetry implementation 2026-12-04
- User prioritized device telemetry before further character behavior. Added read-only whitelist poller, raw packet capture, correlated response decoding, field provenance/freshness, optional GATT battery, RSSI, authenticated API and finite observer-only CLI. Temperature payload format remains unknown; no fake thermal protection.
- 38 Node tests, pure Swift poller tests, signed Servo build, syntax and diff checks passed without opening BLE. No iPhone changes. Current old service lost phone/BLE and its child exited; stopped only that task-owned disconnected server. Await user hardware test via 采集云台数据.command.

### 2026-12-04 遥测解码续接
- 用户授权尽量接入现有数据，优先倾斜与温度；本轮仅离线分析，无 BLE 连接/运动。
- 新增 om6-push-decoder：实测地址/长度限定的摇杆、候选姿态/四元数、候选电池电压/电芯/温度、候选保护位、原始型号代码；均与控制链隔离。
- 手机新增 gravity + interfaceOrientation；Mac 在导演接受有效样本后计算独立 screenTilt，手机失联/500ms过期/近平放不可观测。
- 两分钟实测日志离线回放输出 decoded-report.json；温度26.95℃是电池候选值，电机温度仍未知；不启用假热保护。
- 42 Node测试通过；iPhone真机目标无签名构建通过。初次签名构建因未指定development team失败，未安装新版，未冒充实机验证。git diff --check通过。
- 后续实体测试需安装新版：屏幕左右倾斜方向、手机CoreMotion与OM6姿态对照；电池百分比对照Mimo，若无温度参考不提升温度可信等级。无需制造过热/堵转。

### 新版实体遥测验收
- 签名构建/安装/启动成功，用户完成右低→左低→水平；landscapeRight读数符号一致，峰值+20.25/-10.30度，恢复约+1.2度。
- OM6四元数旋转幅度与手机倾斜变化一致；旧Euler roll恒0不能作屏幕倾斜。其他横屏方向/四元数坐标顺序/电机温度仍待验证。
- 两个只读采集进程已SIGTERM正常关闭，未驱动云台。结果记录docs/OM6_TELEMETRY.md及忽略目录tilt-validation.json。

### 四元数方向独立复验
- 新朝向yaw约44度下，OM6自身倾斜+17.50/-17.08度与手机+18.07/-16.77对应；pitch上/下约-3→+10→-10，roll不被俯仰污染。
- 第一项请求向右但实际摇杆负向、yaw减少，用户视角的yaw左右标签待澄清，不掩盖矛盾；其余方向在本次夹持下得到复验。
- 两路只读采集均已关闭；结果存忽略目录direction-validation-summary/pairs.json。

### 无试转/无统一回位交付
- 保持动作JSON和素材不变，删除导演calibrating/settling/returning运动阶段，记录当前软件起点，完成/取消/抢占停止并等待ACK。
- 使用既有happy/rope认可实测参数；设备哈希、界面方向核验，无配置保留静止动作。
- 最终51 Node测试、完整素材/Swift契约/执行器构建通过；签名构建、安装、启动均成功。未开启实体演出。
- 独立审查01a24091-ecb1-7363-b6ef-fe356824ae15两轮，NR-01修复，最终no_actionable_findings；最终快照f17c88c689c359a58826861e11145a4d6b13285acd04b0c732592e6e1ec23f51，审查结果已记录.runtime/no-recenter-review/result.json。

### 8度走路和调皮右侧探头
- 仅5项动作改变：普通/快走左右及hide-right；screenBalance目标±8，右探头10后缩回8；以屏幕重力和实际初始姿态平滑过渡，重复动作不累加。
- 跨结束的预测保留非零末值；软件制动边界10.8，不承诺实体无超调。happy/rope等其余动作对象及PNG未改变。
- 55 Node测试、完整离线检查、签名构建/安装/启动通过；独立审查01a240e7-ed87-7940-9954-83561ee95962两轮R1已修复，no_actionable_findings，快照6d2e925472c8dccfcbfd80c165551f0f8c1ca2231acde8ca53bb96ed09e6dafa。
- 旧服务idle时关闭，新幅度未驱动，待用户实测。

### 当前位置衔接修复
- 右走后右探头3.375秒原地走路根因已定位：固定时间线无条件重复接近。13个入口增加共享approach元数据，手机实际二维位置选入口，Mac冻结并校验同一入口。
- 左右躲藏、走/快走、墙/顶部/下落覆盖；boundary-tour内部重复左走删除。顶部方向与入口侧相反，按真实anchor判断。
- 57 Node、13素材、79clips、8340 Swift/JS契约、真实PetScene模拟器衔接、Servo和签名iPhone构建通过。已确认旧18766服务idle并停止；尚未执行本轮实体演出。
- 独立审查会话01a2410e-42d7-7d93-8275-1886e131bcdc正在审查；安装待审查完成。

本轮交付：独立审查1轮no_actionable_findings，会话`01a2410e-42d7-7d93-8275-1886e131bcdc`，最终快照清单SHA256 `93d299b5454a445df92ab376f095c39910b9f6a3311e8589879b1a483c1c9366`。签名应用内catalog与源码一致，devicectl安装/启动均exit 0。旧联动服务idle时关闭，本轮未自动驱动云台，等待用户复测“左走→右走→右侧躲藏探头”和“左走→左侧躲藏探头”。

本轮最终：独立审查1轮no_actionable_findings，会话`01a2413a-091c-7f33-b2d7-266dc49aefd3`，快照清单SHA256 `fdd14f26306afc0157a192a7334ca72b772593947f578341dcf9bc3b14086860`。新版已安装/启动，手机与Mac目录一致；按用户授权实体演示右爬墙落地→回中央→左爬墙落地→回中央，全部完成并确认停止，结束屏幕倾斜依次约+6.75°、−0.03°、−6.75°、−0.01°。这些读数证明本轮位置负重和恢复中央发生，视觉自然度仍以用户观察为准；不代表任意夹持/持续运行均已验收。日志.runtime/landing-balance-live-results.ndjson。

速度调整最终交付：同一独立审查会话01a2413a-091c-7f33-b2d7-266dc49aefd3第2轮no_actionable_findings；已安装并实体演示右爬墙落地→回中央→左爬墙落地→回中央，均completed且stopConfirmed。结束倾斜约+6.75/−0.01/−6.74/+0.02度。目标加载250ms，实体快慢感受待用户评价，未用结束角度宣称实际250ms到位。证据.runtime/landing-speed-live-results.ndjson。

泡泡修复复审2轮：BUBBLE-01（高alpha重叠泡泡绕过保护）已增加最外6源像素无条件归零修复，最终no_actionable_findings，审查会话01a24171-4f41-7580-aac9-0289fd87773e。已安装启动；擦玻璃/玩水正常完成，泡泡首次phone did not start animation超时且确认停止，随后补播正常完成。不能确定首次超时原因，不宣称首次加载验收通过；保留审查会话供后续核查。实际日志.runtime/effect-boundary/live-results.ndjson和bubbles-retry.log。视觉软化已在原生截图复验loop7/15/23及12。

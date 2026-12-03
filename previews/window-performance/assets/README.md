# VPet 窗口表演预览素材

本目录仅供独立预览使用，未修改手机 App 的资源、选择清单或 OM6 驱动。

来源为 [LorisYounger/VPet](https://github.com/LorisYounger/VPet)，固定提交 `fe7276d66122e8da986fa799244bf1989edab41a`。保持原始 PNG 字节、1000×1000 画布、帧序、文件名中的逐帧时长及 A/B/C 阶段。没有重绘、裁图、补帧或给原始动画重新定速。

## 内容与接口

- `manifest.json`：沿用当前手机播放器的 `clips` / `frames` 结构；`texture` 相对本目录。
- `source-index.json`：每个 PNG 的上游路径、Git blob SHA1、文件 SHA256 与字节数。
- `cues.json`：人工查看原帧后标注的起跳、落地、站稳与开心摆动节点，时间相对各自 clip 起点。
- `acquisition.json`：固定版本与按需取得记录；上游工作树和 HEAD 保持不变。
- `licenses/`：原 README 动画授权和 Apache-2.0 代码许可原文；两种许可不能混用。

| 动作 | 原目录 | 原阶段时长 |
|---|---|---|
| 开心摆动 | `Default/Happy/1` | single：13 帧，1875ms |
| 正常情绪跳绳 | `WORK/RopeSkipping/Nomal/A`、`B/1`、`C` | A：6 帧 / 750ms；B：12 帧 / 1500ms；C：6 帧 / 750ms |

共 37 个 PNG 文件，6,292,885 字节。开心序列由已校验的手机资源原样拷贝；跳绳只取得选中的 A、B/1、C。Git 的按 blob 批量获取受 `blob:none` 过滤失败后，使用固定提交的 raw 文件 URL，逐个对照已在本地的 Git tree blob SHA1；未下载完整仓库，也未改 sparse checkout。

## 跳绳节拍依据

已直接查看 B/1 全部 12 张原帧及 A/C 关键原帧。循环不是每 500ms 机械重复同一姿势：

- B1、B5、B11 是明确离地的帧，对应 125、625、1375ms。
- B3、B8 是落地屈膝帧，对应 375、1000ms。
- 下一轮 B0 接在上一轮 B11 空中姿势后，属于落地；首次 A→B0 已站着，不触发落地。因此 0ms 事件带 `repeatOnly: true`。
- B4、B10 是脚尖伸直的起跳准备，不重复算落地。
- C3 是最后一次落地，C5 为站稳。C 的原画内容是绊绳失误后恢复，并非正常收绳。

每帧原时长为 125ms，因此这些是动画帧级人工标记，不能当作已测的真实冲击时刻。使用 n 次 B 时，完整 A+nB+C 时长为 `1500+1500n` ms；按上述边界共有 `3n` 次落地。三次循环是 6 秒 / 9 次落地，七次循环是 12 秒 / 21 次落地。硬件是否能逐次响应，需要另行校准，不在此素材记录中宣称通过。

建议整个动作保留 `sourceBaselineY=970`，与当前角色站立基准一致，不按每一帧脚底重新对齐。原画落地姿势有数个源像素的高度变化；仅用 alpha 最低点会把扫过脚下的绳子误当成脚底。黑色绳线在纯黑背景上对比度有限，本目录保留原图，未擅自改变背景或描边。

## 重建和校验

在项目根目录执行：

```sh
python3 previews/window-performance/assets/build_assets.py --fetch
```

脚本只使用已选提交，校验上游 HEAD、远端和干净工作树；取得所选缺失 PNG，检查 Git blob 哈希并完整解码，再生成本目录。`cues.json` 是人工标注，不由自动获取覆盖。授权说明见 `licenses/VPet-UPSTREAM-README.md` 的动画版权章节；代码 Apache-2.0 不替代动画授权。

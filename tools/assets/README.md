# VPet 精选素材导入

本工具将固定 Git 快照中的原版 PNG 复制为 iPhone 资源，生成播放器索引，不重新采样图片、不裁透明边、不丢帧、不改变毫秒时长。首包为 116 张 PNG；当前完整互动包共 546 张 1000×1000 PNG、29 个资产入口、79 个分段；其中 listen 为显式别名。这里尚未生成 Xcode 编译图集：首阶段使用文件夹资源方便核验，后续可在同一 manifest 契约下增加图集构建。

## 重现与校验

从项目根目录运行。转换和测试只需要 Python 3 标准库及 Git；Pillow 仅用于额外的完整解码检查。

```sh
python3 tools/assets/fetch_vpet.py
python3 tools/assets/import_vpet.py --ref <fetch_vpet输出的完整SHA>
python3 tools/assets/import_vpet.py --check
python3 -m unittest discover -s tools/assets -p 'test_*.py' -v
```

获取脚本先查询权威远端 HEAD 的实际默认分支，随后 fetch 到带时间与随机后缀的本次独有引用，记录完整 SHA、核验时间和方案 SHA 对照。它使用 `blob:none` 部分获取与非 cone 稀疏检出，仅取得所选动画、元数据和许可；不会下载完整素材库。`upstream-source.json` 是本次获取记录。已有 upstream 仓库的远端不匹配或工作树存在改动时停止，不覆盖本地工作。

`import_vpet.py` 默认固定方案 SHA `fe7276d66122e8da986fa799244bf1989edab41a`，不会自行跟随移动的 main。引入未来提交时先显式传 SHA、查看与计划的差异，并更新实物素材回归测试的固定数量和已知时长。转换器核对每个源文件的 Git blob SHA；遇到源文件被修改、缺帧、重复帧、零时长或未经审查的 `info.lps` 覆盖时失败，不猜测。

## 播放器契约

资源根是 `phone/Resources/VPet/`；Xcode 必须保留 **VPet 文件夹层级**，不能把全部 `0000.png` 平铺。manifest 中 `texture` 相对这个根，例如 `textures/idle/single/0000.png`。

- `schemaVersion: 1`，`character: "vup"`，`source` 记录仓库、完整提交和许可路径。
- `clips` 是数组。同一 `id` 可有多个不同 `phase`；播放时按 `(id, phase)` 唯一识别，不能按 id 覆盖其他分段。
- phase 为 `start / loop / end / single`；B 段的 `loop=true`。没有 A/B/C 的待机原序列保留为 `single` 并允许循环。
- 每帧 `texture: String`、`durationMs: Int`、`sourceSize: [width,height]`、`trimOffset: [x,y]`；当前 offset 均为 `[0,0]`。还有源帧编号和 SHA256 可供验收。
- `sourceSize` 当前是 1000×1000 像素；`coordinateSystem.logicalSize` 是原程序的 500×500 逻辑坐标。头／身体触摸区来自随包保存的 `source/vup.lps`，不要混淆两套单位。
- 场景接触锚点位于同目录 `performances.json` 的 `anchors`，以屏幕比例和源像素坐标表示。墙、顶、隐藏和提起参考原版 vup.lps，并经过原图检查；不按每帧 alpha 边界重新居中。

| ID | 原动作 | 分段 | 循环段时长 |
| --- | --- | --- | --- |
| idle | Default/Nomal/1 | single | 1500 ms |
| walk-left | MOVE/walk.left，Nomal | start / loop / end | 750 ms |
| walk-right | MOVE/walk.right，Nomal | start / loop / end | 750 ms |
| pat | Touch_Head，Nomal | start / loop / end | 1500 ms |
| think | Think/Nomal（首个 B 变体） | start / loop / end | 1125 ms |
| sleep | Sleep，Nomal | start / loop / end | 750 ms |
| happy | Default/Happy/1 | single | 1875 ms |
| listen | 显式复用 idle | single | 1500 ms |
| climb-left | MOVE/climb.left，Nomal | start / loop / end | 1000 ms |
| climb-right | MOVE/climb.right，Nomal | start / loop / end | 1000 ms |
| rope-skipping | RopeSkipping | start / loop / end | 1500 ms |

`listen` 标记 `availability: "fallback"` 和 `aliasOf: "idle"`，共享 idle 的 PNG。它没有新增聆听姿势、眼神跟随或口型，后续美术不能因为动作 ID 已存在而跳过验收。新增互动使用原图组合，未伪造专门聆听或独立眼神姿态。

## 来源、授权和验证

`source-index.json` 为每个输出 PNG 保存原路径、Git blob SHA、SHA256 和字节数。原图字节直接保留，因此输出 hash 与源 blob 可一一核对。测试覆盖编号排序与变帧时长、缺帧／重复帧、路径越界、源文件变更、输出损坏、A/B/C 保留和 listen 不重复打包。

素材属于 **虚拟主播模拟器制作组 / VPet**，仓库：<https://github.com/LorisYounger/VPet>。代码为 Apache-2.0，但原版动画另按 upstream README 的授权条款。原版非商用使用需注明来源并链接项目；分发需保留完整授权信息，不可对动画文件分发收费。商用另有首次明显展示、可访问来源页、联系作者等条件。第三方 Workshop 素材不在本包中。随包保留完整 upstream README 与代码 LICENSE；应用的素材来源页仍须展示来源和链接。

不应把 16.72 MB 文件大小误当作运行时内存。116 张完整 RGBA 1000×1000 图像全部解码约 464 MB（约 443 MiB），尚未计入纹理和对象开销。只保留当前动作和少量邻接动作的纹理；首轮以原分辨率检查清晰度后再决定是否缩放或打图集。当前未做真机内存与能耗结论。

## 完整互动包

新增资产包括顶部攀爬与下落（左右）、快走（左右）、侧边 Main/Rise（左右）、Squat、WorkClean、PlayWater、Bubbles、Touch_Body、Raised_Static/Dynamic 和 Music。准确的心情、变体和原目录见 `selection.json`；每个输出的原路径、毫秒时长和哈希见 `source-index.json`。完整动作组合与上机方法见 [逐项验收表](../../docs/VPET_FULL_INTERACTIONS.md)。

下落 C 包含 FLA→FLB 或 FRA→FRB 两套从零编号的序列，`frameGroups` 明确分组顺序；组内仍校验连续编号和时长，不能将两组按帧号混排。

```sh
python3 tools/assets/build_performances.py
python3 scripts/check-performances.py
```

生成器读取真实分段时长，再生成 25 个演出（含拖动/放下两个隐藏入口和边缘串联）。手机和 Mac 共用其 revision，版本不一致时拒绝联动。PNG 总字节约 84 MB；不是全部同时解码，纹理缓存仍有上限。实机内存、长时间能耗与多设备夹持尚待验收。

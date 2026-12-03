# 桌宠画面与 iPhone 移植调研

核对日期：2026-12-03。目标是为手机停放、小管家、对视回应和日常趣味互动选择角色表现。用户已明确不喜欢当前大脸式机器人，倾向完整桌宠角色。本轮仅调研，不更改手机 App、不安装桌宠、不操作 OM 6。

## 结论与待选方向

优先看 VPet 的手绘全身动作、Shimeji 的边界互动，以及 Desktop Mate 的三维角色表现。画风和技术来源应分开选择：喜欢某个角色，不代表要搬入它的整套桌面程序；选择某个引擎，也不代表获得其中所有角色素材的使用权。

本项目只需要角色在 iPhone 前台 App 内生活，不需要跨 App 悬浮。可把手机画面作为地面、侧墙和天花板，复用有明确授权的动作素材与部分行为逻辑，保留已有 Mac 通信和 OM 6 控制。具体采用原生帧动画、网页动画还是骨骼模型，待用户看完画风再定。

尚未找到经过核实、可直接移植的“角色推边框 → OM 6 转动 → 角色失衡和站稳”完整项目。现成桌宠能省下角色绘制和基础动作工作，机械同步及缺失动作仍需补充。OM 6 在此承担转向、俯仰和横滚，不把软件窗口平移等同于手机实体平移。

## 候选比较

| 项目 | 现成表现 | 建议用途 | iPhone 移植边界 |
| --- | --- | --- | --- |
| VPet | 手绘全身角色，走动、爬墙、提起、摸头、睡觉及丰富日常动作 | 重点看画面和动作包 | 原程序 WPF，不能直接搬入 iOS；可重做动画播放层 |
| Shimeji-ee / Webmeji | 走路、攀边、悬挂、跌落、拖动；旧 Java 版还有搬软件窗口 | 重点看边框互动机制；Webmeji 可作轻量试验候选 | Java 桌面部分要替换；Webmeji 非完整 XML 引擎，手机适配待验 |
| Shijima / libshijima | 跨平台 Shimeji 模拟；核心与绘制分离 | 需要兼容现有动作包时研究核心 | 核心、Web 壳、iOS 壳许可各不相同；不可统称可自由复用 |
| Desktop Mate | 三维全身角色坐窗口、跳窗、追鼠标、摸头、闹钟 | 画面与表演节奏参考 | 未找到开放源码授权；不能抽取 DLC 模型移植 |
| AIRI | Live2D / VRM、眼神、口型、触碰、已有 iOS 工程 | 选择骨骼二维或三维路线时研究显示层 | 不是现成攀爬/推墙桌宠；长期运行与功耗需真机验收 |
| DyberPet | 帧动画桌宠与多样角色、备忘/待办等管家交互 | 补充角色风格与日常交互参考 | 发布版与公开源码版本有差距，LLM 部分未完全公开 |

## VPet：现成日常动作丰富

- [官方项目](https://github.com/LorisYounger/VPet)
- [官方视频与动画展示](https://store.steampowered.com/app/1920960/VPetSimulator/)
- [摸头动图](https://raw.githubusercontent.com/LorisYounger/VPet/main/README.assets/ss0.gif)
- [提起动图](https://raw.githubusercontent.com/LorisYounger/VPet/main/README.assets/ss4.gif)
- [爬墙动图](https://raw.githubusercontent.com/LorisYounger/VPet/main/README.assets/ss7.gif)

已检查实际动作目录，包含左右走/快走/慢走、爬墙/爬顶、爬行、坠落、思考、打哈欠、无聊、睡眠、清扫等。素材以透明 PNG 帧组织，动作可分 Start / Loop / End；播放器按帧时长播放并使用图集。适合挑选动作，转为手机端动画包。

关键证据：

- [动作目录](https://github.com/LorisYounger/VPet/tree/fe7276d66122e8da986fa799244bf1989edab41a/VPet-Simulator.Windows/mod/0000_core/pet/vup)
- [GraphInfo.cs](https://github.com/LorisYounger/VPet/blob/fe7276d66122e8da986fa799244bf1989edab41a/VPet-Simulator.Core/Graph/GraphInfo.cs)
- [PNGAnimation.cs](https://github.com/LorisYounger/VPet/blob/fe7276d66122e8da986fa799244bf1989edab41a/VPet-Simulator.Core/Graph/PNGAnimation.cs)
- [WPF 目标配置](https://github.com/LorisYounger/VPet/blob/fe7276d66122e8da986fa799244bf1989edab41a/VPet-Simulator.Core/VPet-Simulator.Core.csproj)

作者另有 [VPet.MultiPlatform](https://github.com/LorisYounger/VPet.MultiPlatform)，当前核对是 Avalonia 桌面宿主，目标为 Windows/Linux/macOS，没有 iOS target，未见 releases。其 README 提到完整官方资源约 1 GB，手机端应按需选择动作、做图集和加载管理，不能直接全包常驻。

代码 Apache-2.0；原配动画有[独立版权声明与授权](https://github.com/LorisYounger/VPet#动画版权声明与授权)。README 对非商用署名、商用联系作者与来源说明、不得收费分发动画等有要求，工坊角色须单独查授权。README 与旧 CONTRIBUTING 措辞有差异，不以旧文案保证商用许可。

尚需补充：推墙蓄力、敲窗、记备忘等指定动作，以及动作与实体云台的时间配合。帧动画包不自动带来连续眼神和自然口型。

## Shimeji：角色和边界互动最贴近设想

- [Shimeji 官方展示](https://kilkakon.com/shimeji/)
- [作者演示视频](https://www.youtube.com/watch?v=S7fPCGh5xxo)
- [Webmeji 在线演示](https://webmeji.neocities.org/)
- [Webmeji 源码](https://github.com/lars-rooij/webmeji)

Shimeji-ee 使用 PNG 帧、XML 动作和行为概率。旧 Java 代码中确有抓墙、挂顶、搬软件窗口、投掷软件窗口；这些可借鉴接触、用力、移动、放手后的动作关系。

- [actions.xml](https://github.com/gil/shimeji-ee/blob/0a24ef484fc9fc8b6fc1931dd574c57a51b1bb63/conf/actions.xml)
- [搬窗口实现](https://github.com/gil/shimeji-ee/blob/0a24ef484fc9fc8b6fc1931dd574c57a51b1bb63/src/com/group_finity/mascot/action/WalkWithIE.java)
- [投掷实现](https://github.com/gil/shimeji-ee/blob/0a24ef484fc9fc8b6fc1931dd574c57a51b1bb63/src/com/group_finity/mascot/action/ThrowIE.java)

Webmeji 是小型 JS/CSS 实现，配置已有 walk/sit/dance/trip/pet/drag/falling/climbSide/hangstillSide/climbTop/hangstillTop，含 touch 拖拽。抚摸仍依赖 hover，手机需替换为触摸动作。作者主要在 Windows Chromium 开发，并提示移动端对齐可能有问题；它是试验候选，不能当作已经完成 iPhone 适配的产品。

- [动作配置](https://github.com/lars-rooij/webmeji/blob/1300e8dd8a12daa646ef272d271fbe8bd25b6748/config.js)
- [触摸与动画代码](https://github.com/lars-rooij/webmeji/blob/1300e8dd8a12daa646ef272d271fbe8bd25b6748/webmeji.js)
- [Unlicense](https://github.com/lars-rooij/webmeji/blob/1300e8dd8a12daa646ef272d271fbe8bd25b6748/LICENSE)

Webmeji 代码许可不能自动覆盖仓库中或网上下载的动漫角色素材。小尺寸桌宠放大后清晰度、锚点稳定和动作接续需要在手机实际查看。

## Shijima：移动端已有参照，许可需逐层区分

[官网](https://getshijima.app/)同时展示 iOS、Android 与桌面版。主要 iOS 版本要求越狱，官网另提供 sandboxed IPA；本轮未安装，未确认与用户设备系统兼容。我们做前台全屏 App 不需要越狱或跨 App 覆盖。

- [官方 iOS 截图](https://getshijima.app/shijima-ios.webp)
- [libshijima](https://github.com/pixelomer/libshijima)：C++ 无 GUI 核心，GPL-3.0；宿主负责绘制，可设置地面、天花板和屏幕范围。
- [Shijima-Web LICENSE](https://github.com/pixelomer/Shijima-Web/blob/main/LICENSE)：proprietary，未经书面许可不能直接复制、修改和分发。
- [Shijima-Qt](https://github.com/pixelomer/Shijima-Qt)：已归档、停止维护。

不能根据源码公开可见或官网支持 iOS，就认定 Web/iOS 外壳均为可复用开源项目。

## Desktop Mate：三维画面与动作标杆

- [官方介绍与演示](https://infiniteloop.co.jp/desktopmate/)
- [Steam 动作展示](https://store.steampowered.com/app/3301060/Desktop_Mate/)
- [官方演示视频](https://www.youtube.com/watch?v=Ov90HqYjUaA)
- [官方动作效果图](https://infiniteloop.co.jp/desktopmate/common/imgTop/desktopmate_action.jpg)

实际查看官方页面的角色坐窗口、窗口间跳动与鼠标互动展示。三维角色身体、重心、手脚接触与光影可提供更完整的空间感。此项是视觉和表演参考；[EULA](https://store.steampowered.com/eula/3301060_eula_0)不授予我们抽取模型、改编移植的权利，未找到开放源码授权。

若选择这种画风，需另选有明确许可的骨骼模型与动作。三维模型提供姿态控制条件，但不会自动生成可信的撑墙、接触点和失衡动作。

## AIRI 与其他补充

[AIRI](https://github.com/moeru-ai/airi)有 Live2D、VRM，且已有 [stage-pocket iOS 工程](https://github.com/moeru-ai/airi/blob/main/apps/stage-pocket/package.json)，可以研究视线、口型、触摸与动作播放。代码 MIT，模型与 SDK 许可分别核实。现有主体仍偏角色呈现和交谈，未核实有完整攀边框、推墙和空间物理行为。

[2026-03-23 官方移动端日志](https://airi.moeru.ai/docs/en/blog/DevLog-2026.03.23/)记载当时的 iOS/WebView 内存和长时间运行问题；这不是当前仍有相同问题的证据。当前性能和耗电需重新实测，不能只因为存在 iOS 工程就承诺稳定省电。

[Live2D 官方平台表](https://docs.live2d.com/cubism-sdk-manual/platform/)列出 iOS Native Metal 和 iOS Safari 支持。若用户更喜欢二维骨骼画风，可以据此选择渲染方式，但动作仍取决于模型制作。

[DyberPet](https://github.com/ChaozhongLiu/DyberPet)的[角色合集](https://github.com/ChaozhongLiu/DyberPet/blob/main/docs/collection.md)和[素材文档](https://github.com/ChaozhongLiu/DyberPet/blob/main/docs/art_dev.md)值得补充浏览，角色用 PNG 与 JSON 配置。项目也有备忘、待办等参考，但 README 明确 Windows 发布版 v0.11.5、公开源码至 v0.6.7，LLM 部分未完全开源。不能把新版本所有功能视为可直接复用。

[Live2Pet](https://github.com/receyuki/live2pet)可把合法取得的 Live2D/Spine 动作导出透明 WebP/APNG/精灵图，是素材工具而非 iOS 桌宠。导出是已有动作烘焙，不能自动创造推墙动作；固定导出帧不保留预览时实时视线控制。

[Open-LLM-VTuber](https://github.com/Open-LLM-VTuber/Open-LLM-VTuber)更偏会说话的 Live2D 角色，暂不作为本轮全身互动首选。后端 MIT，前端为[自定义许可](https://github.com/Open-LLM-VTuber/Open-LLM-VTuber-Web/blob/main/LICENSE)，不能笼统称整套 MIT。

## 本轮验证范围

已核对官方页面、关键动作源码、素材组织和许可证，并在浏览器观察 Shijima 官方画面、Webmeji 运行画面、VPet 和 Desktop Mate 的官方演示。没有完成 Webmeji 全套触摸交互验收；一次移动角色拖拽尝试选中了页面文字，不能据此宣称拖拽通过。

没有安装任何候选到 iPhone，没有运行候选桌面程序，没有做能耗、长时间运行或 OM 6 同步测试。本文的接入方式和优先级是基于资料及源码的工程判断，不是已完成的实现。

查询到的源码快照（远端读取，未 fetch 本地对象）：

| 仓库 | SHA |
| --- | --- |
| LorisYounger/VPet | fe7276d66122e8da986fa799244bf1989edab41a |
| LorisYounger/VPet.MultiPlatform | 61ae3230fe47106f16b5792e8c6398d08f1b7f82 |
| lars-rooij/webmeji | 1300e8dd8a12daa646ef272d271fbe8bd25b6748 |
| gil/shimeji-ee | 0a24ef484fc9fc8b6fc1931dd574c57a51b1bb63 |
| pixelomer/libshijima | 361f452f3e89cdfaf04624db1c7641e3db410da9 |
| ChaozhongLiu/DyberPet | 20e2ff3366f8d6785a517bb8a7f0dc3f5a9b0a10 |
| moeru-ai/airi | f38a671116e3551da944ece690dd17b27baaaff7 |
| receyuki/live2pet | 52a5470a3130db5acae76ad5b865ebe3ca5972de |

下一步先由用户选择更喜欢的角色画风，再选择一个现成角色包做前台手机样片，比较走到边缘、抓框、倾斜后恢复、记事回应等少量代表动作。

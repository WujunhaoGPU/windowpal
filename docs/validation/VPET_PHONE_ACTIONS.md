# iPhone 动作接入 2026-12-03

新增原版跳绳 A/B/C 共24帧及菜单入口；开心播放三轮后退出，跳绳 A+3B+C 共6秒。纯黑全屏及原图几何保持。

iOS generic device 构建通过，当前产物未签名，仅用于编译验证。真机清单中 iPhone 15 Pro unavailable，尚未安装。尚未接入 OM6 同幅同频运动；未以画面旋转替代实体运动。

构建日志：`.runtime/vpet-actions-build.log`。资源路径及 A/B/C 时长核对通过。

## Wi-Fi 安装复验

iPhone 15 Pro 恢复 available (paired) 后，已完成开发者签名构建、devicectl 无线安装和启动，均返回成功。真机截图确认原生黑底角色场景显示正常；当前截取为竖屏自主睡觉姿势，未据此宣称开心和跳绳的真机交互全部验收。

证据：`.runtime/vpet-actions-signed-build.log`、`vpet-actions-install.json`、`vpet-actions-launch.json`、`vpet-actions-iphone-ready.png`。此次以离线角色模式启动，相机关闭，不覆盖保存的配对；未驱动 OM6。

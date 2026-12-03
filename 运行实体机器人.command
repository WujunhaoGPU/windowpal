#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$PATH:$HOME/.local/share/fnm/aliases/default/bin:/opt/homebrew/bin:/usr/local/bin"
if [[ -z "${OM6_DEVICE:-}" ]]; then
    [[ -f .runtime/om6-device ]] || { echo '请先扫描 OM 6，并将设备 UUID 保存到 .runtime/om6-device。'; exit 1; }
    OM6_DEVICE=$(cat .runtime/om6-device)
fi
export OM6_DEVICE ROBOT_GIMBAL=om6 ROBOT_HOST=0.0.0.0 ROBOT_PORT=18765
./tools/om6/run check
echo '请在 iPhone 打开 RobotFace，保持 OM 6 开机。'
echo '服务启动后，在另一个终端运行：'
echo 'node brain/codex.mjs run "读一下 README，用一句话介绍这个机器人。"'
echo '任务完成时，手机显示开心表情，OM 6 左右歪头约 30° 并返回。Ctrl+C 停止服务和当前动作。'
exec node brain/server.mjs

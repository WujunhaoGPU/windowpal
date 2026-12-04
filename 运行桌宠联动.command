#!/bin/zsh
set -e
cd "${0:A:h}"
if [[ -z "${OM6_DEVICE:-}" ]]; then
    [[ -f .runtime/om6-device ]] || { echo '请先扫描 OM6，将设备 UUID 保存到 .runtime/om6-device，或设置 OM6_DEVICE。'; exit 1; }
    OM6_DEVICE=$(cat .runtime/om6-device)
fi
if [[ "${OM6_READY:-}" != "1" ]]; then
    print '请确认本次手机已横屏夹稳、云台周围无遮挡，并已断开 DJI Mimo。'
    read -r 'mount_ready?输入 ready 启动联动服务（其他输入退出）：'
    [[ "$mount_ready" == "ready" ]] || exit 1
    export OM6_READY=1
fi
export OM6_DEVICE
exec node brain/performance.mjs

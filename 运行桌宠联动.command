#!/bin/zsh
set -e
cd "${0:A:h}"
if [[ -z "${OM6_DEVICE:-}" ]]; then
    [[ -f .runtime/om6-device ]] || { echo '请先扫描 OM6，将设备 UUID 保存到 .runtime/om6-device，或设置 OM6_DEVICE。'; exit 1; }
    OM6_DEVICE=$(cat .runtime/om6-device)
fi
export OM6_DEVICE
exec node brain/performance.mjs

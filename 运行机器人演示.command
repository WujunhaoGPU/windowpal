#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
# Terminal launched from Finder may not have loaded a Node version manager.
export PATH="$PATH:$HOME/.local/share/fnm/aliases/default/bin:/opt/homebrew/bin:/usr/local/bin"
die() { echo "$*" >&2; exit 1; }
command -v node >/dev/null && node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 22 ? 0 : 1)' || die "此演示需要 Node.js 22 或更高版本。"
[[ -f upstream/Ba-Chan/BaChan/Face/FaceController.swift ]] || ./scripts/fetch-sources.py
[[ -d node_modules/ws ]] || npm ci --no-audit --no-fund

device=$(xcrun simctl list devices available --json | node -e '
    const devices = JSON.parse(require("fs").readFileSync(0, "utf8")).devices;
    const phones = Object.entries(devices).flatMap(([runtime, list]) => {
        const version = runtime.match(/\.iOS-([\d-]+)$/)?.[1];
        if (!version || parseInt(version) < 18) return [];
        return list.filter(d => d.isAvailable && d.deviceTypeIdentifier?.includes(".iPhone-")
            && !d.name.startsWith("Clone ")).map(d => ({ ...d, version }));
    }).sort((a, b) => Number(b.state === "Booted") - Number(a.state === "Booted")
        || b.version.localeCompare(a.version, "en", {numeric:true})
        || (b.lastUsedAt || "").localeCompare(a.lastUsedAt || ""));
    if (phones.length) { console.error("使用模拟器 " + phones[0].name); console.log(phones[0].udid); }
')
[[ -n "$device" ]] || die "请在 Xcode 中安装 iOS 18 或更高版本的 iPhone 模拟器。"
xcrun simctl bootstatus "$device" -b >/dev/null
echo "正在构建 iPhone 表情应用…"
xcodebuild -quiet -project phone/RobotFace.xcodeproj -scheme RobotFace -configuration Debug \
    -destination "platform=iOS Simulator,id=$device" -derivedDataPath .build/phone build
app=.build/phone/Build/Products/Debug-iphonesimulator/RobotFace.app
bundle=com.localdeskrobot.Face
xcrun simctl install "$device" "$app"

export ROBOT_PORT=18765 ROBOT_HOST=127.0.0.1 BRAIN_URL=http://127.0.0.1:18765
status() {
    node --input-type=module - "$1" <<'JS'
import { getToken, brainURL } from "./brain/config.mjs";
try {
    const r = await fetch(brainURL + "/status", {
        headers: { authorization: "Bearer " + getToken() }, signal: AbortSignal.timeout(900)
    });
    const s = r.ok && await r.json();
    if (s.adapter !== "simulator" || typeof s.faceConnected !== "boolean") process.exit(1);
    if (process.argv[2] === "connected" && !s.faceConnected) process.exit(1);
    if (process.argv[2] === "available" && s.faceConnected) process.exit(1);
} catch { process.exit(1); }
JS
}
wait_for() {
    local i
    for ((i=0; i<40; i++)); do
        status "$1" && return 0
        if [[ -n "$brain_pid" ]] && ! kill -0 "$brain_pid" 2>/dev/null; then return 1; fi
        sleep 0.25
    done
    return 1
}
brain_pid=
cleanup() {
    if [[ -n "$brain_pid" ]]; then
        kill "$brain_pid" 2>/dev/null || true
        wait "$brain_pid" 2>/dev/null || true
        echo "本次演示启动的 Robot Brain 已退出。"
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
if status ready; then
    echo "已连接本机现有的 Robot Brain。"
else
    mkdir -p .runtime
    brain_log=$(mktemp .runtime/demo-brain.XXXXXX)
    node brain/server.mjs >"$brain_log" 2>&1 &
    brain_pid=$!
    wait_for ready || die "Robot Brain 启动失败。请检查端口 18765 及配对令牌。日志位于 $brain_log"
fi

# Stop just this app before the handshake so an existing phone cannot pass the demo check.
xcrun simctl terminate "$device" "$bundle" >/dev/null 2>&1 || true
wait_for available || die "Robot Brain 仍有其他手机连接。请先断开那部手机，再打开演示。"
developer_dir=$(xcode-select -p)
if [[ -d "$developer_dir/../Applications/DeviceHub.app" ]]; then
    open -a "$developer_dir/../Applications/DeviceHub.app" || true
    echo "如果 Device Hub 显示设备列表，请选中上面的 iPhone。"
elif [[ -d "$developer_dir/Applications/Simulator.app" ]]; then
    open -a "$developer_dir/Applications/Simulator.app" --args -CurrentDeviceUDID "$device" || true
fi
SIMCTL_CHILD_ROBOT_TOKEN=$(node --input-type=module -e 'import {getToken} from "./brain/config.mjs"; process.stdout.write(getToken());') \
    SIMCTL_CHILD_ROBOT_URL=ws://127.0.0.1:18765/face xcrun simctl launch "$device" "$bundle"
wait_for connected || die "模拟器未连上 Robot Brain，请检查桌面机器人的连接设置。"
while :; do
    node brain/demo.mjs
    [[ -t 0 ]] || break
    read -r -p '按回车再播一次，输入 q 并回车退出：' answer || break
    [[ "$answer" != [qQ] ]] || break
done
echo "演示结束。"

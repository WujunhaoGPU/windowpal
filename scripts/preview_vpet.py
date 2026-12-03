#!/usr/bin/env python3
"""Build and open the standalone VPet iPhone preview without a Brain or motors."""
import argparse
import json
import os
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--device', help='Existing iPhone Simulator UDID; otherwise select an available iPhone')
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    os.chdir(root)
    devices = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'devices', 'available', '--json']))['devices']
    phones = []
    for runtime, items in devices.items():
        if '.iOS-' not in runtime:
            continue
        version = tuple(int(part) for part in runtime.rsplit('.iOS-', 1)[1].split('-'))
        if version < (18,):
            continue
        phones.extend((item['state'] == 'Booted', version, item) for item in items
                      if item.get('isAvailable') and '.iPhone-' in item.get('deviceTypeIdentifier', '')
                      and not item['name'].startswith('Clone '))
    phones.sort(key=lambda item: (item[0], item[1]), reverse=True)
    if args.device:
        selected = next((item for _, _, item in phones if item['udid'] == args.device), None)
    else:
        selected = phones[0][2] if phones else None
    if selected is None:
        parser.error('需要已安装的 iOS 18 或更新的 iPhone 模拟器。')
    device = selected['udid']
    print('正在准备', selected['name'], flush=True)
    subprocess.run(['xcodegen', 'generate', '--spec', 'phone/project.yml'], check=True)
    build = root / '.build/vpet-preview'
    runtime = root / '.runtime'
    runtime.mkdir(exist_ok=True)
    log = runtime / 'vpet-preview-build.log'
    with log.open('w') as output:
        result = subprocess.run(['xcodebuild', 'build', '-project', 'phone/RobotFace.xcodeproj',
                                 '-scheme', 'RobotFace', '-configuration', 'Debug', '-destination',
                                 f'platform=iOS Simulator,id={device}', '-derivedDataPath', str(build),
                                 'CODE_SIGNING_ALLOWED=NO'], stdout=output, stderr=subprocess.STDOUT)
    if result.returncode:
        print('构建未完成，日志：', log)
        return result.returncode
    subprocess.run(['xcrun', 'simctl', 'bootstatus', device, '-b'], check=True)
    app = build / 'Build/Products/Debug-iphonesimulator/RobotFace.app'
    subprocess.run(['xcrun', 'simctl', 'install', device, str(app)], check=True)
    bundle = 'com.localdeskrobot.Face'
    subprocess.run(['xcrun', 'simctl', 'terminate', device, bundle], stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL)
    env = os.environ.copy()
    env.update(SIMCTL_CHILD_ROBOT_TRACKING='0', SIMCTL_CHILD_ROBOT_SAVE_PAIRING='0',
               SIMCTL_CHILD_ROBOT_OFFLINE='1')
    subprocess.run(['xcrun', 'simctl', 'launch', device, bundle], env=env, check=True)
    developer = Path(subprocess.check_output(['xcode-select', '-p'], text=True).strip())
    simulator = developer / 'Applications/Simulator.app'
    hub = developer.parent / 'Applications/DeviceHub.app'
    if simulator.exists():
        subprocess.run(['open', '-a', str(simulator), '--args', '-CurrentDeviceUDID', device], check=True)
    elif hub.exists():
        subprocess.run(['open', '-a', str(hub)], check=True)
    print('VPet 已打开。请把模拟器转为横屏；可摸摸、走动、切换动作和暂停。')
    print('此入口仅运行手机角色，不连接 Robot Brain 或 OM6。')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())

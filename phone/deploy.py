#!/usr/bin/env python3
"""Build, install and pair RobotFace on an already paired physical iPhone."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
from urllib.parse import urlsplit


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True, help="Paired iPhone UDID")
    parser.add_argument("--team", required=True, help="Existing Apple development team ID")
    parser.add_argument("--url", required=True, help="Mac LAN WebSocket URL ending in /face")
    args = parser.parse_args()
    address = urlsplit(args.url)
    if (address.scheme not in ("ws", "wss") or not address.hostname
            or address.path != "/face" or address.username or address.password
            or address.query or address.fragment):
        parser.error("--url must be a ws:// or wss:// address ending in /face")

    root = Path(__file__).resolve().parent.parent
    token_path = root / ".runtime/token"
    token = os.environ.get("ROBOT_TOKEN") or token_path.read_text().strip()
    if not token:
        parser.error("Start Robot Brain first; its pairing token is empty")
    build_dir = root / ".build/phone-device"
    log_path = root / ".runtime/phone-device-build.log"
    build = [
        "xcrun", "xcodebuild", "-project", str(root / "phone/RobotFace.xcodeproj"),
        "-scheme", "RobotFace", "-configuration", "Debug",
        "-destination", "id=" + args.device, "-derivedDataPath", str(build_dir),
        "DEVELOPMENT_TEAM=" + args.team, "CODE_SIGN_STYLE=Automatic",
        "-allowProvisioningUpdates", "-allowProvisioningDeviceRegistration", "build",
    ]
    print("Building signed RobotFace; log:", log_path, flush=True)
    with log_path.open("w") as log:
        result = subprocess.run(build, cwd=root, stdout=log, stderr=subprocess.STDOUT)
    if result.returncode:
        print("\n".join(log_path.read_text().splitlines()[-20:]), file=sys.stderr)
        return result.returncode

    app = build_dir / "Build/Products/Debug-iphoneos/RobotFace.app"
    subprocess.run([
        "xcrun", "devicectl", "device", "install", "app", "--device", args.device,
        str(app), "--json-output", str(root / ".runtime/phone-device-install.json"),
    ], check=True)

    # Pairing secrets are neither arguments nor checked-in source.
    env = os.environ.copy()
    env.update({
        "DEVICECTL_CHILD_ROBOT_URL": args.url,
        "DEVICECTL_CHILD_ROBOT_TOKEN": token,
        "DEVICECTL_CHILD_ROBOT_SAVE_PAIRING": "1",
        "DEVICECTL_CHILD_ROBOT_TRACKING": "0",
    })
    launch_receipt = root / ".runtime/phone-device-launch.json"
    fd = os.open(launch_receipt, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.close(fd)
    launch_receipt.chmod(0o600)
    try:
        subprocess.run([
            "xcrun", "devicectl", "device", "process", "launch", "--device", args.device,
            "--terminate-existing", "com.localdeskrobot.Face",
            "--json-output", str(launch_receipt),
        ], env=env, check=True)
    finally:
        launch_receipt.chmod(0o600)
        if launch_receipt.stat().st_size:
            receipt = json.loads(launch_receipt.read_text())
            environment = receipt.get("result", {}).get("launchOptions", {}).get("environmentVariables", {})
            if "ROBOT_TOKEN" in environment:
                environment["ROBOT_TOKEN"] = "<redacted>"
            launch_receipt.write_text(json.dumps(receipt, indent=2) + "\n")
    print("RobotFace launched with camera disabled for this run. Confirm connection in Robot Brain.")
    return 0


if __name__ == "__main__":
    sys.exit(main())

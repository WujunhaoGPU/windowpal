#!/bin/zsh
cd "${0:A:h}"
print '只读采集：60 秒内只查询状态，不发送运动、回中、标定或模式切换。'
print '请在设备冷却后开机。可用云台自带摇杆小幅改变朝向，用于核对数据。'
node brain/telemetry-observer.mjs 60
read -r 'finish?采集结束，按回车关闭。'

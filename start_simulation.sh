#!/bin/bash
#
# Gazebo + ArduPilot SITL 联合仿真启动脚本
#
# 用法:
#   bash start_simulation.sh gazebo   # 终端1: 启动 Gazebo
#   bash start_simulation.sh sitl     # 终端2: 启动 SITL + MAVProxy
#   bash start_simulation.sh stop     # 停止全部
#

set -e

export GZ_VERSION=harmonic
export GZ_SIM_SYSTEM_PLUGIN_PATH=$HOME/ardupilot_gazebo/build
export GZ_SIM_RESOURCE_PATH=$HOME/ardupilot_gazebo/models:$HOME/ardupilot_gazebo/worlds

case "${1:-}" in

gazebo)
    echo "=== 启动 Gazebo (ogre 引擎) ==="
    gz sim -v4 -r iris_runway.sdf --render-engine ogre
    ;;

sitl)
    echo "=== 启动 SITL (无 MAVProxy) ==="
    export SITL_RITW_TERMINAL="bash -c"
    cd ~/ardupilot
    sim_vehicle.py -v ArduCopter -f gazebo-iris \
        --model JSON --slave 0 --no-mavproxy --no-rebuild &
    SIM_PID=$!
    echo "sim_vehicle.py PID: $SIM_PID"

    echo "等待 SITL 端口就绪..."
    for i in $(seq 1 20); do
        if ss -tulnp 2>/dev/null | grep -q ":5760.*arducopter"; then
            echo "SITL 就绪"
            break
        fi
        sleep 1
    done

    echo ""
    echo "=== 启动 MAVProxy ==="
    exec mavproxy.py --master tcp:127.0.0.1:5760 \
        --out 127.0.0.1:14550 --console
    ;;

stop)
    echo "=== 停止所有仿真进程 ==="
    pkill -9 -f arducopter 2>/dev/null || true
    pkill -9 -f mavproxy 2>/dev/null || true
    pkill -9 -f sim_vehicle 2>/dev/null || true
    pkill -9 -f "gz sim" 2>/dev/null || true
    pkill -9 -f "gz server" 2>/dev/null || true
    echo "已停止"
    ;;

*)
    echo "用法: bash start_simulation.sh {gazebo|sitl|stop}"
    echo ""
    echo "  终端1: bash $0 gazebo"
    echo "  终端2: bash $0 sitl"
    echo ""
    echo "  MAVProxy 控制台起飞:"
    echo "    param set ARMING_CHECK 0"
    echo "    arm throttle"
    echo "    mode guided"
    echo "    takeoff 10"
    ;;
esac

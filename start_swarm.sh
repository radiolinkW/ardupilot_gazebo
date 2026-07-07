#!/bin/bash
#
# Gazebo + ArduPilot SITL 3机联合仿真启动脚本
#
# 用法:
#   bash start_swarm.sh gazebo   # 终端1: 启动 Gazebo（3架飞机）
#   bash start_swarm.sh sitl     # 终端2: 启动 3个SITL + MAVProxy
#   bash start_swarm.sh stop     # 停止全部
#

# set -e  # 不在此处启用，避免 grep 无匹配时意外退出

# ── 环境变量 ──────────────────────────────────
export GZ_VERSION=harmonic
export GZ_SIM_SYSTEM_PLUGIN_PATH=$HOME/ardupilot_gazebo/build
export GZ_SIM_RESOURCE_PATH=$HOME/ardupilot_gazebo/models:$HOME/ardupilot_gazebo/worlds

# ── 端口定义 ──────────────────────────────────
MAVLINK_PORTS=(5760 5770 5780)
JSON_PORTS=(9002 9012 9022)

case "${1:-}" in

gazebo)
    echo "=== 启动 Gazebo（3机编队） ==="
    gz sim -v4 -r iris_swarm.sdf --render-engine ogre
    ;;

sitl)
    echo "=== 启动 3 个 SITL 实例 ==="

    cd ~/ardupilot
    PARAMS="Tools/autotest/default_params/copter.parm,Tools/autotest/default_params/gazebo-iris.parm"

    for i in 0 1 2; do
        SYSID=$((i + 1))
        TCP=$((5760 + i * 10))
        echo "--- SITL ${i}: sysid=${SYSID} tcp=${TCP} json=${JSON_PORTS[$i]} ---"

        # 用 while 循环包裹，SITL 崩溃后自动重启（保证 QGC 不会永久掉线）
        nohup bash -c "
while true; do
    \$HOME/ardupilot/build/sitl/bin/arducopter \
        -S --model JSON --speedup 1 --sysid ${SYSID} \
        --defaults ${PARAMS} --sim-address=127.0.0.1 -I${i} \
        --home -35.363262,149.165237,584,353
    echo '[wrapper] SITL ${i} exited, restarting in 3s...'
    sleep 3
done
" > /tmp/sitl_swarm_${i}.log 2>&1 &

        echo -n "  等待端口 ${TCP} ..."
        for j in $(seq 1 30); do
            if ss -tlnp 2>/dev/null | grep -q ":${TCP}.*arducopter"; then
                echo " 就绪"
                break
            fi
            sleep 1
        done
        sleep 2
    done

    echo ""
    echo "=== 启动 MAVLink 聚合路由器（3机 → 单端口 14550） ==="
    nohup python3 $HOME/ardupilot_gazebo/mavlink_router.py \
        ${MAVLINK_PORTS[*]} --out 14550 \
        > /tmp/mavrouter.log 2>&1 &
    echo "  路由器 PID: $!"

    sleep 5

    echo ""
    echo "=== 3 机仿真已启动 ==="
    echo "  ArduCopter: $(ps aux | grep arducopter | grep -v grep | wc -l) 个进程"
    echo "  路由器:     $(ps aux | grep mavlink_router | grep -v grep | wc -l) 个进程"
    echo ""
    echo "  QGC 只需连接 1 个 UDP 端口: 14550"
    echo "  地图显示 sysid=1/2/3 三架飞机，左上角下拉切换"
    echo "  在另一个终端运行: ~/QGroundControl.AppImage"
    ;;

stop)
    echo "=== 停止所有仿真进程 ==="
    # 先杀 wrapper 循环，避免 SITL 被自动重启
    pkill -9 -f "sitl_swarm"     2>/dev/null || true
    pkill -9 -f "arducopter"     2>/dev/null || true
    pkill -9 -f "while true"     2>/dev/null || true
    pkill -9 -f mavproxy         2>/dev/null || true
    pkill -9 -f sim_vehicle      2>/dev/null || true
    pkill -9 -f mavlink_router   2>/dev/null || true
    pkill -9 -f tcp_relay        2>/dev/null || true
    pkill -9 -f "socat.*576"     2>/dev/null || true
    pkill -9 -f "gz sim"         2>/dev/null || true
    pkill -9 -f "gz server"      2>/dev/null || true
    echo "已停止"
    ;;

*)
    echo "用法: bash start_swarm.sh {gazebo|sitl|stop}"
    echo ""
    echo "  终端1: bash $0 gazebo   # 启动 Gazebo（3架飞机排开）"
    echo "  终端2: bash $0 sitl     # 启动 3个SITL + MAVProxy"
    echo "  终端3: ~/QGroundControl.AppImage  # QGC地面站"
    echo ""
    echo "  然后: bash $0 stop      # 停止全部"
    echo ""
    echo "  QGC 只需连接 1 个 UDP 端口: 14550"
    echo "  地图上看到 sysid=1/2/3 三架飞机，左上角下拉选择控制目标"
    ;;
esac

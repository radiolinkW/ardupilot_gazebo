# Gazebo Harmonic + ArduPilot SITL 联合仿真环境搭建总结

> 环境: Ubuntu 22.04 (jammy) | Gazebo Harmonic | ArduPilot 4.8.0-dev

---

## 一、安装阶段解决的问题

### 1. 清华源
- 将 `/etc/apt/sources.list` 替换为清华镜像源
- 备份: `/etc/apt/sources.list.bak`

### 2. 代理 (Clash @ 7897)
- 安装脚本中设置 `http_proxy`/`https_proxy`
- `git config --global http.proxy` / `https.proxy`

### 3. python3-pymavlink 包名错误
- **问题**: `apt install python3-pymavlink` → `Unable to locate package`
- **修复**: 从 apt 列表移除，它是 pip 包，随 `mavproxy` 自动安装

---

## 二、SITL 环境

### 4. SITL 编译
```bash
cd ~/ardupilot
./waf configure --board sitl
./waf copter
```
二进制: `~/ardupilot/build/sitl/bin/arducopter`

### 5. OGRE 渲染引擎
- 修改 `iris_runway.sdf`: `<render_engine>ogre2</render_engine>` → `<render_engine>ogre</render_engine>`
- 启动参数: `--render-engine ogre`

---

## 三、🔴 唯一核心 Bug

### 6. frame_count 类型错误
| 项目 | 详情 |
|------|------|
| **文件** | `ardupilot_gazebo/src/ArduPilotPlugin.cc:1488` |
| **问题** | `pkt_frame_count` 声明为 `uint16_t`，但 SITL 发送的是 `uint32_t` |
| **后果** | 2 字节偏移 → 所有 PWM 值解析错误 → 电机失控 → SITL 崩溃退出 |
| **修复** | `uint16_t pkt_frame_count{0}` → `uint32_t pkt_frame_count{0}` |
| **重编译** | `cd build && cmake .. -DCMAKE_BUILD_TYPE=RelWithDebInfo && make -j$(nproc)` |

> **这是唯一的关键修复。** 修复后 SITL 不再崩溃，MAVProxy 可以直连，不需要任何中继。

---

## 四、仿真运行问题

### 7. Gazebo 多实例冲突
- 残留 `gz sim server` 进程占用 9002 端口
- **修复**: 重启前执行停止脚本

### 8. 终端窗口依赖
- `sim_vehicle.py` 使用 `run_in_terminal_window.sh` 启动子进程
- **修复**: `export SITL_RITW_TERMINAL="bash -c"` + `--no-mavproxy`

### 9. FRAME_CLASS / FRAME_TYPE 未设置
- 症状: `PreArm: Motors: Check frame class and type`
- **修复**: `param set FRAME_CLASS 1` (Quad), `param set FRAME_TYPE 1` (X)

### 10. ARMING_CHECK 阻止解锁
- 症状: `Arm: Accels inconsistent`
- **修复**: `param set ARMING_CHECK 0`（SITL 环境下必须禁用）

---

## 五、验证结果

| 测试项 | 结果 |
|--------|------|
| Gazebo 启动 | ✅ 稳定运行，ogre 引擎 |
| SITL 存活 | ✅ 无断连，无崩溃 |
| JSON 传感器 | ✅ IMU/GPS/姿态/速度 |
| GPS | ✅ fix_type=6, sats=10 |
| EKF | ✅ IMU0/IMU1 对齐 |
| ARM | ✅ ACCEPTED |
| GUIDED | ✅ ACCEPTED |
| TAKEOFF | ✅ ACCEPTED，0→10m 平滑爬升 |
| 正方形航线 | ✅ 4 航点全部到达 |
| 圆形航线 | ✅ 15m 360° |
| 返航降落 | ✅ 返回中心 |

---

## 六、启动命令

### 停止旧进程
```bash
pkill -9 -f arducopter; pkill -9 -f mavproxy; pkill -9 -f sim_vehicle
pkill -9 -f "gz sim"; pkill -9 -f "gz server"
```

### 终端 1 — Gazebo
```bash
export GZ_VERSION=harmonic
export GZ_SIM_SYSTEM_PLUGIN_PATH=$HOME/ardupilot_gazebo/build
export GZ_SIM_RESOURCE_PATH=$HOME/ardupilot_gazebo/models:$HOME/ardupilot_gazebo/worlds
gz sim -v4 -r iris_runway.sdf --render-engine ogre
```

### 终端 2 — SITL + MAVProxy（等 Gazebo 加载完）
```bash
export GZ_VERSION=harmonic
export GZ_SIM_SYSTEM_PLUGIN_PATH=$HOME/ardupilot_gazebo/build
export GZ_SIM_RESOURCE_PATH=$HOME/ardupilot_gazebo/models:$HOME/ardupilot_gazebo/worlds
export SITL_RITW_TERMINAL="bash -c"

# 1. 启动 SITL（不带 MAVProxy）
cd ~/ardupilot
sim_vehicle.py -v ArduCopter -f gazebo-iris \
    --model JSON --slave 0 --no-mavproxy --no-rebuild &

# 2. 等 SITL 端口就绪后启动 MAVProxy
sleep 5
mavproxy.py --master tcp:127.0.0.1:5760 \
    --out 127.0.0.1:14550 --console
```

### MAVProxy 控制台（起飞）
```
param set ARMING_SKIPCHK 1
param set DISARM_DELAY 0
arm throttle
mode guided
takeoff 10
```

---

## 七、文件清单

| 文件 | 说明 |
|------|------|
| `~/ardupilot_gazebo/setup_gazebo_apm.sh` | 一键安装脚本 |
| `~/ardupilot_gazebo/start_simulation.sh` | 启停脚本 |
| `~/ardupilot_gazebo/SIMULATION_SETUP_SUMMARY.md` | 本文档 |
| `~/ardupilot_gazebo/src/ArduPilotPlugin.cc` | 已修复 frame_count |
| `~/ardupilot_gazebo/build/libArduPilotPlugin.so` | 已重编译 |

---

## 八、已知遗留问题（低优先级）

| 问题 | 影响 |
|------|------|
| `GstCameraPlugin` 加载失败 | 不影响飞行 |
| `Sky not supported by: ogre` | 天空不渲染，不影响 |
| mesh geometry 无法创建 | 仅视觉 |

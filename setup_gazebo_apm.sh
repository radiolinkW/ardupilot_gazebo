#!/bin/bash
#
# Gazebo Harmonic + ArduPilot SITL 联合仿真环境安装脚本
# 适用: Ubuntu 22.04 (jammy)
# 参考: https://ardupilot.org/dev/docs/sitl-with-gazebo.html
#       https://github.com/ArduPilot/ardupilot_gazebo
#
set -e

WORKDIR=/home/chao
PROXY=http://127.0.0.1:7897

#===========================================================
# 代理配置 (Clash @ 7897)
#===========================================================
export http_proxy=$PROXY
export https_proxy=$PROXY
export HTTP_PROXY=$PROXY
export HTTPS_PROXY=$PROXY
export no_proxy=localhost,127.0.0.1,::1

# 配置 git 全局代理
git config --global http.proxy $PROXY
git config --global https.proxy $PROXY

echo ">>> 代理已设置为 $PROXY"

#===========================================================
# Step 1: 安装 Gazebo Harmonic
#===========================================================
echo "=========================================="
echo " Step 1/6: 安装 Gazebo Harmonic"
echo "=========================================="

# 添加 Gazebo 仓库（如已添加则跳过）
if [ ! -f /etc/apt/sources.list.d/gazebo-stable.list ]; then
    apt-get update
    apt-get install -y curl lsb-release gnupg
    curl https://packages.osrfoundation.org/gazebo.gpg \
        --output /usr/share/keyrings/pkgs-osrf-archive-keyring.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/pkgs-osrf-archive-keyring.gpg] http://packages.osrfoundation.org/gazebo/ubuntu-stable $(lsb_release -cs) main" \
        | tee /etc/apt/sources.list.d/gazebo-stable.list > /dev/null
fi

apt-get update
apt-get install -y gz-harmonic

echo ""
echo ">>> Gazebo Harmonic 安装完成"
echo ">>> 测试: gz sim -v4 -r shapes.sdf"

#===========================================================
# Step 2: 安装 ArduPilot 编译依赖 + SITL 环境
#===========================================================
echo ""
echo "=========================================="
echo " Step 2/6: 安装 ArduPilot 编译依赖"
echo "=========================================="

apt-get install -y \
    git make g++ python3-pip python3-dev python3-venv \
    python3-setuptools python3-wheel \
    python3-numpy python3-psutil python3-future \
    python3-lxml python3-empy \
    python3-serial python3-pexpect python3-matplotlib \
    python3-pygame python3-opengl \
    libxml2-dev libxslt1-dev cmake

# 安装 MAVProxy
pip3 install --upgrade pip
pip3 install mavproxy

echo ""
echo ">>> ArduPilot 编译依赖安装完成"

#===========================================================
# Step 3: 克隆 ArduPilot 源码
#===========================================================
echo ""
echo "=========================================="
echo " Step 3/6: 克隆 ArduPilot 源码"
echo "=========================================="

cd $WORKDIR
if [ -d ardupilot ]; then
    echo ">>> ardupilot 目录已存在，git pull 更新..."
    cd ardupilot
    git pull --recurse-submodules
else
    git clone --recurse-submodules https://github.com/ArduPilot/ardupilot.git
    cd ardupilot
fi

# 安装 ArduPilot 专用依赖（UAVCAN、交叉编译器、地理库等）
echo ""
echo ">>> 运行 install-prereqs-ubuntu.sh ..."
bash Tools/environment_install/install-prereqs-ubuntu.sh -y || true

# 刷新 profile
. ~/.profile 2>/dev/null || true

echo ""
echo ">>> ArduPilot 源码准备完成"

#===========================================================
# Step 4: 编译 ArduPilot SITL (Copter)
#===========================================================
echo ""
echo "=========================================="
echo " Step 4/6: 编译 ArduPilot SITL"
echo "=========================================="

cd $WORKDIR/ardupilot
./waf configure --board sitl
./waf copter

echo ""
echo ">>> ArduCopter SITL 编译完成"

#===========================================================
# Step 5: 安装 ardupilot_gazebo 插件
#===========================================================
echo ""
echo "=========================================="
echo " Step 5/6: 编译 ardupilot_gazebo 插件"
echo "=========================================="

# 安装插件编译依赖
apt-get install -y libgz-sim8-dev rapidjson-dev
apt-get install -y libopencv-dev libgstreamer1.0-dev \
    libgstreamer-plugins-base1.0-dev \
    gstreamer1.0-plugins-bad gstreamer1.0-libav gstreamer1.0-gl

# 克隆插件源码
cd $WORKDIR
if [ -d ardupilot_gazebo ]; then
    echo ">>> ardupilot_gazebo 目录已存在，git pull 更新..."
    cd ardupilot_gazebo
    git pull
else
    git clone https://github.com/ArduPilot/ardupilot_gazebo.git
    cd ardupilot_gazebo
fi

# 编译
export GZ_VERSION=harmonic
rm -rf build
mkdir build && cd build
cmake .. -DCMAKE_BUILD_TYPE=RelWithDebInfo
make -j$(nproc)

echo ""
echo ">>> ardupilot_gazebo 插件编译完成"

#===========================================================
# Step 6: 配置环境变量
#===========================================================
echo ""
echo "=========================================="
echo " Step 6/6: 配置环境变量"
echo "=========================================="

# 写入 chao 用户的 ~/.bashrc（如果尚未写入）
BASHRC=/home/chao/.bashrc

if ! grep -q "ardupilot_gazebo" $BASHRC 2>/dev/null; then
    cat >> $BASHRC << 'ENVEOF'

# === ArduPilot + Gazebo 仿真环境 ===
export GZ_VERSION=harmonic

# ArduPilot 工具路径
export PATH=$HOME/ardupilot/Tools/autotest:$PATH
export PATH=/usr/lib/ccache:$PATH

# Gazebo 插件路径
export GZ_SIM_SYSTEM_PLUGIN_PATH=$HOME/ardupilot_gazebo/build:${GZ_SIM_SYSTEM_PLUGIN_PATH}

# Gazebo 模型与世界文件路径
export GZ_SIM_RESOURCE_PATH=$HOME/ardupilot_gazebo/models:$HOME/ardupilot_gazebo/worlds:${GZ_SIM_RESOURCE_PATH}
ENVEOF
    echo ">>> 环境变量已写入 $BASHRC"
else
    echo ">>> 环境变量已存在，跳过写入"
fi

#===========================================================
# 完成
#===========================================================
echo ""
echo "=========================================="
echo "  安装完成！"
echo "=========================================="
echo ""
echo "使用方法（重启终端或执行 source ~/.bashrc 后）："
echo ""
echo "  终端1 — 启动 Gazebo:"
echo "    gz sim -v4 -r iris_runway.sdf"
echo ""
echo "  终端2 — 启动 SITL:"
echo "    sim_vehicle.py -v ArduCopter -f gazebo-iris --model JSON --map --console"
echo ""
echo "  在 SITL 控制台起飞:"
echo "    mode guided"
echo "    arm throttle"
echo "    takeoff 5"
echo ""
echo "=========================================="

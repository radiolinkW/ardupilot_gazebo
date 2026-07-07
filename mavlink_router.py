#!/usr/bin/env python3
"""
MAVLink 多机聚合路由器（单端口方案）

把 N 个 SITL TCP 端口的数据聚合转发到一个 UDP 端口给 QGC，
QGC 的下行指令按需回传给所有 SITL。QGC 只需连接一个 UDP 端口
(默认 14550)，即可看到全部飞机（依靠各自不同的 sysid 区分）。

设计要点（解决"连一会就断"）：
  - 单线程 select() 统一处理所有 socket，无多线程竞争
  - TCP 源断开后自动重连，不阻塞其他飞机
  - 记住 QGC 的来源地址，SITL→QGC / QGC→SITL 双向畅通
  - QGC 心跳广播回所有 SITL，保证 GCS 存活检测不超时

用法:
  python3 mavlink_router.py 5760 5770 5780 --out 14550
"""

import argparse
import socket
import select
import time
import sys


class Router:
    def __init__(self, tcp_ports, out_port):
        self.tcp_ports = tcp_ports
        self.out_port = out_port
        self.tcp_socks = {}          # port -> socket | None
        self.reconnect_at = {}       # port -> 下次重连时间戳
        self.qgc_addr = None         # 最近一次 QGC 数据来源地址
        self.running = True

        # 面向 QGC 的 UDP socket。
        # QGC 默认在 out_port(14550) 监听，路由器用独立端口(out_port+100)
        # 主动发送到 QGC；QGC 收到后会自动回复到路由器的源端口，实现双向。
        self.udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.udp.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.udp_local_port = out_port + 100
        self.udp.bind(("127.0.0.1", self.udp_local_port))
        self.udp.setblocking(False)

    def _connect(self, port):
        """尝试连接一个 SITL TCP 端口，成功返回 socket，失败返回 None"""
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            s.settimeout(2)
            s.connect(("127.0.0.1", port))
            s.setblocking(False)
            print(f"  [+] connected tcp:{port}", flush=True)
            return s
        except (ConnectionRefusedError, OSError):
            return None

    def run(self):
        print(f"Router: {self.tcp_ports} → QGC udp:{self.out_port}", flush=True)
        # 初始连接
        for p in self.tcp_ports:
            self.tcp_socks[p] = self._connect(p)
            self.reconnect_at[p] = 0

        while self.running:
            now = time.time()

            # 重连断开的 TCP 源（不阻塞）
            for p in self.tcp_ports:
                if self.tcp_socks[p] is None and now >= self.reconnect_at[p]:
                    s = self._connect(p)
                    if s:
                        self.tcp_socks[p] = s
                    else:
                        self.reconnect_at[p] = now + 1.0  # 1s 后再试

            # select 所有活跃 socket
            rlist = [s for s in self.tcp_socks.values() if s is not None]
            rlist.append(self.udp)

            try:
                readable, _, _ = select.select(rlist, [], [], 0.5)
            except (ValueError, OSError):
                continue

            for sock in readable:
                if sock is self.udp:
                    self._handle_qgc()
                else:
                    self._handle_sitl(sock)

    def _handle_qgc(self):
        """QGC → 所有 SITL"""
        try:
            data, addr = self.udp.recvfrom(65536)
        except (BlockingIOError, OSError):
            return
        if not data:
            return
        self.qgc_addr = addr  # 记住 QGC 地址
        for p, s in self.tcp_socks.items():
            if s is not None:
                try:
                    s.sendall(data)
                except (BrokenPipeError, OSError):
                    self._drop(p)

    def _handle_sitl(self, sock):
        """某个 SITL → QGC"""
        # 找到端口
        port = next((p for p, s in self.tcp_socks.items() if s is sock), None)
        try:
            data = sock.recv(65536)
        except (BlockingIOError,):
            return
        except (ConnectionResetError, BrokenPipeError, OSError):
            if port is not None:
                self._drop(port)
            return
        if not data:
            if port is not None:
                self._drop(port)
            return
        # 转发给 QGC：优先用记住的地址，否则用默认 out_port
        target = self.qgc_addr if self.qgc_addr else ("127.0.0.1", self.out_port)
        try:
            self.udp.sendto(data, target)
        except OSError:
            pass

    def _drop(self, port):
        s = self.tcp_socks.get(port)
        if s:
            try:
                s.close()
            except OSError:
                pass
        self.tcp_socks[port] = None
        self.reconnect_at[port] = time.time() + 1.0
        print(f"  [-] disconnected tcp:{port}, will reconnect", flush=True)

    def stop(self):
        self.running = False
        for s in self.tcp_socks.values():
            if s:
                s.close()
        self.udp.close()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("ports", nargs="+", type=int)
    ap.add_argument("--out", type=int, default=14550)
    args = ap.parse_args()

    r = Router(args.ports, args.out)
    try:
        r.run()
    except KeyboardInterrupt:
        pass
    finally:
        r.stop()

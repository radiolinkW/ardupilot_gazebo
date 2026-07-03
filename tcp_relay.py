#!/usr/bin/env python3
"""
TCP 中继：保持 SITL 串口连接持久，防止 SITL 因 MAVProxy 断连而崩溃。

用法:
  python3 tcp_relay.py <upstream_host> <upstream_port> <listen_port>

  - 监听 listen_port，接受 MAVProxy 连接
  - 连接 upstream_host:upstream_port (SITL)
  - 双向转发数据
  - 上游断连时自动重连，下游断连时保持上游连接
"""

import socket
import sys
import threading
import time
import signal

UPSTREAM_HOST = sys.argv[1] if len(sys.argv) > 1 else "127.0.0.1"
UPSTREAM_PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 5760
LISTEN_PORT = int(sys.argv[3]) if len(sys.argv) > 3 else 5761

running = True

def relay(src, dst, name):
    """单向转发"""
    while running:
        try:
            data = src.recv(4096)
            if not data:
                print(f"[relay] {name} 连接关闭")
                return
            dst.sendall(data)
        except socket.timeout:
            continue
        except (ConnectionResetError, BrokenPipeError, OSError) as e:
            print(f"[relay] {name} 错误: {e}")
            return

def handle_client(client_sock):
    """处理下游客户端 (MAVProxy)"""
    global running
    upstream = None
    while running:
        try:
            # 连接上游 (SITL)
            print(f"[relay] 连接上游 {UPSTREAM_HOST}:{UPSTREAM_PORT}...")
            upstream = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            upstream.settimeout(1.0)
            upstream.connect((UPSTREAM_HOST, UPSTREAM_PORT))
            print(f"[relay] 已连接上游")

            # 双向转发
            t1 = threading.Thread(target=relay, args=(upstream, client_sock, "up→down"), daemon=True)
            t2 = threading.Thread(target=relay, args=(client_sock, upstream, "down→up"), daemon=True)
            t1.start()
            t2.start()

            t1.join()
            t2.join()
            break
        except (ConnectionRefusedError, OSError) as e:
            print(f"[relay] 上游连接失败: {e}, 1秒后重试...")
            time.sleep(1)
        finally:
            if upstream:
                upstream.close()

    client_sock.close()
    print("[relay] 客户端断开")


def main():
    global running

    def signal_handler(sig, frame):
        print("\n[relay] 收到退出信号")
        running = False
        sys.exit(0)

    signal.signal(signal.SIGINT, signal_handler)
    signal.signal(signal.SIGTERM, signal_handler)

    print(f"[relay] 启动: 监听 0.0.0.0:{LISTEN_PORT} → {UPSTREAM_HOST}:{UPSTREAM_PORT}")

    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("0.0.0.0", LISTEN_PORT))
    server.listen(5)
    server.settimeout(1.0)

    while running:
        try:
            client, addr = server.accept()
            print(f"[relay] 客户端连接: {addr}")
            t = threading.Thread(target=handle_client, args=(client,), daemon=True)
            t.start()
        except socket.timeout:
            continue

    server.close()

if __name__ == "__main__":
    main()

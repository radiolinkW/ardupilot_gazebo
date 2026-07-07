#!/usr/bin/env python3
"""Bidirectional MAVLink relay with auto-reconnect: tcp_relay.py <tcp_port> <udp_port>"""
import socket, threading, time, sys, select

tcp_port = int(sys.argv[1])
udp_port = int(sys.argv[2])

# Shared UDP socket — binds to udp_port so QGC can send data back
udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
udp.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
udp.bind(("127.0.0.1", udp_port))
udp.settimeout(0.1)

def connect_tcp():
    """Connect to SITL TCP with retry"""
    while True:
        try:
            tcp = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            tcp.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            tcp.connect(("127.0.0.1", tcp_port))
            tcp.settimeout(0.1)
            return tcp
        except (ConnectionRefusedError, OSError):
            time.sleep(1)

print(f"Relay tcp:{tcp_port}↔udp:{udp_port}", flush=True)

tcp = connect_tcp()

while True:
    try:
        # Use select to handle both directions
        readable, _, _ = select.select([tcp, udp], [], [], 0.5)

        for sock in readable:
            if sock is tcp:
                data = tcp.recv(65536)
                if not data:
                    raise ConnectionResetError("TCP closed")
                udp.sendto(data, ("127.0.0.1", udp_port))
            elif sock is udp:
                data, _ = udp.recvfrom(65536)
                if data and tcp:
                    try:
                        tcp.send(data)
                    except:
                        pass

    except (ConnectionResetError, BrokenPipeError, OSError) as e:
        print(f"  TCP {tcp_port} disconnected ({e}), reconnecting...", flush=True)
        try: tcp.close()
        except: pass
        tcp = connect_tcp()
        print(f"  TCP {tcp_port} reconnected", flush=True)

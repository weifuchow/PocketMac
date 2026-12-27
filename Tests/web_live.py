"""Compare the running Web host to the project and time existing WebSocket endpoints.

Use the Mac's own LAN address for the second probe. Never pair, request frames or post inputs.
"""
import argparse
import base64
import http.client
from contextlib import closing
import ipaddress
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import statistics
import time

PROJECT = Path(__file__).resolve().parents[1]

def local_addresses():
    # Only the Mac's own hardware interfaces, never other devices on the LAN.
    addresses = set()
    physical = False
    for line in subprocess.check_output(["/sbin/ifconfig"],text=True).splitlines():
        if line and not line[0].isspace():
            physical = bool(re.match(r"en[0-9]+:",line))
        fields = line.split()
        if physical and len(fields)>=2 and fields[0]=="inet":
            address = ipaddress.IPv4Address(fields[1])
            if address.is_private and not address.is_link_local and not address.is_loopback:
                addresses.add(str(address))
    return addresses

def probe(host,root):
    assert ipaddress.IPv4Address(host).is_private
    page,ws = (48765,48767) if host=="127.0.0.1" else (48766,48768)
    origin=f"http://{host}:{page}"
    assets = [("/","index.html"),("/web.js","web.js"),("/touch.js","touch.js"),("/keyboard.js","keyboard.js"),("/web.css","web.css")]
    if (root/"pocketmac.png").exists():
        assets.append(("/pocketmac.png","pocketmac.png"))
    for url,name in assets:
        with closing(http.client.HTTPConnection(host,page,timeout=4)) as c:
            c.request("GET",url)
            res=c.getresponse()
            assert res.status == 200 and res.read()==(root/name).read_bytes(),(host,url)
            assert res.getheader("Cache-Control")=="no-store"
            assert f"ws://{host}:{ws}" in res.getheader("Content-Security-Policy")
    with socket.create_connection((host,ws),timeout=4) as sock:
        key=base64.b64encode(os.urandom(16)).decode()
        sock.sendall((f"GET / HTTP/1.1\r\nHost: {host}:{ws}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\nOrigin: {origin}\r\n"
            "Sec-WebSocket-Protocol: pocketmac.v1\r\n\r\n").encode())
        with sock.makefile("rb") as incoming:
            assert incoming.readline().startswith(b"HTTP/1.1 101 ")
            while incoming.readline() not in (b"\r\n", b""): pass
            stats=[]
            for i in range(40):
                payload=json.dumps(dict(op="ping",at=i)).encode()
                mask=os.urandom(4)
                request=bytes((129,128 | len(payload)))+mask+bytes(c ^ mask[j%4] for j,c in enumerate(payload))
                before=time.perf_counter()
                sock.sendall(request)
                kind,n=incoming.read(2)
                assert kind==129 and n<126
                m=json.loads(incoming.read(n))
                stats.append((time.perf_counter()-before)*1000)
                assert m=={'type':'pong','at':i}
            print(f"{origin} {len(assets)} assets match, 40 WebSocket pings, median {statistics.median(stats):.2f} ms, p95 {sorted(stats)[37]:.2f} ms, max {max(stats):.2f} ms")
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--installed",action="store_true",help="compare with the installed bundle, independent of staged changes")
    parser.add_argument("--auto",action="store_true",help="check the active LAN listener on this Mac")
    parser.add_argument("hosts",nargs="*")
    args=parser.parse_args()
    root=PROJECT/("PocketMac-Web.app/Contents/Resources" if args.installed else "DesktopWeb/Client")
    probe("127.0.0.1",root)
    if args.hosts or args.auto:
        addresses=local_addresses()
        if set(args.hosts)-addresses:
            parser.error("请指定这台 Mac 本机物理网卡上的局域网 IPv4 地址。")
        if args.hosts:
            for host in args.hosts:probe(host,root)
        else:
            for host in sorted(addresses):
                try:
                    probe(host,root)
                    return
                except ConnectionRefusedError:
                    continue
            raise SystemExit("没有找到已开启的局域网服务，请检查 Mac 面板上的局域网地址。")

if __name__=="__main__":main()

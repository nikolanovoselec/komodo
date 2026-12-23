#!/usr/bin/env python3
"""Passive Ethernet header counters. No attachment, packet injection or packet storage."""
import collections
import datetime
import ipaddress
import json
import os
import socket
import struct
import time

IFACE = 'eth0'
STATE = '/var/lib/host-flow-observer'
INTERVAL = 10
LIMIT = 700
PORTS = {22:'ssh', 53:'dns', 80:'http', 443:'https', 445:'smb', 2049:'nfs',
         7007:'dozzle', 8096:'emby', 8120:'komodo', 8181:'tautulli',
         32400:'plex', 45876:'beszel'}


def header(b, info):
    if len(b) < 14: return None
    eth = int.from_bytes(b[12:14], 'big'); i = 14
    for _ in range(2):
        if eth not in (0x8100, 0x88a8): break
        if len(b) < i+4: return None
        eth = int.from_bytes(b[i+2:i+4], 'big'); i += 4
    if eth == 0x800 and len(b) >= i+20:
        region=b[i:i+20]; size=(region[0]&15)*4
        if size<20: return None
        frag = int.from_bytes(region[6:8], 'big') & 0x1fff
        p = region[9]; src=region[12:16]; dst=region[16:20]; off=i+size
    elif eth == 0x86dd and len(b) >= i+40:
        p=b[i+6]; src=b[i+8:i+24]; dst=b[i+24:i+40]; off=i+40; frag=False
    else:
        return None
    app = ''
    if p in (6,17) and not frag and len(b)>=off+4:
        a, z=struct.unpack_from('!HH', b, off)
        app=PORTS.get(z) or PORTS.get(a) or 'other'
    if not app:
        app={1:'icmp',58:'icmpv6'}.get(p, 'other')
    direct='out' if info[2] == socket.PACKET_OUTGOING else 'in'
    return direct, 'ipv4' if eth==0x800 else 'ipv6', str(ipaddress.ip_address(dst if direct=='out' else src)), p, app


def flush(totals, ports, peers, start, lost):
    now=datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='seconds')
    data={'utc':now,'host':socket.gethostname().split('.')[0], 'interface':IFACE,
          'seconds':round(time.monotonic()-start,2), 'packets':sum(totals.values()),
          'directions':dict(totals), 'services':dict(ports), 'socket_drops':lost,
          'top_peers':[{'direction':k[0],'family':k[1],'peer':k[2], 'protocol':k[3],
                        'service':k[4], 'packets':count} for k,count in peers.most_common(32)]}
    tmp=os.path.join(STATE,'.latest.tmp')
    with open(tmp,'w',encoding='utf-8') as f:
        json.dump(data,f,separators=(',',':')); f.write('\n')
    os.replace(tmp,os.path.join(STATE,'latest.json'))
    # Bounded local history, no packet bytes. Private service-owned files only.
    path=os.path.join(STATE,'history.jsonl')
    if os.path.exists(path) and os.path.getsize(path)>=2_000_000:
        os.replace(path,path+'.previous')
    with open(path,'a',encoding='utf-8') as f:
        f.write(json.dumps(data,separators=(',',':'))+'\n')


def main():
    os.umask(0o077)
    s=socket.socket(socket.AF_PACKET,socket.SOCK_RAW,socket.htons(3))
    s.setsockopt(socket.SOL_SOCKET,socket.SO_RCVBUF,1_048_576)
    s.bind((IFACE,0));s.settimeout(.5)
    start=time.monotonic(); tot=collections.Counter(); apps=collections.Counter(); peers=collections.Counter()
    while True:
        try:
            b,info=s.recvfrom(96)
            row=header(b,info)
            if row:
                tot[row[0]]+=1;apps[row[4]]+=1
                if row in peers or len(peers)<LIMIT:peers[row]+=1
        except TimeoutError: pass
        if time.monotonic()-start >= INTERVAL:
            drops=struct.unpack('II',s.getsockopt(263,6,8))[1]
            flush(tot,apps,peers,start,drops)
            start=time.monotonic();tot.clear();apps.clear();peers.clear()


if __name__=='__main__': main()

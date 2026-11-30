# Slow AF_PACKET frame generator for smoke tests only (where pktgen is missing).
# Usage: gen_py.py IFACE SIZE PPS SECONDS DST_MAC SRC_IP DST_IP   (PPS 0 = no limit)
import socket, struct, sys, time
ifc, size, pps, secs, dmac, sip, dip = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), float(sys.argv[4]), *sys.argv[5:8]
s = socket.socket(socket.AF_PACKET, socket.SOCK_RAW); s.bind((ifc, 0))
smac = open(f"/sys/class/net/{ifc}/address").read().strip()
plen = size - 4 - 14 - 20 - 8                      # FCS is added on the wire
assert plen >= 0, "frame too small"
ip = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 28 + plen, 0, 0, 64, 17, 0, socket.inet_aton(sip), socket.inet_aton(dip))
frame = bytes.fromhex(dmac.replace(":", "")) + bytes.fromhex(smac.replace(":", "")) + b"\x08\x00" + ip + struct.pack("!HHHH", 9, 9, 8 + plen, 0) + bytes(plen)
assert len(frame) == size - 4
end, gap, n = time.time() + secs, (1.0 / pps if pps else 0), 0
while time.time() < end:
    s.send(frame); n += 1
    if gap: time.sleep(gap)

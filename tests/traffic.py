# [en] Injects frames into router port eth1 (QEMU UDP socket :5000) and counts what comes out of eth2 (QEMU sends to :5003)
# [pt] Injeta frames na porta eth1 do roteador (socket UDP do QEMU :5000) e conta o que sai na eth2 (o QEMU envia para :5003)
# Usage/Uso: traffic.py <duration_s> <initial_delay_s>
import socket,time,sys
dur=float(sys.argv[1]); delay=float(sys.argv[2])
frame=b'\xff'*6+b'\x52\x54\x00\xaa\xbb\xcc'+b'\x08\x00'+b'\x45'+b'\x00'*45
tx=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); tx.bind(('127.0.0.1',5001))
rx=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); rx.bind(('127.0.0.1',5003)); rx.setblocking(False)
time.sleep(delay); sent=got=0; t=time.time()
while time.time()-t<dur:
    tx.sendto(frame,('127.0.0.1',5000)); sent+=1
    try:
        while True: rx.recv(2048); got+=1
    except BlockingIOError: pass
    time.sleep(0.01)
print("TRAFFIC sent=%d received_on_port1=%d"%(sent,got)); sys.stdout.flush()

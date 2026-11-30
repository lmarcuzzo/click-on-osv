//VNF_HEADER
//VNF_VERSION: 2.0
//VNF_ID:9196f99f-2270-48f4-a814-57206e658d24
//VNF_PROVIDER:UFSM
//VNF_NAME: Static Router
//VNF_RELEASE_DATE:2026-11-30 00-00-00
//VNF_RELEASE_VERSION:2.0
//VNF_RELEASE_LIFESPAN:2027-11-30 00-00
//VNF_DESCRIPTION: Static Router between two /24 networks

// [en] Static IP router between 192.168.121.0/24 (eth1, router 192.168.121.1) and
//      192.168.122.0/24 (eth2, router 192.168.122.1). The router's MACs are read from
//      eth1/eth2 when the function loads (2017 hard-coded VirtualBox MACs).
//      2026: TTL is decremented (DecIPTTL); packets whose TTL expires are counted
//      in ttl_expired.count and dropped (2017 forwarded them with the TTL unchanged).
// [pt] Roteador IP estatico entre 192.168.121.0/24 (eth1, roteador 192.168.121.1) e
//      192.168.122.0/24 (eth2, roteador 192.168.122.1). Os MACs do roteador sao lidos
//      da eth1/eth2 ao carregar a funcao (em 2017 eram MACs fixos do VirtualBox).
//      2026: o TTL e decrementado (DecIPTTL); pacotes com TTL expirado sao contados em
//      ttl_expired.count e descartados (em 2017 eram encaminhados com o TTL inalterado).

net0in :: FromOSvDevice(eth1);
net0out :: ToOSvDevice(eth1);

net1in :: FromOSvDevice(eth2);
net1out :: ToOSvDevice(eth2);

c0 :: Classifier(12/0806 20/0001,   // ARP request
                 12/0806 20/0002,   // ARP reply
                 12/0800,           // IP
                 -);
c1 :: Classifier(12/0806 20/0001,
                 12/0806 20/0002,
                 12/0800,
                 -);

c0[3] -> Discard;
c1[3] -> Discard;

net0in -> [0]c0;
net1in -> [0]c1;

// ARP
arpq0 :: ARPQuerier(192.168.121.1, eth1);
arpq1 :: ARPQuerier(192.168.122.1, eth2);

t :: Tee(2);
c0[1] -> t;
c1[1] -> t;
t[0] -> [1]arpq0;
t[1] -> [1]arpq1;

arpq0 -> net0out;
arpq1 -> net1out;

arpr0 :: ARPResponder(192.168.121.1 eth1);
arpr1 :: ARPResponder(192.168.122.1 eth2);
c0[0] -> arpr0 -> net0out;
c1[0] -> arpr1 -> net1out;

rt :: StaticIPLookup(
	192.168.121.0/24 0,
	192.168.122.0/24 1);

ip :: Strip(14) -> CheckIPHeader(INTERFACES 192.168.121.1/24 192.168.122.1/24) -> [0]rt;
c0[2] -> ip;
c1[2] -> ip;

ttl_expired :: Counter -> Discard;

rt[0] -> DropBroadcasts -> dt0 :: DecIPTTL -> FixIPSrc(192.168.121.1) -> [0]arpq0;
rt[1] -> DropBroadcasts -> dt1 :: DecIPTTL -> FixIPSrc(192.168.122.1) -> [0]arpq1;
dt0[1] -> ttl_expired;
dt1[1] -> ttl_expired;

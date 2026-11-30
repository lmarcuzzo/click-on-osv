//VNF_HEADER
//VNF_VERSION: 2.0
//VNF_ID:d518ab40-9270-432a-bfc9-929a5c6ec019
//VNF_PROVIDER:UFSM
//VNF_NAME: Shaper
//VNF_RELEASE_DATE:2026-11-30 00-00-00
//VNF_RELEASE_VERSION:2.0
//VNF_RELEASE_LIFESPAN:2027-11-30 00-00
//VNF_DESCRIPTION: Limits UDP packet rate

// [en] Limits UDP from eth1 to eth2 to at most 500 packets/s; other IP and ARP pass.
//      Traffic from eth2 to eth1 is not shaped.
// [pt] Limita o UDP da eth1 para a eth2 a no maximo 500 pacotes/s; o resto do IP e o
//      ARP passam. O trafego da eth2 para a eth1 nao e limitado.

in0 :: FromOSvDevice(eth1);
out0 :: ToOSvDevice(eth1);

in1 :: FromOSvDevice(eth2);
out1 :: ToOSvDevice(eth2);

cw :: Classifier(
    12/0806, //ARP to cw[0]
    12/0800, //IP to cw[1]
    -        //Everything else is discarded
);

f :: IPClassifier(
    udp,     //UDP Packets to f[0]
    -        //Everything else pass-through
);

spl :: RatedSplitter(500); //At most 500 pkt/s on output 0, the rest on output 1

in0 -> cw;                               //in0 goes to classifier

cw[0] -> CheckARPHeader(14) -> out1;     //ARP packets pass-through
cw[1] -> CheckIPHeader(14) -> f;         //IP packets to IP classifier
cw[2] -> Discard;                        //Neither IP nor ARP: dropped

f[0] -> spl;                             //UDP packets go to the splitter
f[1] -> out1;

spl[0] -> out1;
spl[1] -> over_rate :: Counter -> Discard;

in1 -> out0;                             //eth2 pass-through to eth1

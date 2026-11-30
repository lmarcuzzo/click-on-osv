//VNF_HEADER
//VNF_VERSION: 2.0
//VNF_ID:b69c308a-9bde-459a-b171-fed5621ce46d
//VNF_PROVIDER:UFSM
//VNF_NAME:Stateless Firewall
//VNF_RELEASE_DATE:2026-11-30 00-00-00
//VNF_RELEASE_VERSION:2.0
//VNF_RELEASE_LIFESPAN:2027-11-30 00-00
//VNF_DESCRIPTION: Example stateless firewall

// [en] Simple stateless firewall, based on the ClickOS stateless firewall.
//      Rules apply only to traffic entering eth1 (towards eth2): ARP and TCP pass,
//      ICMP and everything else is dropped. Traffic from eth2 to eth1 is not filtered.
//      Drops are counted (handlers drop_nonip.count, drop_icmp.count, drop_other.count)
//      instead of printed, so the data path never writes to the console.
// [pt] Firewall stateless simples, baseado no firewall stateless do ClickOS.
//      As regras valem so para o trafego que entra na eth1 (rumo a eth2): ARP e TCP
//      passam, ICMP e o resto sao descartados. O trafego da eth2 para a eth1 nao e filtrado.
//      Os descartes sao contados (handlers drop_nonip.count, drop_icmp.count,
//      drop_other.count) em vez de impressos, para o caminho dos dados nunca escrever no console.

in0 :: FromOSvDevice(eth1);
out0 :: ToOSvDevice(eth1);

in1 :: FromOSvDevice(eth2);
out1 :: ToOSvDevice(eth2);

//L2 Classifier
cw :: Classifier(
    12/0806, //ARP to cw[0]
    12/0800, //IP to cw[1]
    -        //Everything else is discarded
);
//IP Classifier
f :: IPClassifier(
    icmp,    //ICMP Packets to f[0]
    tcp,     //TCP Packets to f[1]
    -        //Everything else is discarded
);

in0 -> cw;                                  //in0 goes to classifier
cw[0] -> CheckARPHeader(14) -> out1;        //ARP packets pass-through
cw[1] -> CheckIPHeader(14) -> f;            //IP packets to IP classifier
cw[2] -> drop_nonip :: Counter -> Discard;  //Neither IP nor ARP: dropped

f[0] -> drop_icmp :: Counter -> Discard;    //ICMP packets are dropped
f[1] -> out1;                               //TCP packets pass to eth2
f[2] -> drop_other :: Counter -> Discard;
in1 -> out0;                                //eth2 pass-through to eth1

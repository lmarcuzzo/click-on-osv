// [en] Functional test: forward eth1 <-> eth2 through the OSv-native elements
//      and print counters every 2 s.
// [pt] Teste funcional: encaminha eth1 <-> eth2 pelos elementos nativos do OSv
//      e imprime contadores a cada 2 s.
in1 :: FromOSvDevice(eth1); out1 :: ToOSvDevice(eth1);
in2 :: FromOSvDevice(eth2); out2 :: ToOSvDevice(eth2);
in1 -> c12 :: Counter -> out2;
in2 -> c21 :: Counter -> out1;
Script(TYPE ACTIVE, print "native fwd up: eth1 mac=" $(in1.mac) " eth2 mac=" $(in2.mac),
       label l, wait 2s,
       print "fwd eth1->eth2=" $(c12.count) " eth2->eth1=" $(c21.count) " drop=" $(in1.dropped), goto l);

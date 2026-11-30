// [en] Functional test: Click resolves OSv interface names to addresses at
//      configuration time (eth1 -> MAC of eth1), so functions need no
//      hard-coded MACs.
// [pt] Teste funcional: o Click resolve nomes de interface do OSv para
//      enderecos ao carregar a configuracao (eth1 -> MAC da eth1), entao as
//      funcoes nao precisam de MACs fixos.
e1 :: EtherEncap(0x0800, eth1, ff:ff:ff:ff:ff:ff);
e2 :: EtherEncap(0x0800, eth2:eth, ff:ff:ff:ff:ff:ff);
Idle -> e1 -> Discard;
Idle -> e2 -> Discard;
Script(TYPE ACTIVE, print "addrinfo eth1=" $(e1.src) " eth2=" $(e2.src), stop);

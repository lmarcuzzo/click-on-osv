//VNF_HEADER
//VNF_VERSION: 2.0
//VNF_ID:b69c308a-9bde-459a-b171-fed5621cd46d
//VNF_PROVIDER:UFSM
//VNF_NAME:Simple DHCP Server
//VNF_RELEASE_DATE:2026-11-30 00-00-00
//VNF_RELEASE_VERSION:2.0
//VNF_RELEASE_LIFESPAN:2027-11-30 00-00
//VNF_DESCRIPTION: Implements a simple DHCP server

// [en] Simple DHCP server on eth1: offers addresses 192.168.10.5-245/24, router
//      192.168.10.1. The server's MAC is read from eth1 when the function loads
//      (no hard-coded MAC). Based on the click-packages dhcp server.click.
//      Message types are counted (handlers discover.count, request.count,
//      release.count, other.count) instead of printed.
// [pt] Servidor DHCP simples na eth1: oferece 192.168.10.5-245/24, roteador
//      192.168.10.1. O MAC do servidor e lido da eth1 ao carregar a funcao (sem MAC
//      fixo). Baseado no server.click do pacote dhcp do click-packages.
//      Os tipos de mensagem sao contados (handlers discover.count, request.count,
//      release.count, other.count) em vez de impressos.
// See/veja https://github.com/kohler/click-packages/issues/2

input :: FromOSvDevice(eth1);
output :: ToOSvDevice(eth1);

// Server MAC (interface), server IP, netmask, lease range, router.
// 2017 passed the subnet (192.168.10.0) as MASK; fixed to 255.255.255.0.
lease :: LeasePool(eth1, 192.168.10.2, 255.255.255.0,
                   START 192.168.10.5, END 192.168.10.245, ROUTER 192.168.10.1);

checker :: CheckDHCPMsg;
input -> CheckIPHeader(14) -> CheckUDPHeader -> checker;
checker[1] -> Discard();              // not a DHCP message

classifier :: DHCPClassifier(discover, request, release, -);
checker[0] -> classifier;

classifier[0] -> discover :: Counter -> offer :: DHCPServerOffer(lease) -> output;
classifier[1] -> request :: Counter -> ack :: DHCPServerACKorNAK(lease) -> output;
classifier[2] -> release :: Counter -> rel :: DHCPServerRelease(lease);
classifier[3] -> other :: Counter -> Discard;

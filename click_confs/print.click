//VNF_HEADER
//VNF_VERSION: 2.0
//VNF_ID:979eaf94-ad8c-4aef-90fa-c29189b42fde
//VNF_PROVIDER:UFSM
//VNF_NAME:Print
//VNF_RELEASE_DATE:2026-11-30 00-00-00
//VNF_RELEASE_VERSION:2.0
//VNF_RELEASE_LIFESPAN:2027-11-30 00-00
//VNF_DESCRIPTION: Print received packets
// [en] Debug function: prints every packet received on eth1 (to stderr, which the
//      click_plugin serves at /click_plugin/log). Slow by design.
// [pt] Funcao de depuracao: imprime cada pacote recebido na eth1 (no stderr, que o
//      click_plugin mostra em /click_plugin/log). Lenta por natureza.
FromOSvDevice(eth1) -> Print() -> Discard;

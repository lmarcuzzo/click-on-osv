//VNF_HEADER
//VNF_VERSION: 2.0
//VNF_ID:6adb06e8-2cfb-491a-bebd-f5cb87830b28
//VNF_PROVIDER:UFSM
//VNF_NAME:Forward
//VNF_RELEASE_DATE:2026-11-30 00-00-00
//VNF_RELEASE_VERSION:2.0
//VNF_RELEASE_LIFESPAN:2027-11-30 00-00
//VNF_DESCRIPTION: Forward between two ports
// [en] Router ports are OSv interfaces: eth1 (was DPDK port 0) and eth2 (port 1).
// [pt] As portas do roteador sao interfaces do OSv: eth1 (antiga porta DPDK 0) e eth2 (porta 1).
FromOSvDevice(eth1) -> ToOSvDevice(eth2);
FromOSvDevice(eth2) -> ToOSvDevice(eth1);

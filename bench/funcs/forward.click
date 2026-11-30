//VNF_HEADER
//VNF_VERSION: 2.0
//VNF_ID:0fc30d88-27a4-41ee-9910-745a1dbe443a
//VNF_PROVIDER:UFSM
//VNF_NAME:Benchmark Forward
//VNF_RELEASE_DATE:2026-11-30 00-00-00
//VNF_RELEASE_VERSION:2.0
//VNF_RELEASE_LIFESPAN:2027-11-30 00-00
//VNF_DESCRIPTION: Forward in both directions with no processing

// Benchmark forwarder: both directions, no processing (RFC 2544 DUT as in
// the 2017 paper; bidirectional so that ping/iperf3 replies come back).
in1 :: FromOSvDevice(eth1) -> out2 :: ToOSvDevice(eth2);
in2 :: FromOSvDevice(eth2) -> out1 :: ToOSvDevice(eth1);

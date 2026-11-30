// Benchmark forwarder: both directions, no processing (RFC 2544 DUT as in
// the 2017 paper; bidirectional so that ping/iperf3 replies come back).
FromOSvDevice(eth1) -> ToOSvDevice(eth2);
FromOSvDevice(eth2) -> ToOSvDevice(eth1);

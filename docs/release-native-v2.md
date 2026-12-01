# Click on OSv: native v2

*Português: [release-native-v2.pt-BR.md](release-native-v2.pt-BR.md)*

Native v2 is the first optimization round of the native port (Click on OSv's own network stack, no DPDK). The previous state of the branches is kept as tag `osv-native-v1` in the three repositories.

| Repository | Branch | v1 (tag `osv-native-v1`) | v2 (tag `osv-native-v2`) |
|---|---|---|---|
| click-on-osv | `osv-native` | `abf8a96` | this commit |
| osv | `upstream-2026` | `8f536621` | `b004ebe5` |
| click | `osv-native` | `4bc80eac4` | `814e70e04` |

## Changes

**Correctness**
- TCP through Click failed: the router ports negotiated checksum/TSO offloads with the host, so frames carried partial checksums (the same problem ClickOS had in 2016, [sysml/clickos#33](https://github.com/sysml/clickos/issues/33)). New OSv boot option `--plain-iface`; the image boots with `--plain-iface=eth1,eth2`.
- `libosvnet` linked with `-z now` (a lazy symbol lookup where preemption is off aborted OSv).
- Capture stop could race a frame being queued (leaked frame, notify into a destroyed element); fixed.

**Data path (OSv `osvnet` + Click `osv` elements)**
- Back-pressure: when Click's receive ring is full, the driver's receive thread sleeps instead of taking frames from the NIC and dropping them; the host drops the excess at no guest cost.
- Zero-copy transmit: a frame received by `FromOSvDevice` and sent by `ToOSvDevice` unchanged goes back to the driver as the same mbuf.
- Lock-free receive ring (OSv's `ring_spsc`, the ring behind its net channels).
- Optional adaptive receive polling: `FromOSvDevice(ethN, POLL <µs>)` (new OSv `ifnet` hook `if_set_rx_poll`). Off by default.

**Benchmark kit (`bench/`)**: methodology after IM 2017, ISCC 2016 and AINA 2018 ([benchmark.md](benchmark.md)); DUTs `native`, `native-poll`, `dpdk2017`, `linux`; vhost threads on their own cores; two-thread pktgen; several kit fixes.

## Results (preliminary: 64 B frames, one repetition, one host)

| | native v1 | native v2 | 2017 DPDK image |
|---|---|---|---|
| Forwarding rate, generator at full speed | ~160 kpps | ~770–790 kpps (host ceiling) | ~800 kpps (host ceiling) |
| TCP, forward | failed | ~6.3 Gbit/s | ~2.1 Gbit/s* |
| VM exits per frame, 500 kpps | — | 0.33 (0.17 with `POLL 20`) | 0.06 |
| Host CPU with no traffic | — | 8% | 100% of a core (polling) |

\* measured before the kit fixes. Both images now stop at the host's ceiling (the output vhost thread); v1's number was also limited by the kit (vhost threads sharing the vCPU's core). Final numbers will come from the `quick` and `paper` profiles. Native v2 does not yet beat the 2017 DPDK image in throughput, and is far from ClickOS; the next round targets Click itself (batching and OSv-specific elements).

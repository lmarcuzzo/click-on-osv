# Click on OSv: benchmark

*Português: [benchmark.pt-BR.md](benchmark.pt-BR.md)*

The kit in [`bench/`](../bench) compares three ways of running the same Click functions on a KVM host:

| DUT | What it is | Click elements |
|---|---|---|
| `native` | this branch: OSv 2026 + Click master, Click attached to OSv's own network stack (no DPDK) | `FromOSvDevice` / `ToOSvDevice` |
| `native-poll` | the same image, with `FromOSvDevice(ethN, POLL 20)`: adaptive receive polling (20 µs window) | `FromOSvDevice` / `ToOSvDevice` |
| `dpdk2017` | the 2017 image (OSv + DPDK 2.1, virtio PMD), the platform of the IM 2017 paper | `FromDPDKDevice` / `ToDPDKDevice` |
| `linux` | Ubuntu Server 24.04 VM with Click userlevel built from the same Click commit as `native` | `FromDevice` / `ToDevice` (AF_PACKET) |

The goal is to answer: how fast is the native port compared with the 2017 DPDK version and with a plain Linux VM, and what does it cost in boot time, memory and host CPU.

## Methodology

The tests follow the three papers that evaluated this platform or its ancestors (PDFs are not in the repository):

- **IM 2017** (Marcuzzo et al., *Click-on-OSv: A Platform for Running Click-based Middleboxes*): throughput of a forwarding function by frame size, RFC 2544 style, sender and receiver connected to the DUT through bridges, one dedicated core and 192 MB per VM.
- **ISCC 2016** (Bondan et al., ClickOS, CoreOS and OSv compared for NFV management): boot time, response time and memory consumption as the number of instances grows (1 to 128).
- **AINA 2018** (Tavares et al., *NIEP*): Click-on-OSv VNFs (static router 1 core/192 MB, firewall) in chains, boot time of 2 to 16 instances booted in parallel, TCP throughput with iperf, 30 runs per point and 99% confidence intervals.

| Test | Measures | Based on | CSV |
|---|---|---|---|
| t1 | maximum forwarding rate (generator at full speed) and RFC 2544 zero-loss rate (binary search), by frame size 64..1500 B, `forward` and `router` | IM 2017, RFC 2544 | `t1_mfr.csv`, `t1_rfc.csv` |
| t2 | round-trip time (ping) through the DUT by frame size; mean, p50, p99 | ISCC 2016 (response time) | `t2_rtt.csv` |
| t3 | boot time of N VMs booted together: until the management plane answers and until Click runs; memory (PSS of the QEMU processes, drop of `MemAvailable`) | ISCC 2016, AINA 2018 | `t3_boot.csv`, `t4_mem.csv` |
| t4 | smallest guest memory that boots and forwards | ISCC 2016 (minimum resources) | `t4_minmem.csv` |
| t5 | TCP throughput (iperf3) through `forward`, `firewall` and `router` | AINA 2018 | `t5_tcp.csv` |
| t6 | chain of K = 1..4 DUTs: forwarding rate (64 and 1500 B) and TCP | AINA 2018 (service chains) | `t6_chain.csv` |
| t7 | host CPU of each DUT (QEMU threads + its vhost threads), idle and under fixed loads | new: shows the cost of DPDK busy polling | `t7_cpu.csv` |

Every repetition is one CSV row; [`bench/analyze.py`](../bench/analyze.py) computes means with Student t confidence intervals (95%, or 99% in the `paper` profile), writes `summary.md` and draws the plots (matplotlib).

### Topology

```
 netns cobA          br0            DUT 1            br1   ...   brK          netns cobB
 [ga]--veth--[ga-br]==(bridge)==[tap1a] eth1  eth2 [tap1b]==(bridge)== ... ==[gb-br]--veth--[gb]
```

- The generator and the receiver are two network namespaces of the host, `cobA` and `cobB`. Traffic goes `ga` → bridge → DUT `eth1` → Click → DUT `eth2` → bridge → `gb`; with K DUTs they are chained by K+1 bridges.
- Bridges have ageing 0: they flood like a hub, so the functions do not have to rewrite MAC addresses (the same setup as 2017).
- Each DUT also has `eth0` on QEMU user networking, used only for management: REST API (OSv, forwarded to `127.0.0.1:18000+j`) or ssh (Linux, `127.0.0.1:2200+j`). The function is loaded through it (`write_file` + `start` on OSv).
- Data NICs are virtio-net with vhost. Each DUT has 1 vCPU pinned to a host core (`DUT_CPU_LIST`) and its vhost threads pinned to another (`VHOST_CPU_LIST`; on the test host, the SMT sibling, so each DUT owns one physical core). The pktgen thread has its own physical core (`GEN_CPU`).
- DUT disks are qcow2 overlays of a copy of the image in `/dev/shm`, so a slow disk does not enter the boot times.

### Traffic

- **pktgen** (kernel module) in `cobA`: UDP port 9, a single flow, frame size S given with FCS (pktgen gets S−4). A UDP socket listens on port 9 in `cobB`, otherwise its kernel would answer each frame with ICMP and send traffic back through the DUT.
- Counters are the `tx_packets` of `ga` and the `rx_packets` of `gb`; 1 s is left for frames in flight.
- `router` uses addresses in two subnets (192.168.121.0/24 and 192.168.122.0/24) and frames addressed to the DUT's `eth1`; `forward` and `firewall` use 10.70.0.0/24.
- t1 does not run `firewall`: it lets only TCP pass, and pktgen sends UDP. t5 (TCP) covers it.
- **iperf3** for TCP, **ping** for RTT (payload S−46, so the frame is S bytes with FCS).

### Functions

[`bench/funcs/`](../bench/funcs) has the three functions written with the native elements. `func_for` in [`bench/lib.sh`](../bench/lib.sh) translates them for the other DUTs: `FromDPDKDevice(0|1)` and the NIC MACs for `dpdk2017` (2017 OSv cannot resolve interface names, defect N1 in [legacy-defects.md](legacy-defects.md)); `FromDevice(ethN, PROMISC true)` and `Queue -> ToDevice` for Linux.

### Profiles

| Profile | Use | Repetitions | Trial | Sizes | VMs in t3 |
|---|---|---|---|---|---|
| `smoke` | checks that the kit works; numbers mean nothing | 1 | 5 s | 64, 1500 | 1, 2 |
| `quick` | first look | 10 | 10 s | 64..1500 (7) | 1..8 |
| `paper` | final numbers (AINA 2018 rule: 30 runs, 99% CI) | 30 | 60 s | 64..1500 (7) | 1..32 |

## Running

On a Linux host with KVM, as root (bridges, taps, namespaces, pktgen):

```sh
sudo apt install qemu-system-x86 qemu-utils iperf3 ethtool python3-matplotlib cloud-image-utils
./build-rootless.sh                                  # images/click-on-osv.img (native)
bench/linux-dut/build.sh                             # bench/linux-dut/ubuntu-click.qcow2 (linux), no root
sudo IMG_DPDK2017=/path/to/2017.img bench/run.sh -p quick
```

- `-d "native dpdk2017 linux"` picks the DUTs, `-t "t1 t5"` the tests.
- The 2017 image is built from the `testes` branch ([rebuild-2026.md](rebuild-2026.md)); its path goes in `IMG_DPDK2017`.
- Results go to `bench/results/<date>-<profile>/`: raw CSV, `meta.txt` (kernel, QEMU, CPU, image hashes, repository commit), `profile.conf`, `summary.md` and PNG plots. `bench/analyze.py DIR` redoes the analysis.
- Consoles and QEMU logs of the DUTs stay in `/dev/shm/cobench` while it runs.
- Nothing else should load the host during a run; for stable numbers, fix the CPU frequency governor (`cpupower frequency-set -g performance`).

## Limits

- Everything runs on one host: the generator, the bridges and vhost compete for CPU with the DUTs (cores are pinned to reduce it). Absolute numbers depend on the host; the comparison between DUTs on the same host is what matters. Line-rate tests with physical 10 GbE NICs (and TRex) are future work.
- pktgen sends one flow; there is no traffic mix (IMIX).
- The 2017 paper used Xen; this kit uses KVM for all three DUTs.
- The `linux` DUT is a functional baseline, not a fast one: Click's userlevel `FromDevice`/`ToDevice` (AF_PACKET) are meant for compatibility, not speed, as the Click documentation says. Low packet rates there are expected; `FromDPDKDevice` was always faster.
- DPDK polls: in t7, `dpdk2017` uses its whole core even when idle, by design.

## Results

Pending: the `quick` and `paper` runs will be added here with the host description.

### Status of the first native version

The first native version does not outperform the 2017 DPDK image: in the preliminary runs (one repetition, 64 B frames, same host conditions) both forward about the same rate, and the native one still drops many frames inside the guest under overload. Neither comes close to ClickOS, which reported rates near the 10 Gbit/s line rate with its netmap/VALE data path on Xen (Martins et al., NSDI 2014). More optimization of the native data path is needed; the work done so far:

- the vhost threads of each DUT had inherited the vCPU's host core (`taskset` on QEMU), so the vCPU waited for the thread that moves its packets; the kit now gives them their own core (`VHOST_CPU_LIST`). This alone doubled the native rate (about 160 to 320 kpps) and is a property of the test setup, not of the platform;
- each data NIC has its own vhost thread; sharing one core, the two threads waited for each other. The kit now gives each NIC's thread its own core (two per DUT);
- back-pressure in `osvnet` (OSv side): when Click's ring is full, the driver's receive thread sleeps instead of taking frames from the NIC and dropping them, so the host drops the excess at no guest cost. Before, 71% of the frames the guest received under overload were dropped in Click's ring.

With these changes, in preliminary runs (64 B, one repetition) both the native and the 2017 image forward about 720 kpps, the limit of the single-threaded generator, the native one without loss; TCP through the native DUT went from 1.4 to about 6.2 Gbit/s. With two pktgen threads (`GEN_CPU_LIST`) the generator offers about 1.4 Mpps; both images then forward about 800 kpps, and the vhost thread of the output NIC is at about 100% in both cases: the ceiling is the host's output path, not the DUTs. Above it the DUTs can only be compared by CPU at fixed rates (t7). At 500 kpps both forward without loss; OSv's idle loop spins before halting, so under load the native vCPU looks busy like DPDK's poller, but it halts when there is no traffic.

- zero-copy transmit: a frame received by `FromOSvDevice` and sent by `ToOSvDevice` without Click replacing or sharing its buffer goes back to the driver as the same mbuf, instead of being copied into a new one. At 500 kpps the guest's non-idle CPU (samples outside OSv's idle loop) went from 62% to 56%; TCP about 6.4 Gbit/s.

- adaptive receive polling (`FromOSvDevice(ethN, POLL <µs>)`, DUT `native-poll`): after the receive ring empties, the driver keeps checking it for the window before it re-enables interrupts. VM exits per forwarded frame: 1.88 → 0.51 at 100 kpps, 0.33 → 0.17 at 500 kpps (20 µs window; 50 and 200 µs were no better); idle CPU unchanged (8%); RTT p50 equal or lower; TCP slightly higher. Under overload (above the host's ceiling) it forwards 8–13% less, since the polling thread competes with Click for the single vCPU.

Tried and dropped: notifying the host once per Click burst instead of once per frame (deferred kicks in OSv's virtio xmitter). It cut kicks by 20% (0.14 to 0.11 per frame at 500 kpps) but changed the output vhost CPU by about 3% and the rate not at all, so it was reverted; the native image's remaining host cost comes from interrupts (DPDK polls with interrupts off): 0.31 VM exits per frame against 0.06.

# Native OSv port: development log

*Português: [native-port-log.pt-BR.md](native-port-log.pt-BR.md)*

This log records, step by step, how Click on OSv was moved from the 2017 stack (OSv 2017 + DPDK 2.1 + Click 2017) to current upstream versions, with Click talking to the OSv network stack directly instead of through DPDK. It records what was decided and why, what was tried, what failed and how it was fixed. The previous state is documented in [rebuild-2026.md](rebuild-2026.md) (tag `testes-v1`).

## 1. Goal and constraints

- **Goal:** integrate Click with OSv's own network stack and drivers. DPDK was only a workaround in 2017: back then it was not possible to write a Click driver against the OSv stack, so DPDK's poll-mode driver was used instead.
- **Versions:** OSv `master` (cloudius-systems) and Click `master` (kohler/click). DPDK is dropped.
- **Contract:** what the system does must keep working; how it works inside may change completely:
  - the image boots; the first NIC gets an address by DHCP and carries management;
  - the other NICs are router ports;
  - the `click_plugin` REST API (version, running, start, stop, read_file, write_file, vnf_identification, metrics, log) on port 8000;
  - the web GUI and the console CLI;
  - Click's ControlSocket on port 8001;
  - the example functions (`click_confs`) keep doing the same job.
- **Freedom:** Click is the core and routing is the main goal. The example functions may be rewritten in the Click language (new element names), and the GUI, API and CLI adapt to the router, not the other way round.
- **Testing:** functional tests only, in QEMU without KVM. This host is Windows 10 22H2 with an AMD CPU, and WSL2 only offers nested virtualization on AMD from Windows 11 (checked: `Hyper-V: Nested features: 0x0`, no `svm` flag). Performance will be measured later on native Linux, possibly with 10 Gb NICs (see section 6).

## 2. Upstream survey (2026-11-29)

| Project | State | Consequence |
|---|---|---|
| OSv (cloudius-systems/osv) | active, master updated the same day; last release v0.57.0 (2022) | use `master` |
| DPDK | 26.11 | its EAL needs sysfs, hugetlbfs, VFIO/UIO and `/proc/self/pagemap`, none of which OSv has; the syuu1228 OSv port only exists for DPDK 2.1 and never went upstream |
| kohler/click | last commit 2022 (`9197a594b`) | base for the port, as chosen by the user |
| FastClick | active fork, modern DPDK | not used (user's choice) |

OSv still has `--maxnic`, the httpserver plugin system (`/usr/mgmt/plugins`), the `cli` module and the html5 GUI (osv-gui). It has no DPDK support and no `AF_PACKET` sockets.

## 3. How the OSv network path works (and where Click hooks in)

Read from `drivers/virtio-net.cc` and `bsd/sys/net/if_ethersubr.cc` at OSv `8f018e82`:

- **RX:** each virtio NIC has a polling thread (`net::receiver`, woken by interrupt). It turns vring buffers into an mbuf **without copying** (`packet_to_mbuf`), tries the net-channel fast path (TCP sockets only), then calls `ifp->if_input` (the BSD stack, `ether_input`).
- **TX:** the stack calls `ifp->if_transmit(ifp, m)`, and the driver queues the frame on the vring.
- `if_input` and `if_transmit` are function pointers in `struct ifnet` and can be swapped at run time.
- The FreeBSD `ng_ether_*` hooks are still in the code. The output hook is live; the input hook is under `#if 0`.
- With the default build (`conf_hide_symbols=0`) the kernel exports `ifunit_ref`, `if_rele`, `m_freem`, `m_devget`, `m_extadd`, `ifnet_byindex`, ... OSv runs the application and the kernel in one address space, so an application can use these directly.

Options considered (and the user's choice):

| | Approach | Chosen |
|---|---|---|
| A | Swap `if_input`/`if_transmit` of an interface; frames go to a queue drained by a Click task; zero-copy RX | yes |
| B | Poll-mode API in virtio-net (`rx_burst`/`tx_burst`, DPDK/netmap style) | later, if measurements call for it |
| C | Like Click's `bsdmodule`: `ToHost`/`FromHost` so Click can sit in the path of OSv's own traffic | yes |

Click's `bsdmodule` (FreeBSD kernel driver, unmaintained since 2015) has `FromDevice`, `ToDevice`, `ToHost` and `FromHost` built on the same `ifnet`/`ng_ether` hooks. Since the OSv stack comes from FreeBSD, it served as the model.

## 4. Design

### 4.1 `libosvnet` (OSv side, `osv/modules/click/`)

A small C API (`include/osvnet.h`) built against the kernel headers. Click includes only this header, never BSD kernel headers, which would clash with libc headers such as `<sys/*.h>`.

- `osvnet_open("eth1")`: takes a reference on the ifnet (`ifunit_ref`) and installs the two hooks. While nothing is captured, the hooks pass traffic through untouched.
- Two capture queues per interface:
  - `OSVNET_DEVICE_RX`: frames from the wire, taken from `if_input`;
  - `OSVNET_HOST_TX`: frames the OSv stack sends, taken from `if_transmit`.
- `osvnet_burst()` dequeues frames. Single-mbuf frames are handed out **zero-copy** (the pointer goes into the driver's buffer, and the cookie is the mbuf). Chained mbufs are copied into a contiguous buffer.
- `osvnet_device_tx()` sends to the NIC (original `if_transmit`); `osvnet_host_rx()` hands a frame to the stack (original `if_input`). Both copy, using `m_devget`.
- Queues are bounded rings protected by a mutex, because the host TX side can have several producer threads. A notify callback runs after each enqueue.
- `osvnet_on_termination()` wraps `osv::this_application::on_termination_request`, so Click needs no OSv headers for the `stop` request either.

### 4.2 Click elements (`click/elements/osv/`, group `osv`, enabled with `--enable-osv`)

| Element | Does | Ports |
|---|---|---|
| `FromOSvDevice(eth1)` | takes over RX of the NIC; pushes frames | 0 in / 1 push out |
| `ToOSvDevice(eth1)` | sends to the NIC | 1 agnostic in |
| `ToOSvHost(eth0)` | hands frames to the OSv stack | 1 agnostic in |
| `FromOSvHost(eth0)` | takes the frames the OSv stack sends | 0 in / 1 push out |

- Handlers: `count`, `bytes`, `errors`, `dropped`, `mac`, `mtu`, `ifindex`, `reset_counts`.
- The capture elements set the MAC header and the packet type annotations, like Click's `FromDevice`.
- **Threading:** the driver thread must not touch Click's scheduler. Each capture element owns an `eventfd` in Click's select loop. The driver thread's `notify()` writes it only when the element has armed it, that is, when its queue had run empty. The router thread then runs `selected()`, which reschedules the task. The task keeps running while frames are waiting. (The first version called `Task::reschedule()` from the driver thread and crashed; see 5.1.)
- **Zero-copy RX:** `Packet::make(data, len, destructor, cookie)`; the destructor calls `osvnet_frame_free(cookie)`, which frees the mbuf and gives the buffer back to the driver.
- **TX copies** for now, which is simpler and safe across threads. Zero-copy TX (`m_extadd` with a destructor that kills the Packet) is a later optimization.

### 4.3 NIC ownership

OSv now attaches all NICs (no `--maxnic`). The first NIC (`eth0`) is management; the other NICs are router ports: `eth1`, `eth2`, ..., up and without an IP address. They are visible in the REST network API, as agreed.

OSv starts DHCP on every interface, which would send OSv's own DHCPDISCOVER frames out of the router ports. A new boot option `--dhcp-iface=eth0` (comma separated, may repeat) limits DHCP to the listed interfaces (`loader.cc`, `core/dhcp.cc`, `include/osv/dhcp.hh`).

Router ports must also negotiate no offloads with the host. A second boot option, `--plain-iface=eth1,eth2`, does that (section 5.1, checksum offload).

### 4.4 Build integration

- The OSv module `click` (`modules/click/Makefile`) builds `libosvnet.so` and then Click itself, out of tree, from `CLICK_SRC` (default: `../click`, the click-on-osv submodule layout):
  - `configure --enable-userlevel --enable-user-multithread --enable-osv --enable-local --enable-wifi`;
  - `make elemlist`, then `make -C userlevel click LDFLAGS="-shared -L... -Wl,--no-as-needed -losvnet"`.
- `-shared` is passed to `make` only, not to `configure`, because configure's run-time tests must produce real executables.
- In Click:
  - `configure.in` gains the element group `osv` (`ELEMENTS_ARG_ENABLE(osv, ...)`), which needs `OSV_SDK`, defines `HAVE_OSV`, adds `-I$OSV_SDK/modules/click/include` and the `osv` provision;
  - `userlevel/click.cc` registers `osvnet_on_termination()` so that the `click_plugin` stop request ends the router (OSv applications get no signals).

## 5. Steps and results

| # | Step | Result |
|---|---|---|
| 1 | Build environment: Ubuntu 24.04 chroot (gcc 13, QEMU 8.2) in a user namespace, same method as for the 2017 build | ok |
| 2 | OSv master, untouched, `image=httpserver-html5-gui,cli` | builds; boots in TCG. Two composition problems seen: httpserver started twice ("Address in use") and the REST API answered 404 (API plugins not in the image). Both were fixed when the image was assembled (step 10, N2) |
| 3 | Click `osv-native` branch = kohler master + DHCP elements (cherry-pick of `55a9f63`) + `--enable-osv` + termination hook | done |
| 4 | `--dhcp-iface` in OSv | done; only `eth0` runs DHCP |
| 5 | `libosvnet` + module Makefile | done |
| 6 | Elements FromOSvDevice / ToOSvDevice / ToOSvHost / FromOSvHost | done |
| 7 | First boot test, eth1 to eth2 forwarding (`tests/confs/t_native_fwd.click`) | forwarding works, then crash (see 5.1) |
| 8 | Wake-up through eventfd | stable: 3946/3946 frames forwarded by Click in 40 s, idle when traffic stops |
| 9 | `httpserver-click_plugin` ported to the current `httpserver-api` (plugin entry point `httpserver_plugin_register_routes`), ControlSocket client and metrics rewritten (see [legacy-defects.md](legacy-defects.md), section 4) | builds |
| 10 | Image `image=cli,httpserver-click_plugin`; boot with `--dhcp-iface=eth0 /cli` | REST API of OSv and `/click_plugin/*` answer; GUI 404 until N2 was fixed, then `/dashboard/` 200 |
| 11 | Example functions migrated to `FromOSvDevice`/`ToOSvDevice` with interface names; `click -q` on each in OSv | all six load |
| 12 | Interface names instead of MACs (`ARPQuerier(ip, eth1)`) | failed ("SRC: parse error") until the OSv netlink fix N1; then `eth1` resolves to `52:54:00:00:00:10` |
| 13 | REST end to end (`tests/rest_client.sh`): write function, start, traffic, metrics, VNF id, stop, broken function, log | all pass: 1957/1958 frames forwarded, Net RX/TX 44% with `CLICK_LINK_SPEED_BPS=100000`, broken function reported in `/click_plugin/log` |

### 5.1 Problems found and fixes

- **`$(call quiet, ...)` split the link flags.** GNU make splits `$(call ...)` arguments on commas, and `-Wl,--no-as-needed` has one. Fix: keep the flags in a variable (`CLICK_LDFLAGS`).
- **Stale in-tree build of Click.** The 2017 build had been configured inside the source tree (`config.status`, objects). The new out-of-tree build picked them up through VPATH and failed (`ar: nameinfo.o: No such file`). Fix: `git clean -fdX` (ignored files only) in the Click checkout.
- **Crash: `Spinlock::release(): assertion "owner == click_current_processor()" failed`.** The first version called `Task::reschedule()` from the driver thread. That raced with `fast_reschedule()`, which is only safe on the task's own thread while it runs. Fix: the canonical Click userlevel pattern for external events, a file descriptor in Click's select loop:
  - the element owns an `eventfd`, registered with `add_select()`;
  - when its queue runs empty, the task *arms* an atomic flag and re-checks the queue (so no frame is lost between the check and the arming);
  - the producer's `notify()` writes the eventfd only if the flag is armed, so at most one write per empty-to-non-empty transition, not one per packet;
  - `selected()` runs on the router thread and calls `reschedule()`.
- **stderr not on the console (2017 problem): explained and gone.** The 2017 fork's `click.cc` always redirected stderr to `click_errors.txt` when built for OSv (`freopen`, commit `f4b869b`); OSv was not the cause. The native port redirects only when `CLICK_LOG_FILE` is set (the click_plugin sets it), so Click run from the command line prints its errors (`No such file or directory`, `unrecognized option`) on the console. Note that Click's `Script` statement `print >stderr` writes to a *file* named `stderr`, not to standard error.

- **Click could not resolve interface names to MAC addresses.** Click's `AddressInfo` reads interfaces with `getifaddrs()` and accepts `AF_PACKET` entries only if `sll_hatype == ARPHRD_ETHER`. musl's `getifaddrs()` builds them from netlink `RTM_NEWLINK`, and OSv's netlink put the BSD type `IFT_ETHER` (6) in `ifi_type`; 6 means `ARPHRD_IEEE802` on Linux. Fix in OSv: translate IFT to ARPHRD (N1 in legacy-defects.md).
- **`vnf_identification` returned every field as `"provider"`.** Own bug in the new plugin: a chained assignment `a = b = ""` of `json_element`s. Their copy assignment also copies the field name, so all fields were renamed. Fix: assign one by one.
- **Net metrics read 0** with test traffic (about 50 kbit/s is 0.005% of 1 Gbit/s). Not a bug, but it hid whether the computation was right. The link speed can now be set (`CLICK_LINK_SPEED_BPS`), which also solves A12; with 100 kbit/s the test traffic reads 44%.
- **Wrong attribution, corrected:** item C2 above was first blamed on OSv in `rebuild-2026.md`; the documents now point to the real cause.
- **TCP did not pass through Click (checksum offload; the same problem as ClickOS in 2016).** Ping and pktgen UDP went through, iperf3 TCP failed (benchmark t5); the 2017 DPDK image passed. OSv's virtio-net negotiated `GUEST_CSUM`, `GUEST_TSO4` and `GUEST_UFO`, so the host delivered TCP frames with a partial checksum (pseudo-header only, flag `NEEDS_CSUM`) and, with TSO traffic, 64 KB frames; OSv only marked them valid. Click forwarded them as they were and the receiver dropped them. In the other direction, OSv's own stack handed partial checksums and TSO frames to `FromOSvHost`. The 2017 image worked because the DPDK virtio PMD negotiates no offloads. The same symptom, with the same cause, was discussed with the ClickOS developers in 2016 ([sysml/clickos#33](https://github.com/sysml/clickos/issues/33)). Fix in OSv: boot option `--plain-iface` (`loader.cc`, `drivers/virtio-net.cc`); the listed NICs negotiate only MAC, MRG_RXBUF and STATUS, so the host completes and segments frames and OSv's stack computes its checksums (`if_hwassist` = 0). The image boots with `--plain-iface=eth1,eth2`; `eth0` keeps its offloads. The functional tests cannot see this (QEMU socket NICs have no offloads); benchmark t5 is the regression test.

### 5.2 GUI, CLI and packaging

| # | Step | Result |
|---|---|---|
| 14 | Web GUI from the user's osv-gui fork (Click tab), as a submodule of OSv (`modules/httpserver-html5-gui/osv-gui`, branch `osv-native`). The dashboard code was reviewed and fixed (G1 to G11 in legacy-defects.md) | Click tab works with the native plugin |
| 15 | Browser testing: headless Chromium through Playwright in the build chroot (`tests/gui_flow.py`, `tests/gui_shot.py`). A screenshot showed the example row overlapping the editor (G9) | after the fix, no overlap; flow "load example, Update NF, Stop NF" passes with no page errors |
| 16 | Example selector in the editor: lists `/click_confs` through OSv's file API and loads the chosen function into the editor (applied with Update NF) | done |
| 17 | `click` command in the console CLI (`osv/modules/cli/commands/click.lua`): status, start, stop, restart, log, metrics, show, list, load | done; tested on the serial console (`tests/cli_click.sh`) |
| 18 | click-on-osv: `build-rootless.sh` (Ubuntu 24.04 chroot, no root), `build.sh` (host with OSv dependencies), `tests/run-qemu.sh` (eth0 management, eth1/eth2 on UDP sockets, `-cpu max` without KVM), `tests/run-all.sh` | done |
| 19 | Clean-up of the new branches (section 6) | done |
| 20 | Clean clone from GitHub, build and all tests | see section 7 |

Problems found in this phase:

- **Playwright waits.** `networkidle` never happens because the GUI polls all the time; wait for `load` and for specific elements. `<option>` elements never count as visible, so wait for `state="attached"`.
- **The editor layout (G9).** The box header floats. The textarea started behind it and was pushed down by it, so it overflowed its row, and the row below was drawn on top of it. Fix: clear the float and lay the box out as a flex column.
- **Upstream GUI bug found by the browser test:** `BatchRequests.reject` used an undefined `err`, so a failed batch threw `err is not defined` instead of reporting the error.
- **Build from a clean clone failed: `--enable-osv requires OSV_SDK`.** The development workspace hid it. In a fresh clone, file timestamps are arbitrary, and `configure.in` came out newer than `configure`. Click's Makefile then reran the host's autoconf (2.71) and `configure` through `config.status`, and that second run did not have `OSV_SDK`. Fixes:
  - in Click, `OSV_SDK` is now a precious variable (`AC_ARG_VAR`), so `config.status --recheck` keeps it;
  - the OSv module calls Click's make with `AUTOCONF=:` and with `OSV_SDK` set, so the committed `configure` is never regenerated.

  Checked by touching `configure.in` before a build, and then with a new clean clone (section 7).

## 6. Clean-up

The old code stays on the 2017 branches and tags (`master`, `testes`, `testes-v1`), which were not changed. No repository was deleted or renamed, so links into them keep working. On the new branches:

- **click-on-osv `osv-native`:**
  - the `osv-dpdk` submodule is gone, and the repository [lmarcuzzo/osv-dpdk](https://github.com/lmarcuzzo/osv-dpdk) is only needed by the 2017 version;
  - the 2017 binaries are gone: `images/click-on-osv.img` and `.ova` (DPDK build) and `click-on-osv.qemu`. The image is now a build output and is not committed, because each build would add about 20 MB to the history (B5);
  - the DPDK build instructions are replaced.
- **click `osv-native`:**
  - the upstream `elements/local` elements that the 2017 DHCP commit had deleted are restored (C7);
  - the generated `dhcp-uelem.*` and `dhcp-umain.cc` files are removed;
  - `configure` is regenerated with autoconf 2.69, the version upstream uses, so it differs from upstream only in the `osv` parts;
  - upstream's GitHub Actions workflows (`.github/workflows`) are removed. The fork does not use them, and GitHub refuses to push workflow files without the token's `workflow` scope.
- **osv-gui `osv-native`:**
  - upstream files that were changed in 2017 without effect are restored: a `console.log` in the threads graph, commented debug logs, whitespace;
  - the unused `logo_osv_bkp.png` is removed;
  - the page title no longer has the 2017 test VM name.
- **osv `upstream-2026`:** `modules/click/usr.manifest` is generated by the build and is no longer tracked.

## 7. Verification from a clean clone

The workspace used during development had leftovers (configured trees, earlier builds) that can hide problems. So the result was checked the way a new user would get it: a fresh clone from GitHub, built with `build-rootless.sh` in a new Ubuntu 24.04 chroot created by the script itself.

```
git clone --recursive -b osv-native https://github.com/lmarcuzzo/click-on-osv
cd click-on-osv
./build-rootless.sh
tests/run-all.sh images/click-on-osv.img
```

What this found, in order:

| # | Problem | Cause | Fix |
|---|---|---|---|
| 1 | Build failed: `--enable-osv requires OSV_SDK` | In a fresh clone `configure.in` can be newer than `configure`; Click's Makefile reran autoconf and configure, and the rerun lost `OSV_SDK` (5.1) | `OSV_SDK` is a precious variable in Click's `configure`; the OSv module calls Click's make with `AUTOCONF=:` |
| 2 | REST, GUI and CLI tests failed after the traffic | Test scripts: the background VM read `/dev/zero` as console input, and killing `run-qemu.sh` left QEMU on port 18000 | `CONSOLE_INPUT=0` (console as output only); `run-qemu.sh` stops QEMU when it is killed |
| 3 | `run-all.sh` reported nothing even when everything failed | It always exited 0 | It checks the results and prints `PASS`, or `FAIL` with exit code 1 |
| 4 | About 1 run in 6: OSv aborted at `/click_plugin/start` | Race in OSv's ELF loader between the CLI start and the httpserver plugins (N5 in legacy-defects.md). Found by repeating the REST test until it failed, then reading the halted VM with the QEMU gdb stub and OSv's `scripts/loader.py` (`osv syms`, `bt`, `osv info threads`) | `core/elf.cc`: each delayed `init_library()` gets its own load's list |
| 5 | A dead VM made the REST test hang | `curl` without a timeout | 30 s timeout on every request |

Result after the fixes: the clean clone builds, and `tests/run-all.sh` passes REST (traffic forwarded eth1 to eth2, metrics, VNF identification, stop, broken function in the log), GUI (examples, Load example, Update NF, Stop NF, no page errors) and CLI (`click` commands). The REST test passed 20 times in a row with the loader fix (before: 2 aborts in 11 runs).

## 8. Notes for later

- **10 Gb NICs on native Linux:** OSv has drivers for virtio-net, vmxnet3 and ENA only, not for Intel ixgbe/i40e/ice. On a Linux host with a 10G NIC, the OSv VM should get virtio-net backed by vhost-net or vhost-user, bridged or switched to the physical NIC. Passing the NIC itself to OSv (PCI passthrough, SR-IOV) would need a new OSv driver. Because Click hooks in at the `ifnet` level, it works with any OSv driver.
- **Offloads:** if the host backend gives the guest large GSO/LRO frames (vnet_hdr with guest TSO), the router ports would see frames larger than the MTU. To be checked; the likely fix is to disable guest offloads on router ports.
- **Click on Linux:** the `osv` element group is off unless `--enable-osv` is given, so Click still builds and runs on Linux as before.

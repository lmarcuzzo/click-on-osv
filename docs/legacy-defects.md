# Defects in the 2017 version and what was done about them

*Português: [legacy-defects.pt-BR.md](legacy-defects.pt-BR.md)*

Review of the 2017 code of click-on-osv and its forks (click, osv, osv-dpdk), as of tag `testes-v1`: bugs, performance problems, poor code and repository problems. Each item says whether it was solved and how.

Status values:
- **Fixed (testes-v1):** fixed in the 2017-based rebuild ([rebuild-2026.md](rebuild-2026.md)).
- **Fixed (native):** fixed in the native OSv port, branch `osv-native` ([native-port-log.md](native-port-log.md)).
- **Obsolete:** the code is gone because DPDK was removed.
- **Open:** not solved yet.

References such as `osv@20ddef2:path` give the commit and file where the problem is.

## 1. Build and repositories

| # | Defect | Impact | Status | Solution |
|---|---|---|---|---|
| B1 | The `osv-dpdk` submodule pointed to syuu1228's repository, so your config commit `f77da97` (OSv-specific PMD selection, `RTE_MACHINE=default`) was never built. `build.sh` also ran `git checkout osv-head` inside the submodule, overriding the pinned commit | The image was built with a different DPDK than intended | Fixed (testes-v1); Obsolete (native) | URL changed to the lmarcuzzo fork, pinned to `f77da97`, checkout removed. The native port has no DPDK |
| B2 | The click submodule was pinned before the DHCP elements commit (`55a9f63`) | `simple_dhcp_server.click` could not load | Fixed (testes-v1, native) | Submodule bumped; in the native port the commit was cherry-picked onto Click master |
| B3 | `-lintel_dpdk` before the object files on the link line; with `--as-needed` (Ubuntu default) the library was dropped silently (`click@6cb235d:userlevel/dpdk.mk`). The README blamed "glibc > 2.19" | `click` binary without `libintel_dpdk.so`, unusable | Fixed (testes-v1); Obsolete (native) | `-Wl,--no-as-needed` in `dpdk.mk` |
| B4 | `configure.in` check for `librte_eal.a` commented out, and `dpdk.mk` reduced to `-lintel_dpdk` (`click@6d9549b`); the commit message itself says "Maybe DPDK support is now broken on Linux" | The fork could no longer build Click with DPDK on Linux | Obsolete (native) | The native port starts from Click master and adds a separate element group (`--enable-osv`), so Linux builds are untouched |
| B5 | Build artifacts committed: `.o`, `.so`, `-stripped.so`, `autogen/`, `.d` in osv (`modules/httpserver-click_plugin/obj`, `modules/libtools`, ...); 35 MB `click-on-osv.qemu`, images and binaries in click-on-osv | Every build changes tracked files; large repository; binaries can drift from the sources | Partly fixed (native) | New modules ship sources only and have a `.gitignore`; on `osv-native` the image is a build output and is not committed, and the 2017 binaries were removed from the branch. The old blobs are still in the click-on-osv history (open: removing them means rewriting history, which would break existing clones and links) |
| B6 | Bit rot: downloads over plain HTTP that now redirect; LPeg >= 1.0 breaks luajson 1.3.3 and the CLI aborts the VM | Build failure, VM crash at boot | Fixed (testes-v1); Obsolete (native) | HTTPS + `--location`, LPeg 0.12 pin. Current OSv uses the host's Lua 5.3 for the CLI |
| B7 | Build only worked on Debian 8 / Ubuntu 14.04 hosts with root | Hard to reproduce | Fixed (testes-v1, native) | Rootless build in a chroot (user namespace); the native port builds on Ubuntu 24.04 / gcc 13 |
| B8 | `osv@devices` (2020): `stop_click()` replaced by debug code; `.vscode/` and binaries committed | That branch cannot stop Click | Not used | Kept out of both rebuilds; the problem it explored (which driver owns which NIC) is solved by the native port (section 3) |

## 2. Click (fork)

| # | Defect | Impact | Status | Solution |
|---|---|---|---|---|
| C1 | `#if HAVE_OS` instead of `#if HAVE_OSV` (`click@6d9549b:userlevel/click.cc`) | The termination callback was never installed | Fixed in 2017 (`f4b869b`) | (already fixed in your later commit) |
| C2 | `freopen("click_errors.txt","w",stderr)` always on when built for OSv (`click@f4b869b`) | Every Click error message went to a file: Click looked silent on the console, which made debugging very hard (it was wrongly blamed on OSv in `rebuild-2026.md`) | Fixed (native) | Opt-in: Click redirects stderr only if `CLICK_LOG_FILE` is set; the click_plugin sets it, so `/click_plugin/log` still works |
| C3 | Termination callback `stop_on_osv()` calls `rte_eal_mp_wait_lcore()` before stopping the router | Can block the caller while lcores are running | Obsolete (native) | The new callback only sets the router's run count to STOP (same as the SIGINT handler) |
| C4 | `DPDKDevice::NB_MBUF` changed from 65536 to 8192, hard-coded (`click@fcc4e33`) | Small shared mbuf pool: drops under load with several ports | Obsolete (native) | No mbuf pool: frames are the OSv driver's own buffers |
| C5 | `DPDKDevice::initialize_device` appends the port id to a file `clickPorts` on every start, never read | Useless disk writes; file grows forever | Obsolete (native) | Code removed with DPDK |
| C6 | `in_bytes`/`out_bytes` handlers added only to the DPDK elements (`click@f4b869b`), and metrics found ports by numeric element index | Metrics depended on DPDK-specific handlers | Fixed (native) | The OSv elements have standard `count`/`bytes` handlers; metrics find ports by element class |
| C7 | 55a9f63 deleted unrelated "local" elements (bufconv, chuckcheck, copyflowid, copytcpseq, webgen, ...) while adding DHCP; it also committed the files generated by `click-buildtool elem2package` (`dhcp-uelem.*`, `dhcp-umain.cc`) | Those elements were no longer available | Fixed (native) | Elements restored from kohler/click; generated files removed. The branch now only adds to upstream Click |

## 3. Data path and performance

| # | Defect | Impact | Status | Solution |
|---|---|---|---|---|
| P1 | NIC ownership through `--maxnic=1`: OSv takes the first virtio NIC, DPDK the rest | The PCI order decides which NIC is management; only works with virtio; no way to mix OSv traffic and router ports per NIC | Fixed (native) | All NICs belong to OSv; Click opens them by name (`eth1`) and takes over RX/TX through `ifnet` hooks. `--dhcp-iface=eth0` keeps the router ports without an IP |
| P2 | DPDK 2.1 PMD polls all the time | 100% of a CPU even with no traffic | Fixed (native) | Event-driven: the Click task sleeps when its queue is empty and is woken through an eventfd (one write per empty-to-non-empty transition) |
| P3 | DPDK's CPU baseline `-march=core2` | DPDK aborts on CPUs without SSSE3 (QEMU's default `qemu64`) | Obsolete (native) | No DPDK |
| P4 | OSv EAL never enabled PCI bus mastering for the devices DPDK used | Worked only because QEMU's legacy virtio sets it when DRIVER_OK is written; may fail on other hypervisors | Obsolete (native) | OSv's own driver configures the device |
| P5 | Native port: TX copies each frame into an mbuf (`m_devget`); the capture queue is a mutex-protected ring | One copy per transmitted packet; a lock per packet | Open (native) | Planned: zero-copy TX (`m_extadd` with a destructor that frees the Packet) and a lock-free single-producer ring; to be decided with measurements on native Linux |
| P6 | Example functions with `Print` in the data path (firewall drop paths, simple_dhcp_server `Print(a)`...`Print(d)`) | A console write per packet: very slow under load | Fixed (native, migrated functions) | `Print` replaced by `Counter` (readable through handlers) |

## 4. click_plugin (REST API) and metrics

| # | Defect | Impact | Status | Solution |
|---|---|---|---|---|
| A1 | `read_file` returns `InputData.data()` from a lambda: a pointer into a local `std::string` that is destroyed on return (`osv@20ddef2:modules/httpserver-click_plugin/click_plugin.cc`) | Undefined behaviour: garbage or crash in the reply | Fixed (native) | Returns the `std::string` |
| A2 | `getNetRX`/`getNetTX` add to uninitialized `rxValue`/`txValue` (`ClickMetrics.cc`) | Undefined behaviour: random Net metrics | Fixed (native) | Rewritten |
| A3 | Net metrics formula `((bytes / ms) / 100000) * 100` with integer division | Wrong scale (100% at about 8 Mbit/s), mostly 0 | Fixed (native) | `% of LINK_SPEED_BPS` from bytes delta and elapsed time, in floating point (link speed fixed at 1 Gbit/s, see A12) |
| A4 | `getCPU` uses `clickTime` uninitialized when the thread is not found | Negative values (seen: -73299, -8407812) | Fixed (native) | Missing thread gives 0; result clamped to 0-100 |
| A5 | With DPDK, CPU metric measured the main thread while packets ran on DPDK lcores | CPU metric did not reflect packet processing | Fixed (native) | Without DPDK the router runs on Click's main thread, which is the measured one |
| A6 | Class `ClickMetrics` declares members, but the `.cc` uses global variables with the same names | Confusing; two instances would share state | Fixed (native) | State held in the instance |
| A7 | ControlSocket client does one `read()` of 511 bytes, does not consume the greeting line `Click::ControlSocket/1.3` and parses replies by splitting strings | Replies get shifted or cut; metrics fail at random | Fixed (native) | New client: reads the greeting, line-based status, `DATA <n>` framing, timeouts |
| A8 | No locking around `running`, `pid`, `click_app` shared by REST handlers | Races between concurrent requests | Fixed (native) | One mutex around Click's lifecycle state |
| A9 | `start` sleeps a fixed 1 s and reports success even if Click exits on a bad function | Wrong status; metrics socket may not be ready | Fixed (native) | Waits up to 5 s for the ControlSocket; reports "Error: Click exited, see /click_plugin/log" |
| A10 | `stop` never joins the application; `ClickMetrics` and `VNFHeader` allocated with `new` on every start, never freed (your commit `02c87b8` notes "memory is not freed yet") | Memory leak at each start/stop | Fixed (native) | `join()` after termination; `unique_ptr` / stack objects |
| A11 | `write_file` writes any path from the query string, with no authentication | Anyone on the management network can overwrite any file | Open | Default path `/func.click` when none is given; restricting paths or adding authentication is still to be decided (it changes the API) |
| A12 | Link speed for the Net metrics fixed at 1 Gbit/s | On 10 Gb links the metric saturates early | Fixed (native) | Default 1 Gbit/s, overridden by the environment variable `CLICK_LINK_SPEED_BPS` (OSv boot option `--env=CLICK_LINK_SPEED_BPS=10000000000`). Checked with 100 kbit/s: ~48 kbit/s of test traffic reads 44% |
| A13 | `log` deletes the log file when Click is not running | The reason why Click stopped or failed is lost | Fixed (native) | The last log stays readable after Click stops; for example, starting a function with `FromOSvDevice(eth9)` returns "Error: Click exited, see /click_plugin/log" and the log shows "no such network interface 'eth9'" |
| A14 | `VNFHeader` allocates 9 `std::regex` objects with `new` and never frees them (no destructor) | Memory leak at each validation | Fixed (native) | Destructor added; copying disabled |
| A15 | `VNFHeader` keeps only the text between the first and the second `:` of each header line | Values containing `:` are cut | Fixed (native) | The value is everything after the first `:` |
| A16 | `VNFHeader`: the description must match `[0-9a-zA-Z .,!/\|()]*` | A description with `-`, `:`, accents, etc. makes the whole header invalid, and `vnf_identification` returns empty fields | Open | Documented in the functions' headers; relaxing the expression changes what the API accepts, to be decided |

## 5. Example functions (click_confs)

| # | Defect | Impact | Status | Solution |
|---|---|---|---|---|
| F1 | Ports by index (`FromDPDKDevice(0)`), tied to the PCI order | Fragile | Fixed (native) | Named OSv interfaces (`FromOSvDevice(eth1)`) |
| F2 | `shaper.click`: comment says "no more than 200 pkt/s", code is `RatedSplitter(500)` | Misleading | Fixed (native) | Comment corrected |
| F3 | `static_router.click` and `simple_dhcp_server.click` hard-code the ports' MAC addresses (VirtualBox `08:00:27:...`, `52:54:00:ea:d9:c6`) | Wrong answers when the VM's MACs differ | Fixed (native) | The functions name the interface (`ARPQuerier(192.168.121.1, eth1)`, `LeasePool(eth1, ...)`): Click resolves it to the interface's MAC when the function loads. This needed an OSv fix (N1) |
| F4 | `firewall.click`: traffic from port 1 is never filtered | By design ("rules only on input 0"), but undocumented | Fixed (native) | Documented in the function |
| F5 | `simple_dhcp_server.click` passes the subnet `192.168.10.0` as the `MASK` argument of `LeasePool` | Clients receive the netmask 192.168.10.0 | Fixed (native) | `MASK 255.255.255.0` |
| F6 | `static_router.click` does not decrement the TTL (no `DecIPTTL`) | Routing loops never end; traceroute does not see the router; not RFC 1812 compliant | Fixed (native) | `DecIPTTL` on both output paths; packets whose TTL expires are counted in `ttl_expired.count` and dropped. ICMP Time Exceeded is not generated yet (open) |

## 6. OSv issues found during the port

These are problems in OSv itself, not in your code. They are fixed only in your fork (`lmarcuzzo/osv`, branch `upstream-2026`); nothing was sent to the OSv project.

| # | Defect | Impact | Solution |
|---|---|---|---|
| N1 | OSv's netlink (`bsd/sys/compat/linux/linux_netlink.cc`) puts the BSD interface type (`IFT_ETHER` = 6) in `ifinfomsg.ifi_type`, where the Linux ABI expects `ARPHRD_ETHER` = 1. musl's `getifaddrs()` copies it into `sll_hatype` | Linux programs see Ethernet NICs as ARPHRD 6 (IEEE 802); Click could not resolve `eth1` to a MAC address | Translate IFT to ARPHRD (`IFT_ETHER`/`IFT_L2VLAN` to `ARPHRD_ETHER`, `IFT_LOOP` to `ARPHRD_LOOPBACK`) |
| N2 | The `httpserver` module starts the server without `--config-file`, so it reads `/tmp/httpserver.conf`, which does not exist, while the GUI module installs `/etc/httpserver.conf` | GUI (`/dashboard`, `/api-gui`) answers 404 | `--config-file=/etc/httpserver.conf` in `modules/httpserver/module.py` |
| N3 | DHCP runs on every interface | OSv's own DHCPDISCOVER frames would go out of the router ports | New boot option `--dhcp-iface=eth0` |
| N4 | At boot, httpserver prints "Failed adding path by nickname, no path found for nickname" (empty name) 9 times | Harmless warning. It already appears on an unmodified OSv master (`8f018e82`, image without Click), so the port does not cause it | Open (upstream OSv); left as is |
| N5 | ELF loader race (`core/elf.cc`): `get_library()` pushed the newly loaded objects on one program-wide stack (`_loaded_objects_stack`) and `init_library()` popped "the top" later, without the lock. An application's delayed init runs in its own thread, so when the httpserver `dlopen()`ed its plugins while `/cli` started, each thread could pop the other's list | About 1 boot in 6: the CLI never reached its prompt, and the plugins loaded meanwhile (`click_plugin.so` among them) were unloaded; the next `/click_plugin/start` jumped to unmapped memory and OSv aborted (`handle_mmap_fault`). Found with the QEMU gdb stub and OSv's `scripts/loader.py` | Each load keeps its own list in a map keyed by the object `get_library()` returned; `init_library(lib, ...)` takes that list under the lock and runs the init functions without it (they may load more libraries) |

## 7. Web GUI (Click dashboard in osv-gui) and CLI

Your dashboard code was free to be optimized as long as it does the same. The fixes are on osv-gui branch `osv-native`.

| # | Defect | Impact | Status | Solution |
|---|---|---|---|---|
| G1 | The editor buttons fire their steps at the same time: Update NF sends stop, upload and start together and shows "Function updated" at once; Clean NF and Upload NF do the same (`osv-gui@master:osv/PageHandlers/Dashboard/Click.js`) | Click could restart with the old function; the alert does not mean anything happened; errors are not reported | Fixed (native) | Each action is a chain of promises (stop, then upload, then start), and the alert shows the result of the last step or the failure |
| G2 | The metric series (`cpu`, `disk`, ... arrays on the prototype) grow forever | The page uses more memory and gets slower the longer it stays open | Fixed (native) | At most `Settings.Graph.MaxTicks` points per series |
| G3 | Metrics are polled from page load, on every dashboard page, even when the Click tab is not open | Needless requests; and since the server computes rates between two requests, every extra client shortens the measuring window for the others | Fixed (native) | Polling starts the first time the graph asks for data. On the server, requests closer than 400 ms share the last sample |
| G4 | Values are matched by their position in the metrics list | A change in the list order mixes the series | Fixed (native) | Matched by metric id |
| G5 | The log box sets the textarea with `.html(data)` | That sets the textarea's default text, not its value: once the value changed the box stops showing updates, and HTML entities in Click's output are decoded | Fixed (native) | `.val(data)` |
| G6 | The log box scrolls to the end *before* writing the new text | It scrolls to the old end, so the newest lines stay hidden | Fixed (native) | Scrolls after the update |
| G7 | Debug output: `console.log` in `helpers.js` and `BatchRequest.js`, and one in `ThreadsGraphAPI.getThreads`, which runs on every threads poll; commented-out logs and whitespace-only edits in upstream files | Console noise; larger diff from upstream | Fixed (native) | Removed; untouched upstream files restored |
| G8 | Page title fixed to the 2017 test VM (`Click-on-OSv: vmTest01-20170428`); unused `logo_osv_bkp.png` | Cosmetic | Fixed (native) | Title `Click-on-OSv` (the VM name is shown in the header); file removed |
| G9 | Editor layout: the box header floats, so the textarea is pushed down and overflows its row. It was hidden in 2017 and showed up when the example selector row was added | Buttons drawn over the editor | Fixed (native) | The header float is cleared and the box is a flex column: the editor takes the free height and the controls stay below |
| G10 | Upstream osv-gui: `BatchRequests.reject` uses an undefined `err` | A failed batch request throws `err is not defined` instead of reporting the error | Fixed (native, in your fork only) | Uses its `error` argument |
| G11 | Upstream osv-gui calls `/os/manufactor`, which the current OSv API does not have | A 404 in the browser console; nothing visible | Open (upstream, harmless) | — |
| L1 | The console CLI had no Click command; Click could only be controlled from the GUI or REST | Without a browser, managing the VM meant `curl` | Fixed (native) | `click` command (`osv/modules/cli/commands/click.lua`): status, start, stop, restart, log, metrics, show, list, load |


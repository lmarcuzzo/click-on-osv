# Click on OSv: 2026 rebuild notes

*Português: [rebuild-2026.pt-BR.md](rebuild-2026.pt-BR.md)*

These notes cover how the 2017 state of the project was brought back to a working build in 2026, how to build and test it, and what is still broken.

## Snapshot

The `testes` branches (and the `testes-v1` tags) of the four repositories pin a combination that was built from scratch and tested:

| Repository | Ref | Commit | Contents |
|---|---|---|---|
| [click-on-osv](https://github.com/lmarcuzzo/click-on-osv) | `testes` | (this tree) | build scripts, tests, submodule pins |
| [click](https://github.com/lmarcuzzo/click) | `testes` | `afe0ecb` | master `55a9f63` (DHCP elements) + DPDK link fix |
| [osv](https://github.com/lmarcuzzo/osv) | `testes` | `4000b34` | master `20ddef2` (metrics fix) + LPeg pin + HTTPS downloads |
| [osv-dpdk](https://github.com/lmarcuzzo/osv-dpdk) | `osv-head` | `f77da97` | DPDK 2.1-rc0 for OSv (syuu1228) + OSv config (EM/IGB/IXGBE/I40E/FM10K PMDs off, `RTE_MACHINE=default`) |

The `master` branches are unchanged.

## How the NICs are split between OSv and DPDK

OSv has its own virtio-net driver, which claims virtio NICs at boot. The kernel option `--maxnic=1` limits it to the **first** virtio NIC on the PCI bus. That NIC carries the management network (DHCP, REST API on port 8000). The remaining virtio NICs stay unattached. The DPDK EAL for OSv (`lib/librte_eal/osvapp/eal/eal_pci.cc`) skips devices that already have a driver (`is_attached()`), so it picks up the free NICs and the virtio PMD drives them as DPDK ports 0, 1, ...

The order of the NICs on the PCI bus therefore matters: the management NIC must come first.

## Building

### Rootless build on a modern distro (recommended)

```
git clone -b testes https://github.com/lmarcuzzo/click-on-osv
cd click-on-osv
./build-rootless.sh
```

The script:
1. initializes the submodules;
2. creates an Ubuntu 14.04 chroot (gcc 4.8, same toolchain as the project's Dockerfile) in `~/.cache/coov-trusty` (override with `CHROOT=`). It runs inside a user namespace (`unshare -r`), so neither sudo nor docker is needed;
3. builds DPDK, then Click, then OSv with the `click,httpserver-click_plugin` modules;
4. writes `images/click-on-osv.img` (qcow2, about 19 MB) and `binary/{click,libintel_dpdk.so}`.

Tested on WSL2 with Ubuntu 24.04. With the chroot already created, a full build took about 5 minutes on 12 cores.

### Original build

`build.sh` still works on a Debian 8 / Ubuntu 14.04 host or container (see the `docker` branch Dockerfile). `qemu-system-x86` must be installed: the OSv build boots the image in QEMU to populate its ZFS filesystem, and without it the image comes out empty (about 6 MB).

## What was broken, and the fixes

| Symptom | Cause | Fix |
|---|---|---|
| Wrong DPDK built | The `osv-dpdk` submodule pointed to syuu1228's repository, so the OSv config commit (`f77da97`) was never used; `build.sh` also checked out syuu's `osv-head` over the pin | Submodule URL now points to the lmarcuzzo fork, pinned to `f77da97` |
| `click` binary had no `NEEDED libintel_dpdk.so` (the "link problem" mentioned in the README) | gcc passes `--as-needed` by default on Ubuntu and `-lintel_dpdk` comes before the object files | `-Wl,--no-as-needed` in `click/userlevel/dpdk.mk` |
| `gzip: stdin: not in gzip format` while building lua/ncurses/libedit | The download hosts now redirect HTTP to HTTPS | HTTPS URLs and `curl --location` |
| VM aborts at boot: `json/decode/util.lua:107: attempt to call field 'version'` | luarocks now installs LPeg >= 1.0, which breaks luajson 1.3.3 used by the CLI | Pin `lpeg 0.12` |
| `simple_dhcp_server.click` did not load | The click submodule was pinned before the DHCP elements commit | Submodule bumped |
| `ERROR: This system does not support "SSSE3"` | DPDK is built with `-march=core2`; QEMU's default `qemu64` CPU lacks SSSE3 | Run with `-cpu host` (KVM) or `-cpu core2duo` (no KVM) |

## Testing

`tests/run-qemu.sh [image] [osv-cmdline]` boots the image with three virtio NICs:

| NIC | Owner | Host side |
|---|---|---|
| 1 | OSv (`--maxnic=1`) | QEMU user network, REST API forwarded to `127.0.0.1:18000` |
| 2 | DPDK port 0 | UDP socket: QEMU listens on `:5000`, sends to `:5001` |
| 3 | DPDK port 1 | UDP socket: QEMU listens on `:5002`, sends to `:5003` |

It uses KVM when `/dev/kvm` is available and plain TCG otherwise.

With the VM running, `tests/rest_client.sh` goes through the REST API of the `click_plugin`: it uploads a forwarding function to `/func.click`, starts Click, runs `tests/traffic.py` (injects Ethernet frames into port 0 and counts what comes out of port 1), reads the metrics and stops Click.

Result in QEMU/TCG on WSL2: **1973 of 1974 frames forwarded** from DPDK port 0 to port 1 through the virtio PMD; `version`, `write_file`, `read_file`, `start`, `running`, `metrics` and `stop` all respond. This is a functional test only. TCG says nothing about performance.

### Performance tests (next step)

Run on a Linux host with KVM, using tap devices with vhost, for example:

```
qemu-system-x86_64 -enable-kvm -cpu host -m 2G -smp 2 -drive file=click-on-osv.img,if=virtio -netdev user,id=mgmt,hostfwd=tcp::8000-:8000 -device virtio-net-pci,netdev=mgmt -netdev tap,id=p0,ifname=tap0,script=no,downscript=no,vhost=on -device virtio-net-pci,netdev=p0 -netdev tap,id=p1,ifname=tap1,script=no,downscript=no,vhost=on -device virtio-net-pci,netdev=p1
```

On VirtualBox, set every adapter to "Paravirtualized Network (virtio-net)" and keep the management network on Adapter 1. The `.ova` path was not tested.

## Known issues

- **Click's stderr does not reach the OSv console.** *Cause found later:* the fork's `userlevel/click.cc` (commit `f4b869b`) always runs `freopen("click_errors.txt", "w", stderr)` when built for OSv, so the messages go to that file (served by `/click_plugin/log`); it is not an OSv problem. See [legacy-defects.md](legacy-defects.md), item C2.
- **OSv uses `;` to separate commands on its command line**, so `click -e "a; b"` is split into two programs. Put configurations in `.click` files.
- **The "CPU Usage" metric is wrong** (it can be negative): it samples the main thread, not the DPDK lcore that runs the packet loop.
- **`write_file` writes any path given in the query string, without authentication.** Use only on an isolated lab network.
- Prebuilt binaries, images and build artifacts (`.o`, `.so`) are committed in the repositories; a build modifies tracked files under `osv/modules/`.
- Harmless warnings at boot: `could not load libicuuc.so.52`, `libicui18n.so.52`, `libssl.so.1.0.0`, `libcrypto.so.1.0.0`.

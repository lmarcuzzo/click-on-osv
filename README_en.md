# Click on OSv

This project runs the [Click Modular Router](https://github.com/kohler/click) on the [OSv](https://github.com/cloudius-systems/osv) unikernel. Click is a userlevel application connected directly to OSv's network stack. OSv's own drivers (virtio-net and the others it supports) carry the packets, so DPDK is no longer used.

> **2017 version (DPDK 2.1 + virtio PMD):** branch [`master`](https://github.com/lmarcuzzo/click-on-osv/tree/master), and branch/tag [`testes`](https://github.com/lmarcuzzo/click-on-osv/tree/testes) / `testes-v1` to rebuild it on a current machine ([docs/rebuild-2026.md](docs/rebuild-2026.md)). The repository [osv-dpdk](https://github.com/lmarcuzzo/osv-dpdk) is used only by that version.

Português: [README.md](README.md)

## How it works

- **eth0** is the management interface. It gets an IP by DHCP and serves the REST API, the web GUI (port 8000) and Click's ControlSocket (port 8001). The image boots with `--dhcp-iface=eth0 --plain-iface=eth1,eth2`: only eth0 runs DHCP, and eth1/eth2 negotiate no offloads with the host (complete frames, as Click needs).
- **eth1, eth2, ...** are router ports, with no IP. A function opens them by name:
  - `FromOSvDevice(eth1)` takes over the port's input (`FromOSvDevice(eth1, POLL 20)`: adaptive receive polling, see below);
  - `ToOSvDevice(eth2)` transmits on it;
  - `ToOSvHost` / `FromOSvHost` exchange packets with OSv's own stack.
- Click sleeps when there is no traffic. By default the ports are interrupt driven; with `POLL <µs>` the driver keeps checking the receive ring for that long after it empties (fewer interrupts and VM exits under load) and gives the CPU back when traffic stops.

What changed in native v2 (data path optimizations) is in [docs/release-native-v2.md](docs/release-native-v2.md); performance and how it is measured in [docs/benchmark.md](docs/benchmark.md).

The design, each step of the port and the problems found are in [docs/native-port-log.md](docs/native-port-log.md). Defects of the 2017 version and what was done about each are in [docs/legacy-defects.md](docs/legacy-defects.md).

## Use

The image (`images/click-on-osv.img`, qcow2) and how to install and use it (KVM/libvirt, VirtualBox, web GUI, CLI, REST API) are described in [images](./images/README_en.md). Example functions are in [click_confs](click_confs) and inside the image in `/click_confs`.

## Building

Repositories, as submodules:

| Path | Repository | Branch |
|---|---|---|
| `click` | [lmarcuzzo/click](https://github.com/lmarcuzzo/click) | `osv-native` (kohler/click master + OSv elements + DHCP elements) |
| `osv` | [lmarcuzzo/osv](https://github.com/lmarcuzzo/osv) | `upstream-2026` (cloudius-systems/osv master + `click` and `httpserver-click_plugin` modules) |
| `osv/modules/httpserver-html5-gui/osv-gui` | [lmarcuzzo/osv-gui](https://github.com/lmarcuzzo/osv-gui) | `osv-native` (web GUI with the Click tab) |

**Without root (recommended).** This builds inside an Ubuntu 24.04 chroot through user namespaces, with no sudo or docker. It was tested on WSL2 Ubuntu 24.04.
```
git clone --recursive -b osv-native https://github.com/lmarcuzzo/click-on-osv
cd click-on-osv
./build-rootless.sh
```

**On a host that already has OSv's dependencies** (install them once as root with `osv/scripts/setup.py`):
```
./build.sh
```

Both write `images/click-on-osv.img`.

- To add your own functions to `/click_confs`: `CLICK_CONFS_DIRS="tests/confs" ./build-rootless.sh`.
- Click is compiled by OSv's `click` module (`osv/modules/click`), out of tree, with `--enable-osv --enable-local --enable-wifi --enable-user-multithread --disable-dpdk`.

## Tests

`tests/run-all.sh [image]` runs the functional tests:
- `tests/rest_client.sh`: REST API end to end. It uploads a function, starts Click, sends traffic into eth1 (`tests/traffic.py`) and checks that it comes out of eth2. It then checks the metrics, the VNF identification, stopping Click, and that a broken function shows up in the log.
- `tests/gui_flow.py`: the Click tab of the web GUI in headless Chromium (Playwright). It loads an example, updates the function and stops it.
- `tests/cli_click.sh`: the `click` command on the OSv console.

`tests/run-qemu.sh` boots the image with 3 virtio NICs:
- eth0: management, on 127.0.0.1:18000;
- eth1 and eth2: UDP sockets 5000/5001 and 5002/5003.

It uses KVM if available, otherwise QEMU TCG (slow, but enough for functional tests).

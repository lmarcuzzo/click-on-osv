# Installation

`./build-rootless.sh` (or `./build.sh`) writes the image to this folder as `click-on-osv.img`, a qcow2 disk. Use it as is on KVM/QEMU, or convert it for VirtualBox.

The VM needs at least two NICs:

| NIC | Role |
|---|---|
| 1st (eth0) | Management: DHCP, web GUI and REST API on port 8000, Click ControlSocket on port 8001 |
| 2nd, 3rd, ... (eth1, eth2, ...) | Router ports: no IP, used by the Click function (`FromOSvDevice(eth1)`, `ToOSvDevice(eth2)`) |

Click opens the router ports in promiscuous mode. The examples in `/click_confs` use eth1 and eth2.

## KVM installation

This command installs a VM named click-on-osv with 512 MB of RAM, 1 vCPU and 3 virtio NICs: one for management on the default network, usually virbr0, and two router ports. Change the networks of the router ports to where the traffic is. Point **--disk path=** to the image on your server. You can change the configuration later with `virsh edit`.

>sudo virt-install --import --noreboot --name=click-on-osv --ram=512 --vcpus=1 --disk path=/var/lib/libvirt/images/click-on-osv.img,format=qcow2,bus=virtio --os-variant=none --network=network:default,model=virtio --network=network:default,model=virtio --network=network:default,model=virtio --serial pty --cpu host --rng=/dev/random

## VirtualBox installation

Convert the image to VDI:

>qemu-img convert -O vdi images/click-on-osv.img images/click-on-osv.vdi

Then create a VM:
- type Linux, 64-bit, with the VDI as its disk on a SATA controller;
- serial port COM1 enabled, to see the console.

Set up the network adapters:
- **Adapter 1** is management: connect it to a host-only network;
- the other adapters are router ports: attach them where the traffic is, with promiscuous mode set to *Allow All*;
- use the **virtio-net** type on all adapters.

You can also generate an `.ova` with `osv/scripts/gen-vbox-ova.sh`, which needs VirtualBox installed.

## Xen installation

The qcow2 image can be used on Xen. A sample config is in [xen-config](./xen-config), but Xen is not fully supported.

# Use

After the VM starts, the console shows the management IP:
```
OSv v0.24-2087-g063a3f20
eth0: 10.0.2.15
Booted up in 0.00 ms
Cmdline: /cli
Rest API server running on port 8000
/#
```
In this example the GUI is at http://10.0.2.15:8000. Only eth0 gets an IP; eth1 and eth2 stay free for Click.

Click starts when you ask for it, from the GUI, the CLI or the REST API. It runs the function in `/func.click`.

### Web interface

The Click tab (`/dashboard/click/`) is an extension of OSv's web interface. It shows:
- the running VNF (based on the ETSI NFV header of the function);
- lifecycle buttons for Click (start, stop, restart) and the VM (reboot, shutdown);
- CPU, disk, memory and network statistics;
- an editor for the function, with:
  - **Update NF** (stop, save, start);
  - upload of a file;
  - an **Example** selector that loads one of the functions in `/click_confs`;
- Click's log, with its errors.

### Console (CLI)

```
click                 status (running?, loaded function)
click list            example functions in /click_confs
click load firewall   copy /click_confs/firewall.click to /func.click
click start | stop | restart
click show            print /func.click
click metrics | log
```

### REST API

The API is under `/click_plugin`:

| Method | Path | Does |
|---|---|---|
| GET | `version` | Plugin version |
| GET | `running` | Whether Click is running |
| POST | `start` | Start Click |
| POST | `stop` | Stop Click |
| GET | `read_file` | Read the function |
| POST | `write_file` | Write the function (`?path=&content=`) |
| GET | `vnf_identification` | VNF header of the function |
| GET | `metrics` | CPU, disk, memory and network statistics |
| GET | `log` | Click's log |

It is documented in Swagger at `/dashboard/swagger/`. Click's ControlSocket listens on port 8001 (`telnet <ip> 8001`, then `read c0.count`).

> The link speed used for the "Net RX/TX" percentages is 1 Gbit/s by default. Change it with the environment variable `CLICK_LINK_SPEED_BPS`, for example by booting with `--env=CLICK_LINK_SPEED_BPS=10000000000`.

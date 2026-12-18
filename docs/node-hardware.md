# Hardware of the nodes

The recommendations for the hardware of an MCloud node: a Linux host of [mcloud-agent](https://github.com/zebrunner/mcloud-agent) with Android and iOS devices connected over USB. Each device runs its own containers on the node: STF, the connector of the device and Appium with the video recording of the sessions. The server of MCloud has its own [system requirements](../README.md#system-requirements).

## Summary

- A node is limited by its USB and its CPU; the PCIe bandwidth, the network and the memory are not the limits.
- 50-60 devices per node is the recommended size and about 80 the maximum. More devices need more CPU, and a failure of the host takes more devices offline at once: add another node instead.
- Plan the remote management (console, BIOS, power) from the start: without it every boot problem needs a visit on site.

## Sizing

The load of a node with 40-50 devices (Android and iOS) under a test load:

| Resource | Per device | 50 devices |
| --- | --- | --- |
| CPU | 0.15-0.2 threads, with the overhead of docker and the health checks | 7-10 threads |
| Memory | about 0.3 GB | about 16 GB |
| Disk writes | 25-40 GB per day (app installs, logs, videos) | 1.3-2 TB per day |
| USB | 1 controller per 10 devices, see [USB](#usb) | 5 controllers |

## Components

| Component | Recommendation | Why |
| --- | --- | --- |
| CPU | Intel Core i5 or i7 without `K` and without `F` (with the integrated graphics), e.g. Core i7-14700 | The load above fits a mid-range CPU, an i9 or a `K` model only adds heat and power. The integrated graphics give the console without a graphics card and keep the option of the hardware video encoding (Intel Quick Sync). Keep the microcode of the 13th and 14th generations up to date (the Vmin shift instability). |
| Motherboard | ATX with 2-4 PCIe slots for the USB cards: W680 with a BMC, or B760/Z790 with an external IP-KVM, see [Remote management](#remote-management) | Each USB card needs a slot; an x1 slot fits one card. |
| Memory | 64 GB, ECC on W680 | Enough for 100+ devices. |
| Storage | NVMe SSD with a DRAM cache, 2 TB, an endurance of 1200 TBW or more | The node writes up to 2 TB per day. A DRAM-less SSD slows down under this load and wears out in 1-2 years. |
| USB | PCIe x4 cards with 4 independent controllers Renesas uPD720202, e.g. StarTech PEXUSB3S44V, Advantech PCE-USB4 | See [USB](#usb). |
| Hubs | Powered 10-port hubs, one per USB controller, with a power supply of 50-75 W | 10 charging devices draw up to 1.5 A each. See [Hubs](#hubs). |
| Network | Wired 1 or 2.5 GbE | The screens and the commands take a few Mbit/s per device. |

## USB

- An xHCI controller has a limited number of device slots: 64 on the controller of the Intel chipset, 32 on a Renesas uPD720201/uPD720202. A hub takes slots too: a 10-port USB 3.0 hub is several hub chips (USB 2.0 and USB 3.0 parts) and takes about 6 slots, so a hub with 10 devices takes about 16 slots.
- One hub of 10 devices per controller: this keeps the slots, the endpoint resources of the controller (`Not enough host controller resources` appears before the slots run out) and the bandwidth of USB 2.0 (480 Mbit/s per root port) within the limits.
- A USB card has one controller per port: 4 xHCI controllers in `lspci` for a 4-port card. A card with several ports on one controller (e.g. VIA VL805) shares its slots and its bandwidth between them. The controllers of ASMedia and Fresco Logic are less reliable on Linux than the ones of Renesas.
- The PCIe bandwidth is not a limit: 10 devices on USB 2.0 need at most about 60 MB/s, a controller has about 500 MB/s.
- Keep the controller of the chipset for the service devices (the IP-KVM, a keyboard) and the spare ports.
- The checks after the installation:

```bash
# 4 controllers per card
lspci | grep -i xhci
# the devices are spread over the buses of the controllers
lsusb -t
# a Renesas card without an EEPROM needs the firmware loaded by the kernel
dmesg | grep -i renesas
```

## Hubs

### Power of a single port

The remote power cycle of a port replaces a visit to unplug a stuck device. Many hubs report the per-port power switching (`ppps` in `uhubctl`) but cut only the data lines, not the power (VBUS): the device stays powered. Often only the charging ports of a hub cut VBUS, e.g. the hubs of the VIA chips `2109:2813`/`2109:0813`. Look for the model in the compatibility list of [uhubctl](https://github.com/mvp/uhubctl) and its notes before buying, and test each model:

- Turn the port off with the sysfs interface of the kernel (Linux 6.0+), for the USB 2.0 and the USB 3.0 port of the hub: after `uhubctl -a off` the kernel sees the disconnect and can power the port on again.

  ```bash
  echo 1 | sudo tee /sys/bus/usb/devices/<hub>:1.0/<hub>-port<N>/disable
  ```

- With a USB tester: the voltage of the port drops to 0.
- Without a visit, with an Android device on the port: after the port is on again, `adb logcat -b events -d | grep battery_status` has an event with `plugged` 0 (the fourth field) for the time it was off when VBUS was cut.

### Power of a whole hub

The power supply of the hub feeds all its ports: switching it off cuts VBUS of all of them, no soldering needed. Plug the power supply into a smart plug with a local API or into a switched PDU. Keep it off for 10-15 seconds (the capacitors of the power supply), all the devices of the hub reconnect after it. Check once that the hub does not stay powered from the USB cable of the host: with its power supply off the hub disappears from `lsusb` and an Android device reports `plugged` 0.

### Batteries

A battery kept at 100% swells over time. Turn on the charge limit on the devices that have it (iPhone 15 and later, Samsung, Pixel). Turning VBUS off does not manage the charge: the device is offline without USB. Farm hubs with the measurement and the control of the charge per port (e.g. Cambrionix) are worth it only when the charge must be managed per port.

## Remote management

Both options give the console with the BIOS, the power control and a virtual media to install the OS without a visit.

- A built-in BMC is a separate controller on the motherboard (usually ASPEED AST2600) with its own network port. The workstation motherboards W680 have it: ASRock Rack W680 WS, Supermicro X13SAE-F, ASUS Pro WS W680-ACE IPMI.
- An external IP-KVM is a box on the HDMI and the USB of the host and on its power button (through an ATX board): GL.iNet Comet, JetKVM, PiKVM.

| | Built-in BMC | External IP-KVM |
| --- | --- | --- |
| Console, BIOS, power, virtual media | yes | yes |
| Sensors (temperatures, fans, power) over IPMI/Redfish for the monitoring | yes | no |
| ECC memory | yes (W680) | no |
| Works with an existing host | no, a new motherboard | yes, with any host |
| Extra devices and cables | none | HDMI, USB, ATX cable, its own power supply |
| Takes device slots of the USB controller | no | 1-2 |
| Motherboard | a workstation one | any |

- A new node: a W680 motherboard with a BMC, fewer devices and cables, the sensors and ECC.
- An existing host: an external IP-KVM.
- In both cases: the access only through a VPN or a separate management network, never from the internet; update the firmware of the BMC or the IP-KVM, turn off the cloud features (the cloud of the vendor, a built-in Tailscale). The BIOS update through the BMC of Supermicro can require a separate license.

## Prebuilt servers

The entry-level tower servers (e.g. Dell PowerEdge T160) fit a node worse:

- the remote console of their BMC usually needs a license (iDRAC Enterprise for Dell);
- their Intel Xeon E CPUs have up to 8 cores and no integrated graphics in most models;
- few PCIe slots for the USB cards.

A W680 barebone (e.g. Supermicro SuperWorkstation 531A) is a good option when the host is not built from parts: check the number of its PCIe slots.

## Recommended configuration

- Intel Core i7 without `K`, with the integrated graphics.
- A W680 motherboard with a BMC, or B760/Z790 with an external IP-KVM.
- 64 GB of memory, ECC on W680.
- NVMe SSD with a DRAM cache, 2 TB, 1200 TBW or more.
- 1-2 PCIe cards with 4 Renesas controllers each.
- Powered 10-port hubs, one per controller, with a power switching tested on the hub, not only reported by `ppps`.
- 50-60 devices per node.

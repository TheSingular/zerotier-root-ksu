# ZeroTier Root Service

A KernelSU module that runs [ZeroTier](https://www.zerotier.com)'s own daemon as a root
service on an Android phone, so that the phone stays on its ZeroTier networks **next to
another VPN app**.

Android gives VPN apps a single slot, and the ZeroTier app needs it. This module does not: the
daemon brings up its own network interface, and one routing rule per joined network makes
Android use it. Your VPN app keeps the slot; ZeroTier addresses are reached directly.

Unofficial. Not affiliated with or endorsed by ZeroTier, Inc.

## What you get

- ZeroTier's `zerotier-one`, built from the unmodified official source (see `NOTICE.md`),
  started at boot and kept running.
- A settings page in the manager (WebUI):
  - service on/off, state, device ID;
  - networks: join, leave, per-network switches for managed addresses and routes and for
    routes to public addresses;
  - which connections ZeroTier may use: mobile data, Wi-Fi, IPv6, TCP relay as a last resort;
  - start with the phone, how often the service checks itself, restart;
  - peers and log.
- Optional, off by default: **adb over ZeroTier** on a fixed port, see below.
- Updates through the manager, taking effect without a reboot.

## Requirements

- An arm64 phone with a kernel that has TUN (`/dev/net/tun`).
- KernelSU or KernelSU Next. Developed and tested on KernelSU Next with Android 15. Other
  root solutions that install modules the same way may work; they are untested.
- **Do not run the ZeroTier app at the same time.** On first installation the module takes
  over the app's identity and networks if the app is installed, so the phone stays the same
  member of your networks. Two programs using one identity knock each other offline.

## Install

1. Download a zip from [Releases](../../releases) and install it as a module in the manager.
2. The installer asks one question, about adb over ZeroTier. Volume up switches it on, volume
   down or no key within 20 seconds leaves it off.
3. Reboot once. (Later updates do not need a reboot.)
4. Open the module's WebUI. If the phone was not in a network before, join one there and
   approve the device ID shown at the top in your network's member list.

## adb over ZeroTier

Reaching a phone with adb from anywhere is convenient and dangerous, so this part is opt-in
and narrow:

- It is off unless you switch it on (installer question, or the settings page).
- The port only answers connections that arrive **on the ZeroTier interface from devices you
  chose**. Devices are recognised by their ZeroTier identity (the address ZeroTier itself
  enforces inside a network), not by an IP address. "Every member of my networks" is
  available as a deliberate choice.
- A firewall chain enforces this. If the chain cannot be put in place, the port is not
  opened.
- adb's own key check still applies: a computer also needs an authorised adb key.
- On phones where an adb shell is root, this is a remote root shell for whoever passes both
  checks. Keep your ZeroTier network private and look after the adb keys of the computers you
  allow.

From an allowed computer: `adb connect <the phone's ZeroTier address>:5555`. The settings page
shows the exact line.

## Updates

The manager offers a new build as a module update when there is one. Two channels:

| Channel | Built from | When | Update file |
| --- | --- | --- | --- |
| stable | ZeroTier's latest release | started by hand | `update.json` |
| nightly | ZeroTier's development branch | every night, if anything changed | `update-nightly.json` |

Every release says what changed, and the manager shows the same text before it installs an
update. A zip follows the channel it was built for; to change channel, install a zip of the
other one once. Nightly builds contain ZeroTier code that has not been released yet. Expect breakage.

An update takes over at once. The ZeroTier link is only interrupted, for a few seconds, when
the daemon itself changed.

## How it works

- `service.sh` is a loop: at boot, then every few minutes, and whenever a setting changes, it
  makes the system match the settings. All functions are in `common.sh`.
- The daemon's own traffic does not go through your VPN app: ZeroTier binds its sockets to the
  real network interfaces and ignores interfaces named `tun*`, and Android lets root sockets
  that are bound to an interface use that interface's routing table.
- Android only consults its own per-network routing tables. For every network the daemon has
  joined, the module adds a rule `to <network> lookup <table>` at priority 9000, ahead of the
  VPN rules.
- adb: the module sets `service.adb.tcp.port`, restarts `adbd` once, and guards the port with
  the chain `ZT_ADB` in `iptables` and `ip6tables`.
- Settings, log and identity live in `/data/adb/zerotier-one`, outside the module folder, so
  updates and reinstallation keep them. Removing the module leaves that folder; delete it by
  hand to forget the identity.

Not supported on purpose: a default route or DNS through ZeroTier. Both would fight with the
VPN app this module is meant to live next to.

## Command line

```sh
su -c 'sh /data/adb/modules/zerotier_root/zt.sh info'        # zerotier-cli for this daemon
su -c 'sh /data/adb/modules/zerotier_root/service.sh --once' # apply the settings now
su -c 'cat /data/adb/zerotier-one/zerotier_root.log'
```

## Build it yourself

```sh
build/build.sh 1.16.2     # a ZeroTier release tag, or a branch such as dev
build/package.sh local    # writes dist/zerotier_root-...zip
```

Needs git, make, zip and an aarch64 cross compiler (`aarch64-linux-gnu-gcc`). The settings
page can be previewed on a computer: opened outside the manager, `module/webroot/index.html`
shows made-up data and every control works against it.

## Licence

The module's own files: MIT. The daemon in the zips: ZeroTier's, MPL-2.0, without their
non-free parts. Details in `NOTICE.md`.

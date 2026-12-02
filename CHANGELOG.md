# Changes

## 1.3.1

- Fixed: after an update that took over without a reboot, the previous service loop could
  keep running next to the new one for up to one check interval.

## 1.3

- Settings, log and the list of adb devices moved out of the module folder to
  `/data/adb/zerotier-one`, so that an update cannot lose them.
- An update takes over at once, without a reboot. The ZeroTier link is only interrupted when
  the daemon itself changed.
- adb over ZeroTier is opt-in. A first installation asks with the volume keys; no answer
  means no.
- New: choose which devices may use adb. They are recognised by their ZeroTier identity, not
  by an address.
- New on the settings page: per-network switches (managed addresses and routes, routes to
  public addresses), which connections ZeroTier may use (mobile data, Wi-Fi, IPv6, TCP relay),
  start with the phone, check interval, restart.
- The adb port is not opened when its firewall guard cannot be put in place.
- Updates through the manager: stable builds follow `update.json`, nightly builds follow
  `update-nightly.json`.

## 1.2

- Fixed: ZeroTier could stay offline after a reboot. The daemon was told to ignore a mobile
  interface by its number, and the modem hands those numbers out differently on every boot.
- The log says whether the daemon is online, and explains itself when it stays offline.

## 1.1

- Settings page (WebUI).
- No gap in the adb firewall guard while the port changes.

## 1.0

- ZeroTier as a root service next to a VPN app; adb on a fixed port over ZeroTier.

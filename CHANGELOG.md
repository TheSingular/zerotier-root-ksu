# Changelog

What changed in the module, newest first. The version is the module's own; every release also
names the ZeroTier version its daemon was built from.

The section "Unreleased" collects what is on the main branch but not yet in a stable release.
Nightly builds contain it. `build/notes.sh` turns a section into the notes of a release, and a
stable build refuses to start when its version has no section here.

## [Unreleased]

Nothing yet.

## [1.3.1] - 2026-12-02

### Fixed

- After an update that took over without a reboot, the previous service loop could keep
  running next to the new one for up to one check interval. Android's shell puts off a stop
  signal while it waits for a command to finish; the update now ends that wait as well.
  Removing the module had the same weakness and is fixed the same way.

## [1.3] - 2026-12-02

First public release.

### Added

- Updates through the manager's update button. Stable builds follow `update.json`, nightly
  builds follow `update-nightly.json`.
- An update takes over at once, without a reboot. The ZeroTier link is only interrupted, for
  a few seconds, when the daemon itself changed.
- adb over ZeroTier: choose which devices may connect. They are recognised by their ZeroTier
  identity, which a member of the network cannot fake, and not by an address.
- The installer asks about adb over ZeroTier with the volume keys on a first installation.
  No answer within 20 seconds means no.
- Settings page, per network: managed addresses and routes on or off, routes to public
  addresses on or off.
- Settings page, connections: whether ZeroTier may use mobile data, Wi-Fi, IPv6, and a TCP
  relay as a last resort. A change applies without restarting the daemon.
- Settings page, service: start with the phone, how often the service checks itself, restart.

### Changed

- adb over ZeroTier is off unless you switch it on. An installation that had it on keeps it
  on, open to every member of the joined networks, as before.
- Settings, the log and the list of adb devices live in `/data/adb/zerotier-one`, outside the
  module folder, so that an update or reinstallation cannot lose them. Values from 1.2 are
  taken over.
- The daemon's `local.conf` is written from the settings. Changes made to that file by hand
  are overwritten.

### Security

- The adb port is not opened unless its firewall guard is in place and has been checked.
  If the guard fails later, the port is closed.

## [1.2] - 2026-12-02

Not published.

### Fixed

- ZeroTier could stay offline after a reboot. The daemon was told to ignore one mobile
  interface by its number, and the modem hands those numbers out differently on every boot,
  so the ignored interface could be the one carrying mobile internet. Only interfaces that
  are virtual by nature are excluded now.

### Added

- The log says whether the daemon is online, and when it stays offline it names the
  interfaces the daemon uses and the one Android uses.

## [1.1] - 2026-12-02

Not published.

### Added

- Settings page in the manager (WebUI): service on and off, networks, the adb port, peers and
  log.

### Fixed

- While the adb port was being changed, the old port was briefly reachable without its
  firewall guard. Old and new port are now both guarded until the change is complete.
- A run started from an adb shell was cut short by the restart of the debugging service it
  had triggered itself, and blocked later runs for two minutes.
- The daemon no longer stops when the program that started it goes away.

## [1.0] - 2026-12-02

Not published.

### Added

- ZeroTier's daemon as a root service next to a VPN app, with a routing rule for every joined
  network.
- adb on a fixed TCP port that only answers over ZeroTier.

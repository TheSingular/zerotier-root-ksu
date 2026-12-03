### Fixed

- After an update that took over without a reboot, the previous service loop could keep
  running next to the new one for up to one check interval. Android's shell puts off a stop
  signal while it waits for a command to finish; the update now ends that wait as well.
  Removing the module had the same weakness and is fixed the same way.

### Build

- ZeroTier `1.16.2` at commit [`fc5c3ec22090`](https://github.com/zerotier/ZeroTierOne/commit/fc5c3ec22090b5b2a0f274e863651fe9ca489bf4), unmodified, without its non-free parts.
- Built 2026-12-02T20:06Z with aarch64-linux-gnu-gcc (Ubuntu 13.3.0-6ubuntu2~24.04.1) 13.3.0.
- `bin/zerotier-one` in the zip: sha256 `840489d382d83134eaac83c31cf25411bbb39c0792a9e3822c0e6b9b607141c0`.

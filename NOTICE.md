# What is in the zips, and under which licences

The files in this repository (the module's scripts, its settings page, the build scripts) are
under the MIT licence, see `LICENSE`.

The release zips also contain `bin/zerotier-one`, which is not part of this repository. It is
built by `build/build.sh` from the unmodified source of
[ZeroTierOne](https://github.com/zerotier/ZeroTierOne); `bin/BUILD-INFO.txt` in every zip
names the exact commit, the compiler and the flags.

- ZeroTier's own code in that binary is under the Mozilla Public License 2.0
  (`LICENSE-MPL.txt` in their repository). Its source is their repository at the commit named
  in `BUILD-INFO.txt`.
- ZeroTier's non-free ("source available") network controller is **not** built in: the build
  leaves `ZT_NONFREE` and `ZT_CONTROLLER` unset.
- The binary includes third-party code that ZeroTier ships under `ext/` in their repository,
  each under its own permissive licence found there: cpp-httplib, http-parser, nlohmann/json,
  miniupnpc, libnatpmp, prometheus-cpp-lite and the OpenTelemetry API headers.
- It is linked statically against the GNU C library (LGPL-2.1-or-later) and the GCC runtime
  libraries (GPL-3.0 with the GCC Runtime Library Exception). Everything needed to rebuild and
  relink it is the upstream source plus `build/build.sh`.

ZeroTier is a trademark of ZeroTier, Inc. This project is not affiliated with or endorsed by
ZeroTier, Inc.; it only packages their daemon.

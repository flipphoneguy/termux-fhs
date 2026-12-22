# termux-fhs

Run regular Linux programs in Termux on a rooted phone, without proot, patching or wrappers.

Android doesn't have the standard Linux paths (`/lib`, `/usr`, `/tmp`, `/etc/resolv.conf`, ...). This script adds them as symlinks into Termux, so many downloaded glibc binaries and scripts that expect a normal Linux layout just run. For example, Claude Code's official installer works as is:

```
$ curl -fsSL https://claude.ai/install.sh | bash
$ claude --version
2.1.354 (Claude Code)
```

The name comes from the [Filesystem Hierarchy Standard](https://refspecs.linuxfoundation.org/fhs.shtml), the spec for where things live on Linux.

> [!WARNING]
> This writes to your system partition. It was written for one phone (see [Tested on](#tested-on)) and may not work, or may break things, on yours. Read the script first, change it to fit your device, and only run it if you accept the risk.

## Why

Termux packages are built for Android's libc (Bionic) and for paths under `$PREFIX`. Two things still break:

- **Prebuilt glibc binaries** (opencode, Claude Code, most GitHub release binaries) ask for their loader at `/lib/ld-linux-aarch64.so.1`, which doesn't exist, so the kernel says "No such file or directory" even though the binary is right there. The usual workarounds have problems: under `grun` the program's own exe path becomes the glibc loader, so anything that re-runs itself breaks (opencode's background server, for one), and a patched interpreter has to be redone after every update. In testing, `grun -c` (which also rewrites the rpath) left opencode segfaulting.
- **Hardcoded paths** like `#!/usr/bin/env`, `#!/bin/bash`, `/tmp` and `/etc/resolv.conf`. termux-exec (`LD_PRELOAD`) rewrites shebangs, but only inside Bionic processes. glibc programs can't load it at all.

Bionic programs never look in `/lib`, so these links don't change how normal Termux packages run. Each binary picks its own loader from its ELF header.

## Requirements

- An aarch64 phone with [Termux](https://termux.dev) from F-Droid or GitHub
- Root, with `sudo` in Termux (or edit the script to use `su -c`)
- A system partition that can be remounted read-write (verity disabled)

## Install

1. Install Termux's glibc packages:
   ```sh
   pkg install glibc-repo
   pkg install glibc gcc-libs-glibc
   ```
2. Clone the repo, read `fhs.sh`, and create the links:
   ```sh
   git clone https://github.com/flipphoneguy/termux-fhs
   cd termux-fhs
   ./fhs.sh               # shows what's missing, changes nothing
   sudo ./fhs.sh apply
   ```
3. Add `unset LD_PRELOAD` to the end of your `~/.bashrc` or `~/.zshrc` and open a new session. glibc programs crash without this, see [LD_PRELOAD](#ld_preload).

## Usage

```sh
./fhs.sh               # status (default, read-only, no root needed)
sudo ./fhs.sh apply    # create missing entries
sudo ./fhs.sh undo     # remove what this script created
```

`apply` and `undo` remount `/` read-write, make their changes, and remount it read-only again (also on error). Both are safe to re-run.

Status shows one of these for each path:

- `ok`: present and pointing where it should
- `missing`: not created yet
- `conflict`: something else is at that path; `apply` skips it and `undo` leaves it alone

The script never overwrites anything. `undo` only removes links that still point into Termux, and directories only if they're empty.

## What it adds

| Path | Points to | Why |
|---|---|---|
| `/lib` | `$PREFIX/glibc/lib` | glibc loader and libs for downloaded binaries |
| `/usr` | `$PREFIX` | `#!/usr/bin/env ...` without termux-exec |
| `/tmp` | `$PREFIX/tmp` | tools that hardcode `/tmp` |
| `/system/bin/bash` | `$PREFIX/bin/bash` | `#!/bin/bash` without termux-exec |
| `/system/etc/resolv.conf` | `$PREFIX/etc/resolv.conf` | DNS for Bun, static Go and glibc programs |
| `/system/etc/ssl/certs/ca-certificates.crt` | `$PREFIX/etc/tls/cert.pem` | CA bundle where glibc, Go and Rust tools look |

`/bin` and `/etc` are already Android's own symlinks to `/system/bin` and `/system/etc`, so the `/system` entries show up as `/bin/bash`, `/etc/resolv.conf` and `/etc/ssl/certs/...`. The script creates `/system/etc/ssl` and `/system/etc/ssl/certs` if they don't exist.

To add your own paths, edit the `ENTRIES` list at the top of `fhs.sh`. Each entry names an existing path to copy the SELinux label from, so apps can read the new link the same way.

## LD_PRELOAD

Termux sets `LD_PRELOAD` to termux-exec, which is a Bionic library. The glibc loader can't load it, so glibc programs die with `libc.so: invalid ELF header` while it's set. This script doesn't touch your shell config; you have two options:

- **Unset it globally** (`unset LD_PRELOAD` in your shell rc). glibc programs then just run. termux-exec's main job is rewriting shebangs like `/usr/bin/env` and `/bin/bash` to `$PREFIX`, and with these links in place those paths are real, so there's little left for it to do.
- **Keep it** and clear it only when starting glibc programs, e.g. `alias opencode='LD_PRELOAD= ~/.opencode/bin/opencode'`. Anything those programs run inherits the cleared variable, so the links still matter there.

Things that behave differently without termux-exec:

- `#!/bin/sh` runs Android's shell (mksh) instead of Termux's `sh`. Both are POSIX shells, so most scripts won't notice.
- Shebangs pointing at paths that aren't linked (like `#!/bin/python3` or `#!/bin/zsh`) fail. Add an entry for them if you need them.
- Termux builds that target Android 10 or newer (the Google Play build) rely on termux-exec to run binaries from app data at all. On those, don't unset it. The F-Droid and GitHub builds target SDK 28 and don't need it for that.

## Tested on

- Android 14, aarch64, kernel 5.10, rooted with Magisk, verity disabled
- Termux 0.119.0-beta.3 (GitHub build, targetSdk 28), termux-exec 2.5.0
- With `LD_PRELOAD` unset:
  - Claude Code 2.1.354 from the official installer (TUI, built-in `grep`/`find`, tool runs)
  - opencode 2.1.1 (TUI, background server, tool runs)
  - `#!/usr/bin/env bash`, `#!/bin/bash` and `#!/usr/bin/env python3` scripts
  - git, nvim and curl from Termux, to check that normal packages still work

## Limitations

- **Unsupported syscalls.** This only fixes paths. Android blocks some of the system calls that Linux programs can make, and older phone kernels don't have the newer ones. A program that needs one of those still fails, often with `Bad system call`, and no symlink can fix that. Try [proot-distro](https://github.com/termux/proot-distro) or a chroot for those, though they still use your phone's kernel.
- **Termux-only.** The targets live in Termux's private data dir, so only Termux and root can follow these links. Other apps and Android itself are unaffected.
- **Lost on system updates.** These are real files on the system partition. An OTA or reflashing system removes them; run `sudo ./fhs.sh apply` again afterwards.
- **Root detection.** Magisk can't hide real files on the system partition. Banking apps usually check for `su` and Magisk, not `/usr` or `/lib`, but if an app starts complaining after `apply`, try `undo` first.
- **Missing glibc libraries.** If a glibc binary needs a library that isn't in `$PREFIX/glibc/lib`, the loader falls back to `/usr/lib`, which is Termux's Bionic libs, and fails with an `invalid ELF header` error. Install the glibc package that provides it: `pkg install <name>-glibc`.

## License

[GPL-3.0](LICENSE)

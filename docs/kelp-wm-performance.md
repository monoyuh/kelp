# Kelp WM performance and footprint

Kelp WM is the in-tree, stripped fork of IceWM 4.2.0 in `packages/kelp-wm`.
This note records what was measured, how, and what the numbers mean. The
short version:

- 61,203 lines of C++ (48,512 in 81 `.cc`/`.c` files, 12,691 in 112 headers),
  a 1.22 MiB stripped x86-64 binary, and 154 KiB of runtime XPM/theme/config
  data (plus 4 KiB KelpAurora overlay and 24 KiB of core bitmap fonts).
- The WM links only `libX11`, `libXext` (SHAPE) and `libXpm`; there is no
  Xft/fontconfig/freetype, XRender, XComposite, XDamage, Imlib2, session
  manager, sound or animation code in the binary.
- Idle CPU is 0.000% over a 10-second sample from the running desktop.
- Under a full 8-CPU `stress-ng --cpu 8` load, median interactive latency
  rose from **37–73 ms idle to 57–106 ms loaded** (median-of-block-medians
  for map, activate/raise and Alt-Tab); every measured operation succeeded.

> **Measurement caveat.** No native x86-64 Kelp machine was available for
> this round, so all runtime figures below were taken inside `qemu-x86_64`
> user-mode emulation plus `proot` on an 8-CPU aarch64 host, with `Xvfb`
> as the X server. Absolute milliseconds are inflated by emulation and
> host noise (the host is shared); treat them as relative numbers and
> ratios, and re-run `packages/kelp-wm/bench/xbench.c` on real hardware for
> native figures. Static figures (source, binary, libraries, data) are
> native.

## What keeps the WM responsive

- **The X server does the window work.** Window move/resize/configure/map
  are plain X11 requests; there is no compositor and no off-screen pixmap
  per frame. **There is no animation system or animation stub anywhere in
  Kelp WM, and none is planned:** minimize is a direct iconify
  (`IconicState` / unmap) and restore is a direct map, with no intermediate
  frames, timers, shape tweening or `animateIconify`-style theme option.
  Minimize, restore, workspace switch and window changes are immediate.
- **Non-blocking event loop.** `YXApplication::handleXEvents()` drains at
  most 128 queued events per pass and issues a single `XFlush()` per
  non-empty batch, then returns to the poll loop so timers, keyboard input
  and expose handling stay fair under floods of motion/configure events.
  The event path performs no file I/O, no font loading, no icon decode and
  no `fork`/`exec`.
- **Cached rendering.** Each frame title bar caches its rendered title as
  an `YPixmap` keyed on width, height, focus state, title, tab count and
  scroll-button state (`YFrameTitleBar::fTitleCache` in `wmtitle.cc`);
  repaints copy the cached drawable. Icons are decoded to pixmaps once and
  cached. The taskbar clock is the only periodic redraw, and the CPU,
  memory, network and mailbox applets are off by default so the idle
  desktop does not poll `/proc` or the network.
- **No separate session process.** Kelp WM itself runs the first executable
  `startup` file it finds (normally `~/.icewm/startup`). The `icesm`
  helper from IceWM was removed; ACPI/session management are not linked.
- **Scheduling priority.** At startup `raiseWMAllocAndPriority()` tries
  `SCHED_RR` (priority 1), then `SCHED_FIFO` (priority 1), then
  `setpriority(-10, -5, -1)` in that order, and finally
  `mlockall(MCL_CURRENT | MCL_FUTURE)` (best effort, so the WM is not
  paged out while handling input). The first successful step is logged at
  startup, e.g. `scheduler: nice -10 (SCHED_RR unavailable)`.

## Benchmark method

The client is [`packages/kelp-wm/bench/xbench.c`](../packages/kelp-wm/bench/xbench.c),
a small Xlib + XTest program that drives a live WM with three of its own
windows (409x260, `_NET_WM_NAME` + class hints) and reports per-cycle
latencies:

| Metric | Start event | End condition |
| --- | --- | --- |
| `map` | `XMapRaised()` on a fresh temporary window | `MapNotify` for that window |
| `activate/raise` | `_NET_ACTIVE_WINDOW` client message to a background client | `_NET_ACTIVE_WINDOW` on root names the target **and** it is last in `_NET_CLIENT_LIST_STACKING` |
| `alt-tab popup` | XTest `Tab` press while `Alt` is held | the WM's `IceSwitch` switcher window is viewable |
| `alt-tab commit` | XTest `Alt` release after a 20 ms dwell | switcher gone and a different benchmark window is active |
| `alt-tab total` | `Tab` press | `popup + commit` (excludes the fixed settle/dwell sleeps) |

Each cycle first maps and destroys one temporary window, then does one
EWMH activate/raise and one Alt-Tab round trip. The binary runs 3 warm-up
cycles before recording. At the end it activates `wins[1]` and prints the
active window and top-of-stacking window (both matched in every run).

Commands (client is at the repository path above; build with
`cc -O2 -o xbench packages/kelp-wm/bench/xbench.c -lX11 -lXtst`):

```sh
# inside a running Kelp WM session
xbench bench 3 15 2500                  # idle run (15 recorded cycles)
stress-ng --cpu "$(nproc)" --cpu-method matrixprod --timeout 60s &
xbench bench 3 15 3500                  # loaded run while stress-ng saturates all CPUs
```

The reported run interleaved three idle and three loaded blocks
(I, L, I, L, I, L), 15 recorded cycles each, after an idle warm-up; every
loaded block started after 6 s of stress and `stress-ng` was fully stopped
between blocks. Host CPU utilisation from `/proc/stat` was 31–34% during
idle blocks (the benchmark's own emulated processes plus unrelated host
work) and 96–97% during loaded blocks, with 10 `stress-ng` processes
present.

Harness details for this run:

- Host: aarch64 Alpine, 8 CPUs, shared. Guest: x86-64 glibc Kelp rootfs
  built from `packages/kelp-wm/build.sh` (release binary built with
  `-O3`, linked with `-Wl,-s`), run through `qemu-x86_64` + `proot`.
- X server: `Xvfb :99 -screen 0 1280x800x24`, font path limited to the
  minimal `font-misc-misc` subset from `packages/font-misc-misc`.
- WM configuration: the `/etc/skel/.icewm` preferences, menu, keys and
  KelpAurora theme from `packages/kelp-desktop`, with the `startup` hook
  removed for the benchmark runs so no terminal was running.
- The WM stayed at `nice -10` (the SCHED_RR/FIFO branches are unavailable
  in this container; see below) for the whole idle/loaded comparison.

## Results: idle vs. 100% CPU load

Aggregated over three blocks per condition (values in milliseconds;
"median" is the median of the three block medians, "p95" the median of the
three block p95 values, and the range is the spread of the block medians):

| Operation | Idle median | Idle p95 | Idle block range | Loaded median | Loaded p95 | Loaded block range | Median change |
| --- | ---: | ---: | --- | ---: | ---: | --- | ---: |
| `map` | 37.1 | 43.1 | 36.2–40.8 | 57.5 | 78.8 | 54.6–65.0 | +55% |
| `activate/raise` | 38.5 | 47.1 | 34.7–41.9 | 68.0 | 84.4 | 52.7–73.1 | +77% |
| `alt-tab popup` | 48.8 | 63.6 | 43.5–56.7 | 67.9 | 99.9 | 62.9–68.2 | +39% |
| `alt-tab commit` | 25.6 | 27.5 | 25.3–26.8 | 36.1 | 69.9 | 33.5–36.8 | +41% |
| `alt-tab total` | 73.2 | 91.2 | 69.0–84.5 | 106.3 | 144.6 | 105.7–108.1 | +45% |

- All 90 recorded cycles (45 idle, 45 loaded) plus the warm-up cycles
  completed every operation; zero Alt-Tab cycles failed and every final
  stacking check passed. An earlier standalone Alt-Tab stress run on the
  same binary also passed all cycles.
- The largest increase is on `activate/raise`, which waits for both the
  active-window property and a restack; Alt-Tab popup still appears in
  under 70 ms median on the emulated, fully loaded machine.
- Per-block medians for the interleaved run (I = idle, L = stress-ng
  load; same order as executed):

| Block | `map` | `activate/raise` | `alt-tab popup` | `alt-tab commit` | `alt-tab total` |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 I | 40.8 | 41.9 | 56.7 | 26.8 | 84.5 |
| 2 L | 54.6 | 68.0 | 62.9 | 36.8 | 105.7 |
| 3 I | 36.2 | 34.7 | 48.8 | 25.3 | 73.2 |
| 4 L | 65.0 | 73.1 | 67.9 | 33.5 | 106.3 |
| 5 I | 37.1 | 38.5 | 43.5 | 25.6 | 69.0 |
| 6 L | 57.5 | 52.7 | 68.2 | 36.1 | 108.1 |

### Scheduling priority experiment

The container running the harness has no `CAP_SYS_NICE` for real-time
scheduling and no `mlockall` allowance, so the WM logged:

```
04:24:08.983: KelpWM: scheduler: nice -10 (SCHED_RR unavailable)
04:24:08.992: KelpWM: mlockall unavailable: Cannot allocate memory
```

`/proc/<pid>/stat` confirmed `nice = -10` on the WM process while it ran.
To see what the boost is worth under saturation, two extra loaded blocks
were run at `nice 0` (reset externally with `setpriority`) and two at
`nice -10`, 15 cycles each, under the same `stress-ng --cpu 8` load:

| Loaded condition | `map` | `activate/raise` | `alt-tab popup` | `alt-tab commit` | `alt-tab total` |
| --- | ---: | ---: | ---: | ---: | ---: |
| `nice 0` (med of 2 blocks) | 57.9 | 51.3 | 59.8 | 38.9 | 104.5 |
| `nice -10` (med of 2 blocks) | 66.4 | 69.7 | 62.7 | 43.4 | 109.6 |

In this emulated harness the `nice -10` boost did **not** produce a
measurable improvement: the differences are within the block-to-block
noise (compare the loaded block range above: totals 105.7–108.1 ms in the
main run). That is not surprising here, because latency is dominated by
the emulated client, Xvfb and TCG overhead rather than by CFS run-queue
share. The boost is kept because it is cheap and only matters when the WM
must compete for a run queue, which this harness cannot faithfully model.
Likewise, `SCHED_RR`/`SCHED_FIFO` and `mlockall` could not be exercised in
the container; on a boot where the session user has `CAP_SYS_NICE` /
`CAP_IPC_LOCK` (the live ISO's root session), the earlier branches are
tried first and log which one succeeded. A non-root session without those
capabilities or an `RLIMIT_NICE` allowance stays at `nice 0` and logs
`could not raise scheduling priority` once at startup.

## Footprint

### Static

| Item | Value |
| --- | --- |
| Source | 61,203 lines in 193 files: 48,512 lines in 81 `.cc`/`.c` files, 12,691 lines in 112 `.h` files (slightly above the ~60k soft target) |
| Binary | 1,283,504 bytes (1.22 MiB), stripped ELF x86-64 |
| Allocated sections | `.text` 906,384 B, `.rodata` 239,284 B, `.data` 75,544 B, `.bss` 41,272 B |
| Linked libraries (`DT_NEEDED`) | `libX11.so.6`, `libXext.so.6`, `libXpm.so.4`, `libm.so.6`, `libc.so.6`, `ld-linux-x86-64.so.2`, `libpthread.so.0`, `libdl.so.2` |
| Runtime XPM/theme/config data | 157,903 bytes in 123 files under `/usr/share/icewm` (icons, taskbar art, default theme, keys/menu/programs/toolbar/winoptions templates) |
| KelpAurora overlay | 4,260 bytes in 2 files (colors-only theme, no wallpaper decoder) |
| Core bitmap fonts | 25,023 bytes in 7 files (`6x13`, `7x13`, `7x13bold`, `9x15bold`, `cursor`, `fonts.alias`, `fonts.dir`) |
| Configured options | `corefonts libxpm shape` (`kelp-wm --configured`) |

No Xft, fontconfig, freetype, XRender, XComposite, XDamage, XFixes,
Xcursor, Xrandr, Xinerama, XRes, Imlib2, gdk-pixbuf, libpng/libjpeg,
libsvg, fribidi, iconv or session-management libraries are linked. (The
harness build used zig's C++ driver, which links its C++ runtime
statically, hence no `libstdc++` in this binary's `DT_NEEDED` list; the
regular Kelp cross build with `g++` adds `libstdc++.so.6` from
`gcc-runtime`, which `meta.env` already lists as a dependency.) Note
that `libX11` itself may `dlopen` `libXcursor.so.1` at runtime when the
image provides it (the X11 stack ships `libXcursor` for Xorg); that is
libX11's cursor-theme hook, not a link-time dependency of Kelp WM, and
window rendering uses only core X fonts and XPM pixmaps.

### Runtime (emulated harness)

Measured on the final binary with `HOME` pointing at the benchmark
configuration (taskbar monitor applets off, clock enabled):

| Measurement | Value |
| --- | --- |
| `VmRSS` at idle | 15,820 kB (observed range over the session 13,172–15,828 kB) |
| `PSS` (`smaps_rollup`) at idle | 15,036 kB (private dirty 11,336 kB, shared clean 1,560 kB) |
| `VmHWM` (peak) | 17,772 kB after all benchmark runs |
| `VmSize` | 153,492 kB (dominated by `qemu-x86_64`'s ~150 MB address-space reservation) |
| Threads | 2 (`qemu-x86_64` always shows a helper thread; the guest WM is single-threaded) |
| Idle WM CPU | 0.000% over 10.00 s (0 clock ticks of 100 Hz) |
| WM CPU during the active benchmark | 26–36% of one host CPU while being driven by another emulated process |
| `nice` | -10 |
| Emulator baseline | `qemu-x86_64 /bin/sleep` idles at 6,552 kB RSS / 149,892 kB VmSize, so the WM's own incremental RSS under emulation is roughly 7–9 MB |
| `Xvfb` for comparison | 38,892 kB RSS (emulated X server, 1280x800x24) |

The idle desktop consumed zero measurable CPU in a 10-second window, and
the benchmark workload never pushed the emulated WM above about a third of
one CPU. Native RSS on real x86-64 hardware was not measured this round;
the emulator baseline above is the best available estimate of the
guest-only share.

## Functional checks on the final binary

- Starts under Xvfb, takes over with `--replace`, maps the taskbar, the
  `Workspaces` applet and the `Kelp WM 4.2.0 (Linux/x86_64)` supporting
  window with `WM_CLASS` `("kelp-wm" "KelpWM")`.
- `~/.icewm/startup` is executed once at session start (marker file
  written) and `/usr/share/icewm/startup` is the fallback from the
  installed data directory.
- `Ctrl+Alt+Right` / `Ctrl+Alt+Left` switch workspaces (1 → 2 → 1 on the
  three-desktop default) and update `_NET_CURRENT_DESKTOP`.
- Client `xdotool`-style resize/move requests are applied (500x300 client
  moved to 300,200 ended at 500x300 absolute +302,+226) and the frame
  title bar/buttons follow.
- Minimize and restore are immediate: a `WM_CHANGE_STATE` `IconicState`
  request switched the client from `IsViewable`/`Normal` to
  `IsUnMapped`/`Iconic` (active window cleared, geometry unchanged) and an
  EWMH `_NET_ACTIVE_WINDOW` request mapped it back to
  `IsViewable`/`Normal` and active again; no intermediate animation frames
  exist in the WM to run.
- Alt-Tab opens the switcher, cycles focus live, and commits on Alt
  release; the EWMH stacking list matches the top window afterwards.
- No PNG/icon/font warnings are logged with only the minimal runtime data
  and `font-misc-misc` fonts installed.

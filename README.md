# afni_install_shenanigans

Shell helper functions for running [AFNI](https://afni.nimh.nih.gov/) (a neuroimaging analysis
toolkit) via Docker, without touching your system's Python or R install. Built for and tested on
an Apple Silicon (M-series) Mac.

AFNI's own Docker instructions are [here](https://afni.nimh.nih.gov/pub/dist/doc/htmldoc/background_install/container.html).
This repo wraps them into a few convenience functions and fixes a couple of gaps in those
instructions for Apple Silicon specifically (no arm64 image, X11/XQuartz forwarding, and a
security issue in the docs' suggested `xhost` command — see below).

## Prerequisites

- [Docker](https://docs.docker.com/desktop/setup/install/mac-install/) installed and running
- [XQuartz](https://www.xquartz.org/) installed (just the app — no configuration needed, the
  functions below handle that automatically)

Nothing else. No changes to your system Python, R, or `PATH`.

## Install

```
git clone https://github.com/edwardclem/afni_install_shenanigans.git
```

Then add this line to your `~/.bashrc` or `~/.zshrc`:

```
source /path/to/afni_install_shenanigans/afni_docker_functions.sh
```

Open a new shell (or `source` it directly) and the functions below are available.

## Functions

| Function | What it does |
|---|---|
| `afni_python script.py [args...]` | Runs a Python script inside the container |
| `afni_rscript script.R [args...]` | Runs an R script inside the container |
| `afni_gui [args...]` | Launches the `afni` GUI viewer |
| `afni_suma [args...]` | Launches the `suma` surface viewer |
| `afni_interactive [command...]` | Drops into an interactive shell (or runs `command` instead) |

All five auto-mount your current directory (wherever you run them from) into the container, and
set that as the container's working directory - so relative paths behave the same as running
natively. Only the directory you're actually in is visible inside the container; mounting all of
`$HOME` used to be the default but could trip AFNI's startup directory scanning on unrelated stuff
elsewhere under `$HOME` (broken symlinks, huge directories, cloud-sync placeholder files, etc).

```
cd ~/data/subject01
afni_python preprocess.py
afni_gui
```

## Notes for Apple Silicon

The official AFNI Docker images (`afni/afni_make_build`, `afni/afni_cmake_build`) are published
`linux/amd64`-only — there's no native arm64 build. These functions pass `--platform linux/amd64`
on every run, which Docker Desktop transparently emulates via Rosetta. Fine for interactive work
and single-subject pipelines; expect some slowdown on compute-heavy batch/group jobs compared to
a native build.

## Why afni_gui passes -no_detach

`afni` normally forks itself into the background and lets its launching process exit immediately
("AFNI is detached from terminal") — harmless at a regular terminal, but fatal under
`docker run --rm`, which tears the whole container down the instant its foreground process exits.
Without `-no_detach` the GUI windows appear and then vanish together a couple seconds later, with
no error. `afni_suma` doesn't need this — `suma` doesn't fork the same way.

## Security note on X11 forwarding

Getting the `afni`/`suma` GUI working through Docker requires XQuartz to accept TCP connections
(so the container can reach it via `host.docker.internal`). AFNI's own docs suggest enabling that
and then running `xhost + $(hostname)` to allow it.

Don't do that. Two problems with it on macOS + Docker Desktop:

1. XQuartz's TCP listener binds to **all network interfaces**, not just Docker's internal
   networking — confirmed via `lsof -iTCP:6000`. Combined with an unscoped `xhost +`, any device
   on your LAN could connect to your X11 display with no authentication (screen capture, keystroke
   logging, synthetic input).
2. `xhost + $(hostname)` resolves to *your Mac's own LAN IP* — but the container actually connects
   from Docker Desktop's internal gateway address, a different IP entirely. So it doesn't even
   authorize the right host.

`afni_gui`/`afni_suma`/`afni_interactive` scope `xhost` trust to `localhost` instead. Docker
Desktop proxies the container's connection through loopback on the Mac side, so this matches the
real traffic path while still rejecting an actual device elsewhere on your LAN (which would
present a different source address). See `_afni_ensure_x11` in `afni_docker_functions.sh`.

## What's actually self-contained vs. not

AFNI's Python tooling (`afni_proc.py`, QC report generation, etc.) and its R-based group-stats
programs (`3dMEMA`, `3dLME`, `3dMVM`, `RBA`, ...) are bundled inside the image with the specific
Python/R versions and packages they need. None of that touches your host interpreters — anything
that crosses the container boundary does so as files (BRIK/HEAD or NIfTI), not as an importable
library.

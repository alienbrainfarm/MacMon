# CLAUDE.md

MacMon: a live macOS system monitor. Menu bar app (Swift/AppKit) wrapping a local stats server (Python,
standard library only) and a single-page dashboard.

## Layout

- `server.py` – samples CPU (Mach `host_processor_info` via ctypes), memory (`vm_stat`), GPU and disk
  (`ioreg`), network (`netstat -ib`) and processes (`ps`) once a second; serves `index.html` and
  `/api/stats` (`?history=1` adds the last 180 samples). Binds 127.0.0.1; `MACMON_PORT` sets the port
  (default 8765). Rejects requests whose Host isn't 127.0.0.1/localhost on that port.
- `index.html` – dashboard, vanilla JS + canvas charts, polls `/api/stats` every second.
- `app/MacMon.swift` – menu bar app: runs the bundled `server.py` on port 8777 with
  `MACMON_WATCH_PARENT=1` (server exits when the app does), draws the CPU graph and optional fixed-width
  text in the menu bar, shows the dashboard in a WKWebView popover, right-click menu for options and
  Launch at Login (SMAppService). `--login-on|--login-off|--login-status` switch the login item from a shell.
- `app/build.sh` – compiles, draws the icon (`make_icon.swift`), bundles, ad-hoc signs and installs to
  `~/Applications/MacMon.app`.

## Working on it

- Run the dashboard alone: `python3 server.py`, open http://127.0.0.1:8765
- Rebuild the app: `app/build.sh`, then `open ~/Applications/MacMon.app`. After a rebuild, check
  `~/Applications/MacMon.app/Contents/MacOS/MacMon --login-status` and re-run `--login-on` if needed.
- Keep the menu bar item a fixed width: values are padded to fixed character counts in a monospaced font.
- No dependencies beyond the macOS-provided `/usr/bin/python3` (3.9) and the Swift toolchain; keep it that
  way.

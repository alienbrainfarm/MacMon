# MacMon

A live system monitor for macOS: CPU (per core), memory, GPU, disk I/O, network and top processes.

![MacMon dashboard: CPU with per-core bars, memory breakdown and pressure, GPU, disk I/O, network and top processes](docs/screenshot.png)

- `server.py` – collects stats once a second (Python 3 standard library only) and serves the dashboard at http://127.0.0.1:8765
- `index.html` – the dashboard page
- `app/` – the native menu bar app, which bundles the two files above

## Menu bar app

```bash
app/build.sh
```

This builds `MacMon.app` and installs it to `~/Applications`. The menu bar shows a CPU graph; click it for the dashboard, right-click for options (menu bar contents, Launch at Login, Quit).

Login item from the command line:

```bash
~/Applications/MacMon.app/Contents/MacOS/MacMon --login-status   # or --login-on / --login-off
```

## Dashboard in a browser only

```bash
python3 server.py
```

## Security

See [SECURITY.md](SECURITY.md). The server only listens on `127.0.0.1` and only answers requests addressed to it.

## Licence

MIT, see [LICENSE](LICENSE).

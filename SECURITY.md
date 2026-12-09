# Security policy

MacMon is a single-user project: a menu bar app and a small local web server that show this Mac's CPU,
memory, GPU, disk, network and process activity. It isn't offered as a service, and only the current `main`
branch is maintained.

## Reporting a problem

Please don't describe a security problem in a pull request, issue or commit message. Contact the repository
owner privately through GitHub instead, with what you found, how to reproduce it, and what it could affect.
You'll get an answer as soon as the owner can look at it. A fix lands on `main` like any other change.

## Security model

- `server.py` listens on `127.0.0.1` only (port 8765 standalone, 8777 when the menu bar app runs it). It is
  read-only: it serves the dashboard page and a JSON snapshot of system statistics, and accepts no input
  beyond the request path.
- Requests must be addressed to `127.0.0.1:<port>` or `localhost:<port>`; any other `Host` header gets a 403,
  so a web page can't read the statistics through DNS rebinding. Responses carry no CORS headers, so other
  sites' scripts can't read them either.
- It runs with the permissions of the logged-in user, needs no administrator rights, and uses only the Python
  standard library and macOS's own tools (`vm_stat`, `ioreg`, `netstat`, `ps`, `sysctl`, `sw_vers`,
  `system_profiler`), called with fixed arguments and never through a shell.
- The menu bar app is signed ad hoc by `app/build.sh` and runs the `server.py` bundled inside it with
  `/usr/bin/python3`.

## What counts as a security problem

- a way to make the server execute commands, read or write files, or answer anything other than the
  dashboard and statistics;
- a way for a web page or another machine to read the statistics (process names, hostname, usage);
- the server listening on anything other than the loopback address;
- the app or server asking for, or needing, more privileges than the logged-in user has.

## Accepted risks

- Any program running on this Mac can read the statistics from the loopback port without authentication.
  They show nothing a local program can't already see with `ps`, `top` or `vm_stat`.
- The app isn't notarised. Build it from source on the Mac that runs it.

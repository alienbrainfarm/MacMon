#!/usr/bin/env python3
"""MacMon - a tiny live system monitor for macOS.

Standard library only. Samples CPU, memory, GPU, disk and network once a
second and serves a dashboard at http://127.0.0.1:8765
"""
import ctypes
import ctypes.util
import json
import os
import re
import socket
import subprocess
import threading
import time
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.environ.get("MACMON_PORT", "8765"))
HISTORY = 180  # seconds of history kept
HERE = os.path.dirname(os.path.abspath(__file__))
ALLOWED_HOSTS = {f"127.0.0.1:{PORT}", f"localhost:{PORT}"}


def run(cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=5).stdout
    except Exception:
        return ""


def sysctl(name):
    return run(["sysctl", "-n", name]).strip()


# ---------------------------------------------------------------- CPU (Mach)
_libc = ctypes.CDLL(ctypes.util.find_library("c"))
_libc.mach_host_self.restype = ctypes.c_uint
_task_self = ctypes.c_uint.in_dll(_libc, "mach_task_self_")
PROCESSOR_CPU_LOAD_INFO = 2


def cpu_ticks():
    """Per-core (user, system, idle, nice) tick counters."""
    count = ctypes.c_uint()
    info = ctypes.POINTER(ctypes.c_int)()
    info_cnt = ctypes.c_uint()
    kr = _libc.host_processor_info(
        _libc.mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
        ctypes.byref(count), ctypes.byref(info), ctypes.byref(info_cnt))
    if kr != 0:
        return []
    n = count.value
    out = [tuple(info[i * 4 + j] & 0xFFFFFFFF for j in range(4)) for i in range(n)]
    _libc.vm_deallocate(_task_self.value, ctypes.cast(info, ctypes.c_void_p),
                        ctypes.c_size_t(info_cnt.value * ctypes.sizeof(ctypes.c_int)))
    return out


# ---------------------------------------------------------------- Memory
MEM_TOTAL = int(sysctl("hw.memsize") or 0)


def memory():
    txt = run(["vm_stat"])
    m = re.search(r"page size of (\d+)", txt)
    page = int(m.group(1)) if m else 16384
    v = {k.strip().strip('"'): int(n) for k, n in re.findall(r"^([^:]+):\s+(\d+)\.", txt, re.M)}
    g = lambda k: v.get(k, 0) * page
    wired = g("Pages wired down")
    compressed = g("Pages occupied by compressor")
    purgeable = g("Pages purgeable")
    app = max(g("Anonymous pages") - purgeable, 0)
    cached = g("File-backed pages") + purgeable
    used = app + wired + compressed
    free = max(MEM_TOTAL - used - cached, 0)
    swap = {}
    sw = sysctl("vm.swapusage")
    for key in ("total", "used"):
        mm = re.search(key + r" = ([\d.]+)M", sw)
        swap[key] = float(mm.group(1)) * 1024 * 1024 if mm else 0
    level = sysctl("kern.memorystatus_level")
    pressure = 100 - int(level) if level.isdigit() else None
    return {
        "total": MEM_TOTAL, "used": used, "app": app, "wired": wired,
        "compressed": compressed, "cached": cached, "free": free,
        "swap_used": swap["used"], "swap_total": swap["total"],
        "pressure": pressure,
    }


# ---------------------------------------------------------------- GPU
def gpu():
    txt = run(["ioreg", "-r", "-d", "1", "-c", "IOAccelerator"])
    m = re.search(r'"Device Utilization %"=(\d+)', txt)
    r = re.search(r'"Renderer Utilization %"=(\d+)', txt)
    t = re.search(r'"Tiler Utilization %"=(\d+)', txt)
    mem = re.search(r'"In use system memory"=(\d+)', txt)
    return {
        "util": int(m.group(1)) if m else None,
        "renderer": int(r.group(1)) if r else None,
        "tiler": int(t.group(1)) if t else None,
        "mem": int(mem.group(1)) if mem else None,
    }


# ---------------------------------------------------------------- Disk
def disk_bytes():
    txt = run(["ioreg", "-c", "IOBlockStorageDriver", "-r", "-w", "0", "-d", "1"])
    rd = sum(int(x) for x in re.findall(r'"Bytes \(Read\)"=(\d+)', txt))
    wr = sum(int(x) for x in re.findall(r'"Bytes \(Write\)"=(\d+)', txt))
    return rd, wr


def disk_space():
    path = "/System/Volumes/Data" if os.path.exists("/System/Volumes/Data") else "/"
    st = os.statvfs(path)
    total = st.f_blocks * st.f_frsize
    avail = st.f_bavail * st.f_frsize
    return {"total": total, "used": total - avail, "free": avail}


# ---------------------------------------------------------------- Network
def net_bytes():
    rx = tx = 0
    for line in run(["netstat", "-ib", "-n"]).splitlines()[1:]:
        parts = line.split()
        if len(parts) < 10 or not parts[2].startswith("<Link#"):
            continue
        if parts[0].startswith(("lo", "gif", "stf", "anpi", "utun", "awdl", "llw", "bridge", "ap")):
            continue
        try:
            # columns: Name Mtu Network Address Ipkts Ierrs Ibytes Opkts Oerrs Obytes Coll
            # Address may be missing, so index from the right.
            rx += int(parts[-5])
            tx += int(parts[-2])
        except ValueError:
            pass
    return rx, tx


# ---------------------------------------------------------------- Processes
def processes():
    out = run(["ps", "-Aceo", "pid=,pcpu=,rss=,comm="])
    procs = []
    for line in out.splitlines():
        parts = line.strip().split(None, 3)
        if len(parts) == 4:
            try:
                procs.append({"pid": int(parts[0]), "cpu": float(parts[1]),
                              "mem": int(parts[2]) * 1024, "name": parts[3]})
            except ValueError:
                pass
    by_cpu = sorted(procs, key=lambda p: -p["cpu"])[:10]
    by_mem = sorted(procs, key=lambda p: -p["mem"])[:10]
    return {"count": len(procs), "by_cpu": by_cpu, "by_mem": by_mem}


# ---------------------------------------------------------------- Static info
def static_info():
    boot = re.search(r"sec = (\d+)", sysctl("kern.boottime"))
    levels = []
    for i in range(4):
        name = sysctl(f"hw.perflevel{i}.name")
        if not name:
            break
        levels.append({"name": name, "cores": int(sysctl(f"hw.perflevel{i}.logicalcpu") or 0)})
    model = run(["system_profiler", "SPHardwareDataType"])
    mm = re.search(r"Model Name: (.+)", model)
    return {
        "host": socket.gethostname().replace(".local", ""),
        "model": mm.group(1).strip() if mm else sysctl("hw.model"),
        "chip": sysctl("machdep.cpu.brand_string"),
        "os": "macOS " + run(["sw_vers", "-productVersion"]).strip(),
        "cores": int(sysctl("hw.ncpu") or 0),
        "perflevels": levels,
        "mem_total": MEM_TOTAL,
        "boot": int(boot.group(1)) if boot else None,
    }


# ---------------------------------------------------------------- Sampler
class Sampler(threading.Thread):
    daemon = True

    def __init__(self):
        super().__init__()
        self.lock = threading.Lock()
        self.history = deque(maxlen=HISTORY)
        self.latest = {}
        self.info = static_info()

    def run(self):
        prev_cpu = cpu_ticks()
        prev_disk = disk_bytes()
        prev_net = net_bytes()
        prev_t = time.time()
        procs = processes()
        tick = 0
        parent = os.getppid()
        while True:
            time.sleep(1)
            if os.environ.get("MACMON_WATCH_PARENT") and os.getppid() != parent:
                os._exit(0)  # launched by the menu bar app, which has gone away
            now = time.time()
            dt = max(now - prev_t, 1e-3)
            cur_cpu = cpu_ticks()
            cores = []
            tot = [0, 0, 0, 0]
            for a, b in zip(prev_cpu, cur_cpu):
                d = [(b[i] - a[i]) & 0xFFFFFFFF for i in range(4)]
                s = sum(d) or 1
                cores.append(round(100 * (s - d[2]) / s, 1))
                tot = [tot[i] + d[i] for i in range(4)]
            s = sum(tot) or 1
            cpu = {"user": round(100 * (tot[0] + tot[3]) / s, 1),
                   "system": round(100 * tot[1] / s, 1),
                   "cores": cores}
            cpu["total"] = round(cpu["user"] + cpu["system"], 1)

            cur_disk = disk_bytes()
            cur_net = net_bytes()
            disk = {"read": max(cur_disk[0] - prev_disk[0], 0) / dt,
                    "write": max(cur_disk[1] - prev_disk[1], 0) / dt}
            net = {"rx": max(cur_net[0] - prev_net[0], 0) / dt,
                   "tx": max(cur_net[1] - prev_net[1], 0) / dt}
            if tick % 2 == 0:
                procs = processes()

            sample = {
                "t": now, "cpu": cpu, "mem": memory(), "gpu": gpu(),
                "disk": disk, "net": net, "load": os.getloadavg(),
            }
            with self.lock:
                self.history.append(sample)
                self.latest = dict(sample, procs=procs, space=disk_space())
            prev_cpu, prev_disk, prev_net, prev_t = cur_cpu, cur_disk, cur_net, now
            tick += 1

    def snapshot(self, full):
        with self.lock:
            data = {"latest": self.latest, "info": self.info}
            if full:
                data["history"] = list(self.history)
            return data


sampler = Sampler()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, code, body, ctype):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        # Only answer requests addressed to this machine's loopback name, so a
        # web page can't read the stats through DNS rebinding.
        if self.headers.get("Host", "") not in ALLOWED_HOSTS:
            self.send(403, b"forbidden", "text/plain")
            return
        if self.path.startswith("/api/stats"):
            full = "history=1" in self.path
            self.send(200, json.dumps(sampler.snapshot(full)).encode(), "application/json")
        elif self.path in ("/", "/index.html"):
            with open(os.path.join(HERE, "index.html"), "rb") as f:
                self.send(200, f.read(), "text/html; charset=utf-8")
        else:
            self.send(404, b"not found", "text/plain")


if __name__ == "__main__":
    sampler.start()
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    print(f"MacMon running at http://127.0.0.1:{PORT}  (Ctrl+C to stop)", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass

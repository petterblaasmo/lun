#!/usr/bin/env python3
"""A small native tool the energy and memory probes share, built on first use.

`rsample ROOTPID SECONDS` reads proc_pid_rusage for a process and every process
it is responsible for (Lun's WebContent, GPU and Networking processes are),
twice, SECONDS apart, and prints one JSON line of per-process deltas: CPU time
(user + system), idle wakeups, interrupt wakeups, instructions, billed energy,
and the physical footprint now.
"""
import json
import subprocess
import tempfile
from pathlib import Path

FOLDER = Path(tempfile.gettempdir()) / "lun-perf-tools"

RSAMPLE_C = r"""
#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/resource.h>
#include <mach/mach_time.h>
extern int responsibility_get_pid_responsible_for_pid(pid_t);
typedef struct { pid_t pid; char name[64]; struct rusage_info_v4 ri; } S;
static double toms(uint64_t abs) { static mach_timebase_info_data_t tb; if (!tb.denom) mach_timebase_info(&tb); return (double)abs * tb.numer / tb.denom / 1e6; }
static pid_t ppid_of(pid_t p) { struct proc_bsdinfo bi; if (proc_pidinfo(p, PROC_PIDTBSDINFO, 0, &bi, sizeof bi) != sizeof bi) return -1; return bi.pbi_ppid; }
static int descends(pid_t p, pid_t root) { for (int i = 0; i < 64 && p > 1; i++) { if (p == root) return 1; p = ppid_of(p); } return p == root; }
static void take(pid_t root, S *out, int *n) {
  pid_t pids[8192]; int c = proc_listallpids(pids, sizeof pids); *n = 0;
  for (int i = 0; i < c && *n < 512; i++) { pid_t p = pids[i]; if (p <= 0) continue;
    if (p != root && responsibility_get_pid_responsible_for_pid(p) != root && !descends(p, root)) continue;
    S *s = &out[*n]; s->pid = p; if (proc_pid_rusage(p, RUSAGE_INFO_V4, (rusage_info_t *)&s->ri) != 0) continue;
    proc_name(p, s->name, sizeof s->name); (*n)++; } }
int main(int argc, char **argv) {
  pid_t root = atoi(argv[1]); double secs = atof(argv[2]);
  static S a[512], b[512]; int na, nb; take(root, a, &na); double t0 = toms(mach_absolute_time());
  usleep((useconds_t)(secs * 1e6)); take(root, b, &nb); double t1 = toms(mach_absolute_time());
  printf("{\"secs\":%.2f,\"procs\":[", (t1 - t0) / 1000); int first = 1;
  for (int j = 0; j < nb; j++) { S *y = &b[j], *x = NULL; for (int i = 0; i < na; i++) if (a[i].pid == y->pid) x = &a[i];
    if (!x) continue;
    double cpu = toms((y->ri.ri_user_time + y->ri.ri_system_time) - (x->ri.ri_user_time + x->ri.ri_system_time));
    printf("%s{\"pid\":%d,\"name\":\"%s\",\"cpu_ms\":%.1f,\"wk_idle\":%llu,\"wk_intr\":%llu,\"instr\":%llu,\"energy_nj\":%llu,\"mb\":%.1f}", first ? "" : ",", y->pid, y->name, cpu,
      y->ri.ri_pkg_idle_wkups - x->ri.ri_pkg_idle_wkups, y->ri.ri_interrupt_wkups - x->ri.ri_interrupt_wkups,
      y->ri.ri_instructions - x->ri.ri_instructions, y->ri.ri_billed_energy - x->ri.ri_billed_energy, y->ri.ri_phys_footprint / 1048576.0); first = 0; }
  printf("]}\n"); return 0; }
"""


def _build(name, source, ext):
    FOLDER.mkdir(exist_ok=True)
    src, exe = FOLDER / f"{name}.{ext}", FOLDER / name
    if not exe.exists() or not src.exists() or src.read_text() != source:
        src.write_text(source)
        subprocess.run(["clang", "-O2", "-o", str(exe), str(src)], check=True)
    return exe


def rsample():
    return str(_build("rsample", RSAMPLE_C, "c"))


def sample(pid, secs):
    out = subprocess.run([rsample(), str(pid), str(secs)], capture_output=True, text=True).stdout
    return json.loads(out)

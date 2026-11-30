#!/usr/bin/env python3
"""Summarize a bench/run.sh results directory: means with confidence intervals,
summary.md tables and plots (matplotlib, if installed).

Usage: analyze.py RESULTS_DIR      |  analyze.py --selftest
"""
import csv, math, os, statistics, sys
from collections import defaultdict

# Two-sided Student t critical values: df -> (95%, 99%).  df > 30: normal.
T = {1: (12.706, 63.657), 2: (4.303, 9.925), 3: (3.182, 5.841), 4: (2.776, 4.604),
     5: (2.571, 4.032), 6: (2.447, 3.707), 7: (2.365, 3.499), 8: (2.306, 3.355),
     9: (2.262, 3.250), 10: (2.228, 3.169), 11: (2.201, 3.106), 12: (2.179, 3.055),
     13: (2.160, 3.012), 14: (2.145, 2.977), 15: (2.131, 2.947), 16: (2.120, 2.921),
     17: (2.110, 2.898), 18: (2.101, 2.878), 19: (2.093, 2.861), 20: (2.086, 2.845),
     21: (2.080, 2.831), 22: (2.074, 2.819), 23: (2.069, 2.807), 24: (2.064, 2.797),
     25: (2.060, 2.787), 26: (2.056, 2.779), 27: (2.052, 2.771), 28: (2.048, 2.763),
     29: (2.045, 2.756), 30: (2.042, 2.750)}


LEVEL = int(os.environ.get("CI_LEVEL", "95"))   # 95 or 99 (profile CI_LEVEL)


def ci(values, level=None):
    """(mean, half-width of the confidence interval); half-width 0 for n < 2."""
    level = level or LEVEL
    n = len(values)
    m = statistics.fmean(values)
    if n < 2:
        return m, 0.0
    t = T.get(n - 1, (1.960, 2.576))[0 if level == 95 else 1]
    return m, t * statistics.stdev(values) / math.sqrt(n)


def pct(values, p):
    s = sorted(values)
    return s[min(len(s) - 1, int(round(p / 100 * (len(s) - 1))))]


def rows(d, name):
    path = os.path.join(d, name)
    if not os.path.exists(path):
        return []
    with open(path) as f:
        return [r for r in csv.reader(f) if r and "FAIL" not in r]


def group(rs, key, val):
    g = defaultdict(list)
    for r in rs:
        g[key(r)].append(val(r))
    return g


def fmt(m, h, scale=1, nd=3):
    return f"{m / scale:.{nd}f} ± {h / scale:.{nd}f}"


def analyze(d):
    md = ["# Benchmark results", "", f"Directory: `{d}`. Mean ± {LEVEL}% confidence interval (Student t).", ""]
    plots = []

    r = rows(d, "t1_mfr.csv")      # dut,func,size,rep,secs,tx,rx
    if r:
        g = group(r, lambda x: (x[1], x[0], int(x[2])), lambda x: int(x[6]) / int(x[4]))
        md += ["## T1 Maximum forwarding rate (generator at full speed)", "",
               "| function | DUT | frame (B) | Mpps | Gbit/s (L2) |", "|---|---|---|---|---|"]
        for (fn, dut, size), v in sorted(g.items()):
            m, h = ci(v)
            md.append(f"| {fn} | {dut} | {size} | {fmt(m, h, 1e6)} | {fmt(m * size * 8, h * size * 8, 1e9)} |")
        md.append("")
        plots.append(("t1_mfr", "Maximum forwarding rate", "Frame size (B)", "Gbit/s (L2)",
                      {(fn, dut): sorted((s, ci([x * s * 8 / 1e9 for x in v])) for (f2, d2, s), v in g.items()
                                         if (f2, d2) == (fn, dut)) for (fn, dut, _) in g}))
    r = rows(d, "t1_rfc.csv")      # dut,func,size,rep,pps,tol
    if r:
        g = group(r, lambda x: (x[1], x[0], int(x[2])), lambda x: int(x[4]))
        md += ["## T1 RFC 2544 throughput (highest rate with accepted loss)", "",
               "| function | DUT | frame (B) | Mpps | Gbit/s (L2) |", "|---|---|---|---|---|"]
        for (fn, dut, size), v in sorted(g.items()):
            m, h = ci(v)
            md.append(f"| {fn} | {dut} | {size} | {fmt(m, h, 1e6)} | {fmt(m * size * 8, h * size * 8, 1e9)} |")
        md.append("")
    r = rows(d, "t2_rtt.csv")      # dut,size,seq,rtt_us
    if r:
        g = group(r, lambda x: (x[0], int(x[1])), lambda x: int(x[3]))
        md += ["## T2 Round-trip time through the DUT", "", "| DUT | frame (B) | mean µs | p50 µs | p99 µs | n |",
               "|---|---|---|---|---|---|"]
        for (dut, size), v in sorted(g.items()):
            md.append(f"| {dut} | {size} | {statistics.fmean(v):.0f} | {pct(v, 50)} | {pct(v, 99)} | {len(v)} |")
        md.append("")
        plots.append(("t2_rtt", "Round-trip time (p50)", "Frame size (B)", "µs",
                      {(dut,): sorted((s, (pct(v, 50), 0)) for (d2, s), v in g.items() if d2 == dut) for (dut, _) in g}))
    r = rows(d, "t3_boot.csv")     # dut,n,rep,j,mgmt_ms,click_ms
    if r:
        gm = group(r, lambda x: (x[0], int(x[1])), lambda x: int(x[4]))
        gc = group(r, lambda x: (x[0], int(x[1])), lambda x: int(x[5]))
        md += ["## T3 Boot time x VMs booted together", "", "| DUT | VMs | management up (ms) | Click running (ms) |",
               "|---|---|---|---|"]
        for k in sorted(gm):
            md.append(f"| {k[0]} | {k[1]} | {fmt(*ci(gm[k]), 1, 0)} | {fmt(*ci(gc[k]), 1, 0)} |")
        md.append("")
        plots.append(("t3_boot", "Time until Click runs", "VMs booted together", "ms",
                      {(dut,): sorted((n, ci(v)) for (d2, n), v in gc.items() if d2 == dut) for (dut, _) in gc}))
    r = rows(d, "t4_mem.csv")      # dut,n,rep,mem_mb,pss_kb,memavail_delta_kb
    if r:
        g = group(r, lambda x: (x[0], int(x[1])), lambda x: int(x[4]) / int(x[1]) / 1024)
        gt = group(r, lambda x: (x[0], int(x[1])), lambda x: int(x[5]) / 1024)
        md += ["## T4 Host memory x VMs", "", "| DUT | VMs | PSS per VM (MB) | host MemAvailable drop, total (MB) |",
               "|---|---|---|---|"]
        for k in sorted(g):
            md.append(f"| {k[0]} | {k[1]} | {fmt(*ci(g[k]), 1, 1)} | {fmt(*ci(gt[k]), 1, 0)} |")
        md.append("")
        plots.append(("t4_mem", "Memory per VM (PSS)", "VMs", "MB",
                      {(dut,): sorted((n, ci(v)) for (d2, n), v in g.items() if d2 == dut) for (dut, _) in g}))
    r = rows(d, "t4_minmem.csv")   # dut,mem_mb,ok
    if r:
        md += ["## T4 Smallest memory that boots and forwards", "", "| DUT | MB |", "|---|---|"]
        for dut in sorted({x[0] for x in r}):
            ok = [int(x[1]) for x in r if x[0] == dut and x[2] == "1"]
            md.append(f"| {dut} | {min(ok) if ok else 'none in the list'} |")
        md.append("")
    r = rows(d, "t5_tcp.csv")      # dut,func,rep,bps
    if r:
        g = group(r, lambda x: (x[1], x[0]), lambda x: float(x[3]))
        md += ["## T5 TCP throughput through each function (iperf3)", "", "| function | DUT | Gbit/s |", "|---|---|---|"]
        for k in sorted(g):
            md.append(f"| {k[0]} | {k[1]} | {fmt(*ci(g[k]), 1e9)} |")
        md.append("")
    r = rows(d, "t6_chain.csv")    # dut,k,kind,rep,value
    if r:
        g = group(r, lambda x: (x[2], x[0], int(x[1])), lambda x: float(x[4]))
        md += ["## T6 Chain of K DUTs", "", "| measure | DUT | K | value |", "|---|---|---|---|"]
        for (kind, dut, k), v in sorted(g.items()):
            unit = (1e9, "Gbit/s") if kind == "tcp" else (1e6, "Mpps")
            md.append(f"| {kind} | {dut} | {k} | {fmt(*ci(v), unit[0])} {unit[1]} |")
        md.append("")
    r = rows(d, "t7_cpu.csv")      # dut,offered,rx,cpu
    if r:
        md += ["## T7 Host CPU of the DUT (64 B frames)", "", "| DUT | offered pps | forwarded pps | CPU % |",
               "|---|---|---|---|"]
        for x in sorted(r, key=lambda x: (x[0], int(x[1]))):
            md.append(f"| {x[0]} | {x[1]} | {x[2]} | {x[3]} |")
        md.append("")
        plots.append(("t7_cpu", "Host CPU of the DUT", "Offered load (pps)", "CPU %",
                      {(dut,): sorted((int(x[1]), (float(x[3]), 0)) for x in r if x[0] == dut) for dut in {x[0] for x in r}}))

    with open(os.path.join(d, "summary.md"), "w") as f:
        f.write("\n".join(md) + "\n")
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        print("matplotlib not installed: summary.md only")
        return
    for name, title, xl, yl, series in plots:
        fig, ax = plt.subplots(figsize=(7, 4))
        for label, pts in sorted(series.items()):
            ax.errorbar([p[0] for p in pts], [p[1][0] for p in pts], yerr=[p[1][1] for p in pts],
                        marker="o", capsize=3, label=" ".join(label))
        ax.set(title=title, xlabel=xl, ylabel=yl)
        ax.grid(alpha=0.3)
        ax.legend()
        fig.tight_layout()
        fig.savefig(os.path.join(d, name + ".png"), dpi=120)
        plt.close(fig)


def selftest():
    m, h = ci([10, 12, 14])                    # mean 12, sd 2, t(2) = 4.303
    assert m == 12 and abs(h - 4.303 * 2 / math.sqrt(3)) < 1e-9
    assert ci([5]) == (5, 0.0)
    assert pct(list(range(1, 101)), 50) in (50, 51) and pct(list(range(1, 101)), 99) == 99
    import tempfile
    d = tempfile.mkdtemp()
    with open(os.path.join(d, "t1_mfr.csv"), "w") as f:
        f.write("native,forward,64,1,10,1000000,900000\nnative,forward,64,2,10,1000000,1100000\n")
    analyze(d)
    s = open(os.path.join(d, "summary.md")).read()
    assert "| forward | native | 64 | 0.100 ±" in s, s
    print("selftest ok")


if __name__ == "__main__":
    selftest() if sys.argv[1:] == ["--selftest"] else analyze(sys.argv[1])

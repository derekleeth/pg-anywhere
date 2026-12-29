"""Compares writer logs with the leader's table: check.py <log.csv>...

Prints, per log and driver: rows acknowledged, lost (acknowledged but missing), unknown and failed ones, p50, and the
longest time without an acknowledged write.
"""
import collections, csv, os, sys
import psycopg

hosts = ",".join(f"10.77.100.1{n}" for n in (1, 2, 3))
with psycopg.connect(f"host={hosts} user=app password={os.environ['APP_PASSWORD']} dbname=postgres "
                     "target_session_attrs=read-write connect_timeout=3") as c:
    present = {r[0] for r in c.execute("SELECT id FROM writes")}
total_lost = 0
print("log,driver,acked,lost,unknown,unknown_but_saved,failed,failed_but_saved,p50_ms,longest_gap_s")
for path in sys.argv[1:]:
    rows = list(csv.DictReader(open(path)))
    by = collections.defaultdict(list)
    for r in rows:
        by[r["driver"]].append(r)
    for d, rs in sorted(by.items()):
        ack = [r for r in rs if r["outcome"] == "ack"]
        unk = [r for r in rs if r["outcome"] == "unknown"]
        fail = [r for r in rs if r["outcome"] == "fail"]
        lost = [r for r in ack if r["id"] not in present]
        total_lost += len(lost)
        ends = sorted(float(r["end"]) for r in ack)
        first, last = min(float(r["start"]) for r in rs), max(float(r["end"]) for r in rs)
        pts = [first, *ends, last]
        gap = max(b - x for x, b in zip(pts, pts[1:]))
        lat = sorted(float(r["end"]) - float(r["start"]) for r in ack)
        p50 = lat[len(lat) // 2] * 1000 if lat else float("nan")
        print(f"{os.path.basename(path)},{d},{len(ack)},{len(lost)},{len(unk)},{sum(r['id'] in present for r in unk)},"
              f"{len(fail)},{sum(r['id'] in present for r in fail)},{p50:.1f},{gap:.2f}")
        if lost:
            t = sorted(float(r["end"]) for r in lost)
            print(f"  the lost ones were acknowledged from {t[0]:.3f} to {t[-1]:.3f}")
print(f"total lost: {total_lost}")

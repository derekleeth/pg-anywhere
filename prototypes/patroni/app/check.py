"""Compares what the users were told with the database: check.py <run> <fault start> <fault end> <log.csv>...

lost        orders that the app confirmed and that the database doesn't have; must be 0
missing     looks at a confirmed order that found nothing
doubled     orders without an idempotency key that were saved more than once, because the user tried again
doubled_key the same with a key; must be 0
pause_s     the longest time in which no order of this app succeeded
"""
import collections, csv, os, re, sys

import psycopg

from db import HOSTS, NAME, PASSWORD, USER

run, t_fault, t_end = sys.argv[1], float(sys.argv[2]), float(sys.argv[3])
with psycopg.connect(host=",".join(HOSTS), user=USER, password=PASSWORD, dbname=NAME, target_session_attrs="read-write", connect_timeout=3) as c:
    saved = {i: r for i, r in c.execute("SELECT id, ref FROM orders WHERE starts_with(ref, %s)", (run + "-",))}
    stock_off, = c.execute("SELECT (SELECT sum(1000000 - stock) FROM products) - (SELECT coalesce(sum(quantity), 0) FROM order_items)").fetchone()
    itemless, = c.execute("SELECT count(*) FROM orders o WHERE NOT EXISTS (SELECT FROM order_items WHERE order_id = o.id)").fetchone()
times_saved = collections.Counter(saved.values())
pattern = lambda e: re.sub(r"\d[\d.]*|0x\w+|\(Background.*|\[SQL.*", "#", e)[:110]
lost_total = bad_keys = 0
print("site,app,orders_ok,lost,missing,doubled,doubled_key,failed_tries,gave_up,pause_s,pause_from_fault_s,p50_ms,p99_ms")
errors = collections.Counter()
alone = 0  # with both standbys frozen, every order confirmed meanwhile is on the leader alone
for path in sys.argv[4:]:
    site = path.rsplit("-", 1)[1][0]
    by = collections.defaultdict(list)
    for r in csv.DictReader(open(path)):
        by[r["app"]].append(r)
    for app, rows in by.items():
        orders = [r for r in rows if r["what"] == "order"]
        ok = [r for r in orders if r["outcome"] == "200"]
        lost = sum(saved.get(int(r["order_id"])) != r["ref"] for r in ok)
        refs = {r["ref"]: r["keyed"] == "1" for r in orders}
        doubled = sum(times_saved[x] > 1 for x, k in refs.items() if not k)
        doubled_key = sum(times_saved[x] > 1 for x, k in refs.items() if k)
        lost_total += lost
        alone += sum(t_fault + 2 < float(r["end"]) < t_end for r in ok)
        bad_keys += doubled_key
        ends = sorted([min(float(r["start"]) for r in orders), *(float(r["end"]) for r in ok), max(float(r["end"]) for r in orders)])
        gap, a = max((b - a, a) for a, b in zip(ends, ends[1:]))
        lat = sorted(float(r["end"]) - float(r["start"]) for r in ok) or [float("nan")]
        for r in rows:
            if r["outcome"] not in ("200", "gave up"):
                errors[(app, r["outcome"], pattern(r["error"]))] += 1
        print(",".join(map(str, [
            site, app, len(ok), lost, sum(r["what"] == "look" and r["outcome"] == "404" for r in rows), doubled, doubled_key,
            sum(r["outcome"] not in ("200", "gave up") for r in orders), sum(r["outcome"] == "gave up" for r in orders),
            f"{gap:.1f}", f"{a + gap - t_fault:.1f}", f"{lat[len(lat) // 2] * 1000:.0f}", f"{lat[len(lat) * 99 // 100] * 1000:.0f}"])))
print(f"total lost: {lost_total}; saved twice despite a key: {bad_keys}; stock differs from the orders by {stock_off}; orders without their item: {itemless}")
if "nostandby" in run:
    print(f"orders confirmed while no second site had them: {alone}")
print("errors:")
for (app, outcome, e), n in sorted(errors.items(), key=lambda x: (x[0][0], -x[1])):
    print(f"  {app}: {n} x {outcome} {e}")

"""Simulated users of the app at this site: load.py <seconds> <run> <log.csv>

Each user places an order, looks at it, waits a moment and places the next one. When an order fails or takes longer than
10 s, the user tries again until it works. Half of the users send an idempotency key with it, the others don't.
"""
import asyncio, csv, random, sys, time, uuid

import httpx

from serve import APPS

seconds, run, path = float(sys.argv[1]), sys.argv[2], sys.argv[3]
END = time.time() + seconds
USERS, PATIENCE = 8, 10
out = csv.writer(open(path, "w", newline="", buffering=1))
out.writerow("start end app user keyed what ref outcome order_id error".split())


async def ask(c, app, user, keyed, what, ref, method, url, **kw):
    t0 = time.time()
    order_id = error = ""
    try:
        r = await c.request(method, url, **kw)
        outcome = str(r.status_code)
        if r.status_code == 200:
            order_id = r.json().get("id", "")
        elif r.status_code == 500:
            error = r.json()["error"]
    except httpx.TimeoutException:
        outcome = "gave up"
    except httpx.HTTPError as e:
        outcome, error = "no answer", type(e).__name__
    out.writerow([f"{t0:.3f}", f"{time.time():.3f}", app, user, int(keyed), what, ref, outcome, order_id, error.replace("\n", " ")[:200]])
    return outcome, order_id


async def user(c, app, n):
    keyed = n % 2 == 0
    await asyncio.sleep(random.random() / 2)
    while time.time() < END:
        ref = f"{run}-{uuid.uuid4().hex}"
        body = {"ref": ref, "product_id": random.randint(1, 500)}
        headers = {"Idempotency-Key": ref} if keyed else {}
        while True:
            outcome, order_id = await ask(c, app, n, keyed, "order", ref, "POST", "/orders", json=body, headers=headers)
            if outcome == "200":
                await ask(c, app, n, keyed, "look", ref, "GET", f"/orders/{order_id}")
                break
            if time.time() > END + 30:
                return
            await asyncio.sleep(0.5)
        await asyncio.sleep(0.25)


async def main():
    clients = [(f"{d} {s}", httpx.AsyncClient(base_url=f"http://127.0.0.1:{p}", timeout=PATIENCE)) for p, (d, s) in APPS.items()]
    await asyncio.gather(*(user(c, app, n) for app, c in clients for n in range(USERS)))


asyncio.run(main())

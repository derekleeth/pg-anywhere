"""Runs the app five times beside each other, once for each way to connect. A stopped one is started again."""
import os, subprocess, time

APPS = {8001: ("psycopg", "plain"), 8002: ("asyncpg", "plain"),
        8003: ("psycopg", "tuned"), 8004: ("asyncpg", "tuned"), 8005: ("psycopg-async", "tuned")}

if __name__ == "__main__":
    running = {}
    while True:
        for port, (driver, style) in APPS.items():
            if port not in running or running[port].poll() is not None:
                running[port] = subprocess.Popen(["uvicorn", "app:app", "--port", str(port), "--log-level", "critical"],
                                                 env={**os.environ, "DRIVER": driver, "STYLE": style})
        time.sleep(1)

"""Inside the image: downloads the source of every installed Debian package to /out, in exactly the installed version."""
import glob, hashlib, json, os, re, subprocess, sys, time, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor

for f in glob.glob("/etc/apt/sources.list.d/*.sources"):
    s = open(f).read()
    open(f, "w").write(re.sub(r"^Types: deb$", "Types: deb deb-src", s, flags=re.M))
for f in glob.glob("/etc/apt/sources.list.d/*.list"):
    s = open(f).read()
    open(f, "a").write("\n" + re.sub(r"^deb ", "deb-src ", s, flags=re.M))
subprocess.run(["apt-get", "update", "-qq"], check=True)
rows = subprocess.run(["dpkg-query", "-W", "-f", "${source:Package} ${source:Version}\\n"], check=True, capture_output=True, text=True).stdout.split("\n")
wanted = sorted({tuple(r.split()) for r in rows if r})


def fetch(url, tries=6):
    for n in range(tries):
        try:
            return urllib.request.urlopen(url, timeout=120).read()
        except Exception:
            if n == tries - 1:
                raise
            time.sleep(3 * 2 ** n)


def get(package):
    p, v = package
    if subprocess.run(["apt-get", "source", "-qq", "--download-only", "--only-source", f"{p}={v}"], cwd="/out", capture_output=True).returncode == 0:
        return None
    try:  # a version that has been replaced since is still in Debian's archive of everything
        q = urllib.parse.quote
        info = json.loads(fetch(f"https://snapshot.debian.org/mr/package/{q(p)}/{q(v)}/srcfiles?fileinfo=1"))["fileinfo"]
        for sha1, files in info.items():
            data = fetch(f"https://snapshot.debian.org/file/{sha1}")
            if hashlib.sha1(data).hexdigest() != sha1:
                raise ValueError("wrong checksum")
            with open("/out/" + os.path.basename(files[0]["name"]), "wb") as f:
                f.write(data)
    except Exception as e:
        return str(e)


os.chmod("/out", 0o777)
with ThreadPoolExecutor(4) as pool:
    failed = [(p, v, e) for (p, v), e in zip(wanted, pool.map(get, wanted)) if e]
for f in failed:
    print("MISSING", *f)
print(f"{len(wanted)} source packages, {len(failed)} missing")
sys.exit(bool(failed))

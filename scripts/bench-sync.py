"""Measure a private server and CLI pull on disposable data (macOS, repo root)."""

import base64
import hashlib
import http.client
import json
import pathlib
import shutil
import statistics
import subprocess as sp
import sys
import tempfile
import time
import uuid

P = pathlib.Path
cli = ["node", str(P("packages/cli/dist/index.js").resolve())]


def call(*args):
    return json.loads(
        sp.check_output([*cli, "-C", root, "--json", "-s", "demo", *args])
    )


def measure():
    out = sp.run(
        ["/usr/bin/time", "-l", *cli, "-C", root, "pull", "--json"],
        stdout=sp.DEVNULL,
        stderr=sp.PIPE,
        text=True,
        check=True,
    )
    lines = out.stderr.splitlines()
    return float(lines[0].split()[0]), int(
        next(x.split()[0] for x in lines if "maximum resident" in x)
    ) / 1048576


def rss():
    return int(sp.check_output(["ps", "-o", "rss=", "-p", str(proc.pid)])) / 1024


def load():
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=30)
    conn.request("GET", "/v1/timeline")
    assert conn.getresponse().read()
    time.sleep(1)
    print("idle MiB", rss(), flush=True)
    for method, path, data in [
        ("GET", "images/1-page.png", None),
        ("POST", "messages", body),
    ]:
        start = time.monotonic()
        req = sp.Popen(
            [
                "curl",
                "--noproxy",
                "*",
                "-fsS",
                "-o",
                "/dev/null",
                "-H",
                "Content-Type: application/json",
                *(["--data-binary", "@" + str(data)] if data else []),
                f"http://127.0.0.1:{port}/v1/posts/{session}/r001/" + path,
            ]
        )
        samples = [rss()]
        while req.poll() is None:
            samples.append(rss())
        assert req.returncode == 0
        print(
            method,
            "peak MiB",
            max(samples),
            "seconds",
            round(time.monotonic() - start, 3),
            flush=True,
        )
    time.sleep(2)
    print("after MiB", rss(), flush=True)


with tempfile.TemporaryDirectory() as folder:
    root = P(folder)
    call("init", "--yes")
    sp.run(
        [
            "node",
            "-e",
            """
const {PNG}=require('pngjs'),fs=require('fs')
let seed=42
for(const [file,w,h] of [['1-page.png',1206,2622],['reply.png',1206,2622],['small.png',256,256]]){
const img=new PNG({width:w,height:h})
for(let i=0;i<img.data.length;i++)img.data[i]=i%4===3?255:(seed=Math.imul(1664525,seed)+1013904223)>>>24
fs.writeFileSync(process.argv[1]+'/'+file,PNG.sync.write(img))}
""",
            root,
        ],
        check=True,
    )
    post = call("push", root / "1-page.png")["manifest"]
    session = post["session"]
    exchange = root / ".feedback/exchange"
    ink = (root / "reply.png").read_bytes()
    body = root / "post.json"
    body.write_text(
        json.dumps(
            dict(
                message=dict(
                    schema=1,
                    id=str(uuid.uuid4()),
                    screen="page",
                    token=post["token"],
                    created="2026-12-21T01:00:00.000Z",
                    files={"ink.png": hashlib.sha256(ink).hexdigest()},
                ),
                attachments={"ink.png": base64.b64encode(ink).decode()},
            )
        )
    )
    print("bytes", (root / "1-page.png").stat().st_size, len(ink), flush=True)
    port = 0
    command = sys.argv[1:] or ["apps/server/dist/sync-server"]
    if command[0] == "node":
        import socket

        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
    proc = sp.Popen([*command, exchange, str(port)], stdout=sp.PIPE, text=True)
    try:
        if not port:
            port = int(proc.stdout.readline().strip())
        time.sleep(0.6)
        load()
    finally:
        proc.terminate()
        proc.wait()
    shutil.rmtree(root / ".feedback")
    call("init", "--yes")
    shutil.copyfile(root / "small.png", root / "1-page.png")
    info = call("push", root / "1-page.png")
    loc = root / ".feedback/sessions" / info["manifest"]["session"] / "rounds"
    pub = P(info["path"]).parent
    for i in range(2, 1001):
        n = f"r{i:03}"
        token = str(uuid.uuid4())
        for dest, name in [(loc, "manifest.json"), (pub, "round.json")]:
            shutil.copytree(dest / "r001", dest / n)
            f = dest / n / name
            m = json.loads(f.read_text())
            m.update(round=n, token=token)
            f.write_text(json.dumps(m))
    print("1000 x", (root / "small.png").stat().st_size, "cold", measure(), flush=True)
    runs = [measure() for _ in range(5)]
    print("seconds, peak MiB", runs, "median", list(map(statistics.median, zip(*runs))))

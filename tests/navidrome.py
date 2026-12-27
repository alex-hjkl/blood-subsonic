"""Run the Blood client against an isolated Navidrome instance and a silent PCM fixture."""
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import time
from urllib.error import URLError
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener
import wave

ROOT = Path(__file__).resolve().parents[1]


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def verify(tmp, server, port):
    # Keep setup requests on loopback even when a system proxy is configured.
    local = build_opener(ProxyHandler({}), NoRedirect())
    origin = f"http://127.0.0.1:{port}"
    for _ in range(150):
        if server.poll() is not None:
            raise RuntimeError("Navidrome exited on startup")
        try:
            with local.open(origin + "/ping", timeout=1):
                break
        except URLError:
            time.sleep(0.2)
    else:
        raise TimeoutError("Navidrome did not start")

    admin = Request(origin + "/auth/createAdmin", b'{"username":"fixture","password":"fixture-local"}',
                    {"Content-Type": "application/json"})
    with local.open(admin, timeout=5):
        pass
    for _ in range(100):
        with local.open(origin + "/rest/search3?u=fixture&p=fixture-local&c=test&v=1.16.1&f=json&query=Fixture", timeout=5) as response:
            if json.load(response)["subsonic-response"].get("searchResult3", {}).get("song"):
                break
        time.sleep(0.2)
    else:
        raise TimeoutError("Fixture not indexed")

    # Keep the optional server test out of the default offline test suite.
    for source in ROOT.glob("*.blood"):
        shutil.copy(source, tmp)
    shutil.copy(ROOT / "package.lock", tmp)
    example = Path("examples/browse_cli")
    (tmp / example).mkdir(parents=True)
    for source in (ROOT / example).glob("*.blood"):
        shutil.copy(source, tmp / example)
    test = (ROOT / "tests/navidrome.blood.in").read_text()
    (tmp / "navidrome_tests.blood").write_text(test.replace("PORT_NUMBER", str(port)))
    tool_env = {key: os.environ[key] for key in ("PATH", "HOME", "TMPDIR", "BLOOD_HOME", "SDKROOT")
                if key in os.environ}
    subprocess.run(["blood", "test", "subsonic.Navidrome fixture media transfer and queue roundtrip"], cwd=tmp, check=True,
                   env={**tool_env, "BLOOD_NO_VERDICT_CACHE": "1"}, timeout=180)


def main():
    binary = shutil.which("navidrome")
    if not binary:
        raise SystemExit("Install Navidrome 0.66.0 on PATH")
    with tempfile.TemporaryDirectory() as work:
        tmp = Path(work)
        (tmp / "music").mkdir()
        (tmp / "data").mkdir()
        with wave.open(str(tmp / "music/Fixture.wav"), "wb") as track:
            track.setparams((2, 2, 44100, 0, "NONE", "NONE"))
            for _ in range(100):
                track.writeframesraw(bytes(44100 * 4))
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        with subprocess.Popen(
            [binary, "--nobanner", "--address", "127.0.0.1", "--port", str(port), "--datafolder", str(tmp / "data"),
             "--musicfolder", str(tmp / "music"), "--loglevel", "error"], cwd=tmp,
            env={"PATH": os.environ["PATH"], "HOME": work, "ND_ENABLEINSIGHTSCOLLECTOR": "false",
                 "ND_ENABLEEXTERNALSERVICES": "false", "ND_ENABLEVERSIONCHECK": "false"},
        ) as server:
            try:
                verify(tmp, server, port)
            finally:
                server.terminate()


if __name__ == "__main__":
    main()

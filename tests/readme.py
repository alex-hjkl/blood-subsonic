"""Compile the README against the checkout or the published Git tag."""
from argparse import ArgumentParser
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def check(tmp, published):
    blocks = re.compile(r"^```blood\n(.*?)^```$", re.M | re.S)
    manifest, main, lan = blocks.findall((ROOT / "README.md").read_text())
    stream, pages = blocks.findall((ROOT / "docs/usage.md").read_text())
    version = re.search(r'version: "([^"]+)"', (ROOT / "package.blood").read_text())[1]
    source = f'.Git {{ url: "https://github.com/alex-hjkl/blood-subsonic.git", tag: "v{version}" }}'
    if source not in manifest:
        raise ValueError("README dependency does not match package.blood")

    app = tmp if published else tmp / "app"
    if not published:
        # A local dependency requires a workspace. Grants belong to its root.
        app.mkdir()
        lib = tmp / "lib"
        lib.mkdir()
        for path in ROOT.glob("*.blood"):
            if path.name != "workspace.blood" and not path.name.endswith("_tests.blood"):
                shutil.copy(path, lib)
        manifest = manifest.replace(source, '.Path { path: "../lib" }')
        manifest, grants = manifest.split("    grants:", 1)
        pin = re.search(r'toolchain: "[^"]+"', (ROOT / "workspace.blood").read_text())[0]
        (tmp / "workspace.blood").write_text(f'Workspace {{\n    {pin}\n    members: ["app", "lib"]\n    grants:' + grants)
        manifest += "}\n"
        shutil.copy(ROOT / "package.lock", tmp)

    (app / "package.blood").write_text(manifest)
    if published:
        subprocess.run(["blood", "pkg", "lock"], cwd=tmp, check=True)
    prefix, block = main.split("provide { tls.awslc.Sys, tls.awslc.Live, http.Client.Host } {", 1)
    body, suffix = block.rsplit("\n    }", 1)
    lan_main = prefix + lan.replace("// Client code goes here.", body.strip()) + suffix
    paging = (
        "fn process(song: subsonic.Song) { let _ = song.id }\n"
        "pub fn read_pages(client: subsonic.Client) "
        "needs { http.Client, std.sys.Random } fails { subsonic.Error } {\n" + pages + "}\n"
    )
    for program in (main, lan_main):
        (app / "main.blood").write_text(program + "\n" + stream + "\n" + paging)
        subprocess.run(["blood", "check"], cwd=tmp, check=True)
        subprocess.run(["blood", "build", "--dev", "my_player.main", "-o", str(tmp / "player")],
                       cwd=tmp, check=True)


if __name__ == "__main__":
    parser = ArgumentParser()
    parser.add_argument("--published", action="store_true", help="install the tagged dependency from GitHub")
    with tempfile.TemporaryDirectory() as work:
        check(Path(work), parser.parse_args().published)

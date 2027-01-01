#!/usr/bin/env python3
"""Rebuild current serialcard download ZIPs while preserving documentation/license entries.

Run make -C client/x16/serialcard launchers first. Supply the previous published
downloads directory as the template and a new output directory. Historic archives
and unrelated downloads are left alone.
"""
from pathlib import Path
import argparse
import re
import shutil
import zipfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("templates", type=Path)
parser.add_argument("output", type=Path)
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
client = root / "client/x16/serialcard"
args.output.mkdir(parents=True, exist_ok=False)
apps = {
    "PETSGI-X16.PRG": ("PETSGI-X16.PRG", "hello"),
    "PETSGI-CATALOG.PRG": (".catalog/PETSGI-X16.PRG", "catalog"),
    "PETSGI-X16FILES.PRG": (".x16files/PETSGI-X16FILES.PRG", "files"),
    "PETSGI-FILES.PRG": (".readers/conference/PETSGI-FILES.PRG", "conf"),
    "PETSGI-CHRISTMAS.PRG": (".readers/christmas/PETSGI-CHRISTMAS.PRG", "christmas"),
    "PETSGI-SANTA.PRG": (".readers/santa/PETSGI-SANTA.PRG", "santa"),
    "PETSGI-GUESTBOOK.PRG": (".readers/guestbook/PETSGI-GUESTBOOK.PRG", "guestbook"),
    "PETSGI-TALK.PRG": (".readers/talk/PETSGI-TALK.PRG", "talk"),
    "PETSGI-WIKIPEDIA.PRG": (".readers/wikipedia/PETSGI-WIKIPEDIA.PRG", "wiki"),
    "PERLDOC.PRG": (".readers/pod/PERLDOC.PRG", "pod"),
    "PETSGI-POD.PRG": (".readers/pod/PERLDOC.PRG", "pod"),
    "PETSGI-READINGS.PRG": (".readers/readings/PETSGI-READINGS.PRG", "readings"),
}
for name, (source, route) in apps.items():
    data = (client / source).read_bytes()
    assert data[:2] == b"\x01\x08", name
    (args.output / name).write_bytes(data)
driver = (client / "x16net.bin").read_bytes()
assert driver == (args.templates / "x16net.bin").read_bytes(), "driver differs from installed version"
(args.output / "x16net.bin").write_bytes(driver)
slugs = {"hello-world": "hello", "x16files": "files", "wikipedia": "wiki", "conference": "conf"}
def rewrite_text(data):
    return re.sub(rb"http://(?:89\.40\.31\.51|petsgi\.org)/cgi-bin/x16/serialcard/([a-z0-9-]+)\.cgi", lambda m: b"http://petsgi.org/x16/" + slugs.get(m[1].decode(), m[1].decode()).encode(), data)
for name in [Path(x).stem + ".zip" for x in apps] + ["PETSGI-X16-ALL.zip"]:
    with zipfile.ZipFile(args.templates / name) as old, zipfile.ZipFile(args.output / name, "w", compression=zipfile.ZIP_DEFLATED) as new:
        for info in old.infolist():
            data = old.read(info.filename)
            if info.filename in apps or info.filename == "x16net.bin":
                data = (args.output / info.filename).read_bytes()
            elif info.filename in ("START.txt", "README.md", "README.txt"):
                data = rewrite_text(data)
                if info.filename == "START.txt":
                    data = data.rstrip() + b"\n\nDefault URLs now begin http://petsgi.org/x16/. Original CGI URLs still work.\n"
            new.writestr(info, data)
    with zipfile.ZipFile(args.output / name) as z:
        assert z.testzip() is None
        assert z.read("x16net.bin") == driver
        for entry in z.namelist():
            if entry in apps:
                assert z.read(entry) == (args.output / entry).read_bytes()
    print(name)

"""Render the download page alongside the signed Sparkle feed."""
import os
from pathlib import Path
import shutil
import xml.etree.ElementTree as ET

site = Path("build/site")
feed = ET.parse(site / "appcast.xml")
ns = {"sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"}
number = feed.findtext("channel/item/sparkle:version", namespaces=ns)
if number != os.environ["BUILD"] or not number.isdecimal():
    raise SystemExit("The Sparkle feed and download version do not match")

for asset in ("mic-relay-icon.png", "favicon.png", "mic-relay.png"):
    shutil.copyfile(Path("docs") / asset, site / asset)
template = Path("scripts/index.html").read_text()
(site / "index.html").write_text(template.replace("{{BUILD}}", number))

"""Build the one-item Sparkle feed and the matching Pages download page."""
from email.utils import formatdate
import hashlib
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import xml.etree.ElementTree as ET

key = os.environ.pop("SPARKLE_KEY").strip().encode()
root = Path("build")
site = root / "site"
site.mkdir(exist_ok=True)
archive = root / "Mic-Relay.zip"
info = plistlib.loads((root / "Mic Relay.app/Contents/Info.plist").read_bytes())
number = info["CFBundleVersion"]
version = info["CFBundleShortVersionString"]
repo = "https://github.com/" + os.environ["GITHUB_REPOSITORY"]
download = f"{repo}/releases/download/build-{number}/{archive.name}"
checksum = hashlib.sha256(archive.read_bytes()).hexdigest()
(root / "SHA256SUMS").write_text(f"{checksum}  {archive.name}\n")


def sparkle(*args):
    return subprocess.check_output(
        ["build/sparkle/bin/sign_update", "--ed-key-file", "-", *args], input=key + b"\n"
    ).decode().strip()


signature = sparkle("-p", archive)
sparkle("--verify", archive, signature)
# Check the actual key shipped in the app, independently of the signing key.
subprocess.run(["xcrun", "swift", "scripts/Verify.swift", archive, signature, info["SUPublicEDKey"]], check=True)

rss = ET.Element("rss", version="2.0", **{"xmlns:sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"})
channel = ET.SubElement(rss, "channel")
ET.SubElement(channel, "title").text = "Mic Relay"
ET.SubElement(channel, "sparkle:bundleIdentifier").text = info["CFBundleIdentifier"]
item = ET.SubElement(channel, "item")
ET.SubElement(item, "title").text = f"Mic Relay {version} ({number})"
ET.SubElement(item, "pubDate").text = formatdate(usegmt=True)
ET.SubElement(item, "sparkle:version").text = number
ET.SubElement(item, "sparkle:shortVersionString").text = version
ET.SubElement(item, "sparkle:minimumSystemVersion").text = info["LSMinimumSystemVersion"]
ET.SubElement(item, "enclosure", url=download, type="application/octet-stream",
              length=str(archive.stat().st_size), **{"sparkle:edSignature": signature})
feed = site / "appcast.xml"
ET.indent(rss)
ET.ElementTree(rss).write(feed, encoding="utf-8", xml_declaration=True)
sparkle(feed)
sparkle("--verify", feed)

shutil.copy("Assets/AppIcon.icon/Assets/AppIcon.png", site)
shutil.copy("docs/mic-relay.png", site)
(site / "index.html").write_text(Path("scripts/index.html").read_text().replace("{{BUILD}}", number))
(root / "notes.md").write_text(f"""[Download Mic Relay for Mac]({download}) · macOS 14 or later · Apple silicon and Intel

Unzip the download, drag Mic Relay to Applications, and open it. Allow Accessibility when prompted. Connect your DJI Mic 3 receiver over USB, then open **Button Settings** from the waveform and star in the menu bar.

Already running Mic Relay 1.6 or later? Choose **Check for Updates…** in the menu.

[Setup and supported apps]({repo}#give-it-a-try) · [Source for this build]({repo}/tree/{os.environ["GITHUB_SHA"]})
""")

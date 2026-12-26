"""Prepare the provider's public OpenVPN profiles for a personal Android build."""
import io
import json
import re
import shutil
import sys
import zipfile
from pathlib import Path
from urllib.parse import urlparse

PAGE = "https://www.vpnbook.com/freevpn/openvpn"
HOSTS = ("de20.vpnbook.com", "de220.vpnbook.com")
OUT = Path("assets/auto_de.json")
LIMIT = 128 * 1024


def official(url):
    p = urlparse(url)
    return (p.scheme == "https" and p.hostname in
            {"www.vpnbook.com", "vpnbook.com", "static.vpnbook.com"}
            and p.port in (None, 443) and p.username is None)


def configs(data):
    """Read plain or zipped profiles in memory. Never unpack files to disk."""
    if len(data) > 1024 * 1024:
        return
    if not data.startswith(b"PK"):
        if len(data) <= LIMIT:
            yield data.decode("utf-8-sig")
        return
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        if len(archive.infolist()) > 32:
            return
        for item in archive.infolist():
            if not item.filename.lower().endswith(".ovpn") or item.file_size > LIMIT:
                continue
            with archive.open(item) as part:
                raw = part.read(LIMIT + 1)
                if len(raw) <= LIMIT:
                    yield raw.decode("utf-8-sig")


def download(page, host, port):
    # Interact only with the provider's normal public download controls.
    name = re.compile(re.escape(host), re.I)
    protocol = re.compile(r"\b" + ("TCP" if port == 443 else "UDP") +
                          r"\s*" + str(port) + r"\b", re.I)
    for label in (name, protocol):
        options = page.locator('button,[role="button"],label').filter(has_text=label)
        if options.count() and options.first.is_visible():
            options.first.click(timeout=6000)
        else:
            page.get_by_text(label).first.click(timeout=6000)
    controls = page.locator(
        'a[href],button,[role="button"],input[type="submit"],[download]'
    ).filter(has_text=re.compile(r"download|\.ovpn|\.zip", re.I))
    button = None
    priority = -1
    for i in range(min(25, controls.count())):
        choice = controls.nth(i)
        if not choice.is_visible() or not choice.is_enabled():
            continue
        label = choice.inner_text().strip()
        if re.search(r"download|\.ovpn|\.zip", label, re.I) and len(label) < 180:
            rank = 0
            if re.search(r"ovpn|zip|config", label, re.I):
                rank += 2
            if host.split('.')[0] in label.lower():
                rank += 4
            if rank > priority:
                button = choice
                priority = rank
    if button is None:
        button = page.get_by_text(re.compile(r"^Download\s+(?:\.ovpn|VPNBook|DE\d+)", re.I)).first
    with page.expect_download(timeout=12000) as waiting:
        button.click(timeout=4500)
    result = waiting.value
    if not (official(result.url) or
            (result.url.startswith("blob:") and official(result.url[5:]))):
        raise ValueError("unexpected download origin")
    path = result.path()
    if not path or path.stat().st_size > 1024 * 1024:
        raise ValueError("unexpected download size")
    return path.read_bytes()


def collect(page):
    response = page.goto(PAGE, wait_until="domcontentloaded", timeout=25000)
    if response is None or response.status != 200 or not official(page.url):
        print("VPNBook: public page unavailable", response.status if response else 0)
        return []
    profiles = []
    for host in HOSTS:
        if not official(page.url):
            break
        for port in (443, 25000):
            if any(row["host"] == host and row["port"] == port for row in profiles):
                continue
            try:
                raw = download(page, host, port)
                for text in configs(raw):
                    if not re.search(r"(?mi)^\s*<ca>\s*$", text):
                        continue
                    for p in (443, 25000):
                        if not re.search(r"(?mi)^\s*remote\s+\S+\s+" + str(p) + r"\b", text):
                            continue
                        if not any(row["host"] == host and row["port"] == p for row in profiles):
                            profiles.append({"host": host, "port": p, "text": text})
            except Exception as error:
                print("VPNBook:", host, port, type(error).__name__)
                if not official(page.url):
                    break
                if page.get_by_text(re.compile(
                    r"verify you are human|captcha|access denied", re.I
                )).count():
                    return profiles
    return profiles


def prepare():
    from playwright.sync_api import sync_playwright
    with sync_playwright() as pw:
        browser = pw.chromium.launch(
            executable_path=shutil.which("google-chrome") or shutil.which("chromium"),
            headless=True,
        )
        try:
            ctx = browser.new_context(accept_downloads=True, locale="en-US",
                                      service_workers="block")
            ctx.route("**/*", lambda route: route.continue_()
                      if official(route.request.url) else route.abort())
            return collect(ctx.new_page())
        finally:
            browser.close()


def main():
    if not Path("pubspec.yaml").is_file() or OUT.exists():
        sys.exit("Run from a clean checkout in the project root.")
    entries = prepare()
    if not entries:
        sys.exit("No public German profile obtained. See B01 in the notes.")
    # Only the downloaded public materials, never a personal login or password.
    OUT.write_text(json.dumps(entries), encoding="utf-8")
    print("German profile candidates:", len(entries))


if __name__ == "__main__":
    main()

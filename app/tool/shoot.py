import os
from pathlib import Path

from playwright.sync_api import sync_playwright

APP_DIR = Path(__file__).resolve().parent.parent
OUT = str(APP_DIR.parent / "_recon" / "shots")
CK = str(APP_DIR / "build" / "web" / "canvaskit")
URL = "http://127.0.0.1:8712/"
W, H = 412, 915
NAV_Y = H - 32

def handle(route):
    name = route.request.url.split("?")[0].split("/")[-1]
    path = os.path.join(CK, name)
    if os.path.exists(path):
        ctype = "application/wasm" if name.endswith(".wasm") else ("text/javascript" if name.endswith(".js") else "application/octet-stream")
        route.fulfill(path=path, content_type=ctype)
    else:
        route.continue_()

def shot(page, name):
    page.screenshot(path=fr"{OUT}\{name}.png")
    print("shot", name)

with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": W, "height": H}, device_scale_factor=2)
    page.route("https://www.gstatic.com/**", handle)
    page.goto(URL, wait_until="load")
    page.wait_for_timeout(16000)
    shot(page, "01-home")

    page.mouse.click(W * 1.5 / 4, NAV_Y); page.wait_for_timeout(9000); shot(page, "02-timetable")
    page.mouse.click(W * 2.5 / 4, NAV_Y); page.wait_for_timeout(9000); shot(page, "03-category")
    page.mouse.click(W * 3.5 / 4, NAV_Y); page.wait_for_timeout(4000); shot(page, "04-mine")
    page.mouse.click(W * 0.5 / 4, NAV_Y); page.wait_for_timeout(5000)
    page.mouse.click(170, 130); page.wait_for_timeout(9000); shot(page, "05-detail")
    page.mouse.wheel(0, 800); page.wait_for_timeout(2500); shot(page, "06-detail-episodes")
    browser.close()
print("done")

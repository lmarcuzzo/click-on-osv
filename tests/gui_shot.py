# [en] Screenshot of the Click dashboard tab.  [pt] Captura da aba Click da GUI.
# Usage/Uso: python gui_shot.py <out.png> [width height]
import sys, asyncio
from playwright.async_api import async_playwright
out = sys.argv[1]; w = int(sys.argv[2]) if len(sys.argv) > 2 else 1840; h = int(sys.argv[3]) if len(sys.argv) > 3 else 1160
async def main():
    async with async_playwright() as p:
        b = await p.chromium.launch()
        pg = await b.new_page(viewport={"width": w, "height": h})
        msgs = []
        pg.on("console", lambda m: msgs.append(f"console.{m.type}: {m.text}"))
        pg.on("pageerror", lambda e: msgs.append(f"pageerror: {e}"))
        await pg.goto("http://127.0.0.1:18000/dashboard/click/", wait_until="load")
        await pg.wait_for_timeout(4000)
        await pg.screenshot(path=out)
        print("\n".join(msgs[-15:]))
        await b.close()
asyncio.run(main())

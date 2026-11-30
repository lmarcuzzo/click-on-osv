# [en] Browser test of the Click dashboard tab (headless Chromium via Playwright):
#      example selector, Load example, Update NF (stop, write, start), Stop NF.
#      VM started with tests/run-qemu.sh (GUI on 127.0.0.1:18000).
# [pt] Teste no navegador da aba Click (Chromium headless via Playwright):
#      seletor de exemplos, Load example, Update NF (para, grava, inicia), Stop NF.
#      VM iniciada com tests/run-qemu.sh (GUI em 127.0.0.1:18000).
# Usage/Uso: python gui_flow.py <screenshot.png>   (pip install playwright; playwright install --with-deps chromium)
import asyncio, os, sys
from playwright.async_api import async_playwright
B = "http://127.0.0.1:" + os.environ.get("REST_PORT", "18000")
async def main():
    async with async_playwright() as p:
        b = await p.chromium.launch()
        pg = await b.new_page(viewport={"width": 1840, "height": 1160})
        dialogs = []
        async def on_dialog(d):
            dialogs.append(d.message); await d.accept()
        pg.on("dialog", lambda d: asyncio.ensure_future(on_dialog(d)))
        errs = []
        pg.on("pageerror", lambda e: errs.append(str(e)))
        await pg.goto(B + "/dashboard/click/", wait_until="load")
        await pg.wait_for_selector("#exampleFunction option", state="attached")
        opts = await pg.eval_on_selector_all("#exampleFunction option", "o => o.map(x => x.value)")
        print("examples:", opts)
        await pg.select_option("#exampleFunction", "firewall")
        await pg.click(".loadExample")
        await pg.wait_for_function("document.querySelector('#clickFunction').value.includes('Stateless Firewall')")
        print("load example: editor has firewall")
        await pg.click(".confUpdate")
        await pg.wait_for_function("document.body.innerText.includes('Stateless Firewall') && document.body.innerText.match(/NF Status\\s*Running/)", timeout=60000)
        print("update NF: running Stateless Firewall")
        await pg.wait_for_timeout(3000)
        await pg.screenshot(path=sys.argv[1])
        await pg.click(".nfStop")
        await pg.wait_for_function("document.body.innerText.match(/NF Status\\s*Not Running/)", timeout=60000)
        print("stop NF: not running")
        print("dialogs:", dialogs)
        print("page errors:", errs)
        await b.close()
asyncio.run(main())

import sys, os, time, io, base64
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from playwright.sync_api import sync_playwright
from PIL import Image, ImageDraw
from rec import Rec, VW, VH, DSF

OUT = os.environ['GIF_OUT']; os.makedirs(OUT, exist_ok=True)
PREVIEW = 'file://' + os.environ['GIF_PREVIEW']


def data_url(im):
    b = io.BytesIO(); im.save(b, 'PNG'); return 'data:image/png;base64,' + base64.b64encode(b.getvalue()).decode()


def brand_assets():
    ban = Image.new('RGB', (450, 50), '#1f4e8c'); d = ImageDraw.Draw(ban)
    for x in range(450): d.line([(x, 0), (x, 50)], fill=(31 + x // 12, 78 + x // 20, 140 + x // 8))
    d.rectangle([14, 13, 38, 37], fill='#ffffff'); d.rectangle([20, 19, 32, 31], fill='#1f4e8c')
    d.text((50, 17), 'CONTOSO IT', fill='#ffffff')
    ico = Image.new('RGBA', (64, 64), (0, 0, 0, 0)); d = ImageDraw.Draw(ico)
    d.rounded_rectangle([2, 2, 62, 62], 14, fill='#1f4e8c'); d.rectangle([20, 20, 44, 44], fill='#ffffff'); d.rectangle([27, 27, 37, 37], fill='#1f4e8c')
    return data_url(ban), data_url(ico)


# Extra stub behaviour some scenes need, layered over stub.js.
EXTRA = r"""
([banner, icon]) => { const wv = window.chrome.webview, post = wv.postMessage, emit = wv.__emit;
  const fam = [['BrotherHL', 'Brother HL Series', 'Brother', 18, true], ['BrotherTD', 'Brother TD Series', 'Brother', 6, false], ['HPUniversal', 'HP Universal Printing PCL 6', 'HP', 0, true],
    ['HPM404', 'HP LaserJet Pro M304/M305/M404/M405', 'HP', 0, false], ['CanonGPlus', 'Canon Generic Plus PCL6', 'Canon', 0, false], ['RicohMP', 'Ricoh MP Series', 'Ricoh', 0, false]];
  const models = n => Array.from({ length: n }, (_, i) => 'Brother HL-L' + (2350 + i * 20) + 'DW');
  wv.postMessage = msg => { const a = msg && msg.action, p = (msg && msg.payload) || {};
    if (a === 'build-package' && window.__block && !p.OverrideRed) {
      setTimeout(() => emit('build-log', { line: 'Pre-deploy checks: 1 problem stops this build' }), 300);
      setTimeout(() => emit('build-progress', { step: '1/5', label: 'Pre-deploy checks' }), 350);
      setTimeout(() => emit('preflight-blocked', { findings: [
        { level: 'red', code: 'signer-changed', message: "The signer changed: earlier 7-Zip packages were signed by 'Igor Pavlov', this installer by 'Pavlov Software Ltd'." },
        { level: 'amber', code: 'newer-available', message: 'winget has a newer version of 7zip.7zip: 25.01.' }] }), 1300);
      return; }
    if (a === 'import-builtin-driver-families') {
      setTimeout(() => { emit('driver-library-data', { drivers: fam.map(f => ({ DriverID: f[0], DisplayName: f[1], Manufacturer: f[2], Architecture: 'x64', HasFiles: f[4], Models: f[3] ? models(f[3]) : [], InfPath: 'driver.inf', DriverName: f[1] })) });
        emit('builtin-families-imported', { ok: true, added: 11, updated: 0, total: 11 }); }, 700); return; }
    if (a === 'get-psadt-stock-assets') { emit('psadt-stock-assets', { ok: true, banner, icon }); return; }
    if (a === 'deploy-feedback') return;
    if (a === 'save-profile') { setTimeout(() => emit('profile-saved', { ok: true }), 200); return; }
    return post(msg); }; }
"""


def page(p, hash_=''):
    b = p.chromium.launch(args=['--no-sandbox', '--disable-gpu', '--disable-dev-shm-usage', '--font-render-hinting=none'])
    pg = b.new_page(viewport={'width': VW, 'height': VH}, device_scale_factor=DSF)
    errs = []; pg.on('pageerror', lambda e: errs.append(str(e)))
    pg.goto(PREVIEW + hash_); pg.wait_for_timeout(2300)
    pg.evaluate(EXTRA, list(brand_assets()))
    pg.evaluate("() => { try { send('get-psadt-stock-assets', {}); } catch (e) {} document.getElementById('toasts').innerHTML = ''; }")
    return b, pg, errs


def js(r, code, arg=None): return r.pg.evaluate(code, arg)
def nav(r, s):
    js(r, "document.getElementById('toasts').innerHTML = ''")
    r.click(f'.nav-btn[data-go={s}]', after=450)
def seg(r, name): r.click(f'[data-set-seg="{name}"]', after=450)
def details(r, card):
    if not js(r, f"() => document.querySelector('{card} details.cmore').open"): r.click(f'{card} details.cmore > summary', after=450)
def dlg_ok(r, after=500): r.click('#ui-dlg [data-ui="ok"]', after=after)
def dlg_cancel(r): r.click('#ui-dlg [data-ui="cancel"]', after=300)
def close_ready(r, timeout=20000):
    r.until("() => { const c = document.querySelector('#ui-dlg-foot [data-ui=\"close\"]'); return c && !c.disabled; }", timeout=timeout)
def dlg_close(r, ms=900): close_ready(r); r.hold(ms); r.click('#ui-dlg-foot [data-ui="close"]', after=400)
def radio(r, v): r.click(f'#ui-dlg input[value="{v}"]', after=300)
def pick_installer(r):
    r.click('#drop', after=400)
    r.until("() => document.getElementById('f-appid').value === '7Zip'")
def wait_done(r): r.until("() => document.getElementById('screen-done').classList.contains('on')", timeout=15000)
def setsel(r, sel, v): js(r, "([s, v]) => { const e = document.querySelector(s); e.value = v; e.dispatchEvent(new Event('change', { bubbles: true })); }", [sel, v])


# ---------------------------------------------------------------------------
def scene_hero(r):
    nav(r, 'build')
    r.click('#segMode [data-val="simple"]', after=400)
    pick_installer(r); r.run(1300)
    r.hover('#checks-list', 700)
    r.click('#btn-build', after=200); wait_done(r); r.run(900)
    r.hover('#done-test', 500)
    r.click('#done-test', after=300)
    r.click('#test-modal-start', after=200)
    r.until("() => /Local test complete/.test(document.getElementById('test-log').textContent)", timeout=15000)
    r.run(1200); r.park(); r.hold(1800)


def scene_build(r):
    nav(r, 'build')
    r.caption('Three questions decide what you get', 1300)
    r.hover('#segTarget [data-val="intunewin"]', 300)
    r.hover('#segTarget [data-val="psadt"]', 300)
    r.click('#segMode [data-val="simple"]', after=600)
    r.caption('Pick an installer: it is read for you', 700)
    pick_installer(r); r.run(1200)
    r.nocap()
    r.hover('#inspect-chips', 900)
    r.caption('Silent switch and registry name come from winget', 600)
    r.hover('#f-registryname', 700)
    r.hover('#f-silentargs', 700)
    r.nocap()
    r.click('#extras-toggle', after=600)
    r.reveal('#extras-panel', 80); r.hold(1300)
    r.caption('The manifest shows exactly what ships', 600)
    r.hover('#manifest', 1200)
    r.hover('#checks-list', 1000)
    r.nocap()
    r.click('#btn-build', after=200)
    r.until("() => document.getElementById('screen-done').classList.contains('on')", timeout=15000)
    r.run(700)
    r.caption('Every value Intune asks for, with copy buttons', 1500)
    r.nocap()
    r.hover('#done-sheet .copy, #done-sheet button', 500)
    js(r, "document.querySelector('#done-sheet').closest('.screen, [id^=screen]').setAttribute('data-x', 1)")
    r.reveal('#done-step-intune', 60); r.hold(400)
    r.scroll_el('#screen-done', 420); r.hold(1500)
    r.park(); r.hold(1000)


def scene_test(r):
    nav(r, 'build'); r.click('#segMode [data-val="simple"]', after=200)
    pick_installer(r); r.run(400)
    r.click('#btn-build', after=200); wait_done(r); r.run(400)
    r.caption('Test it here: install, detect, uninstall as SYSTEM', 1200); r.nocap()
    r.click('#done-test', after=400)
    r.hover('#test-also-uninstall', 500)
    r.click('#test-modal-start', after=200)
    r.until("() => /Local test complete/.test(document.getElementById('test-log').textContent)", timeout=15000)
    r.run(1600)
    r.caption('It offers what it learned: the minimum version, a winget fix', 1800); r.nocap()
    r.scroll_el('#test-log', 900); r.hold(1500)
    btn = js(r, "() => { const b = [...document.querySelectorAll('#test-log button, #test-modal button')].find(b => /winget|contribut/i.test(b.textContent)); if (b) { b.id = '__wg'; return true; } return false; }")
    if btn:
        r.click('#__wg', after=1400); r.run(800)
    r.park(); r.hold(1800)


def scene_checks(r):
    nav(r, 'build'); r.click('#segMode [data-val="simple"]', after=200)
    r.click('#drop', after=300); r.until("() => document.getElementById('f-appid').value === '7Zip'"); r.run(300)
    r.click('#btn-build', after=200); wait_done(r); r.run(300)
    nav(r, 'build')
    r.click('#reDrop', after=300) if js(r, "() => !!document.querySelector('#reDrop') && document.querySelector('#reDrop').offsetParent !== null") else r.click('#drop', after=300)
    r.caption('The next 7-Zip installer: last build\u2019s settings come back', 600)
    r.run(1600); r.nocap()
    r.hover('#inspect-chips', 1000)
    js(r, "window.__block = true")
    r.caption('Its signer changed, so the build stops', 500)
    r.click('#btn-build', after=200)
    r.until("() => document.getElementById('progress-error').style.display === 'block'", timeout=8000)
    r.run(900); r.nocap()
    r.hover('#progress-error-msg', 1600)
    r.caption('Only an explicit Build anyway continues', 1000); r.nocap()
    r.click('#preflight-override', after=300)
    wait_done(r); r.run(900); r.park(); r.hold(1500)


def scene_psadt(r):
    nav(r, 'profiles')
    r.caption('Client profiles: branding per customer', 1300); r.nocap()
    r.click('#profiles-strip [data-profile="Contoso"], #profiles-strip > *:first-child', after=600)
    r.hover('#pf-preview-v3', 900)
    r.click('#segPfSwap button:nth-of-type(2)', after=900)
    r.click('#segPfSwap button:nth-of-type(1)', after=700)
    nav(r, 'build')
    r.click('#segTarget [data-val="psadt"]', after=500)
    pick_installer(r); r.run(800)
    r.reveal('#sec-wrap', 70); r.hold(500)
    r.caption('PSADT v3, v4 or both, with a live preview', 900); r.nocap()
    r.click('#segPsadtVersion button:nth-of-type(2)', after=600)
    if js(r, "() => { const d = document.getElementById('bp-disclosure'); return !!d && d.offsetParent !== null; }"):
        r.click('#bp-disclosure', after=600)
    r.reveal('#bp-panel', 80); r.hold(1200)
    if js(r, "() => !!document.querySelector('#segBpSwap button:nth-of-type(2)')"):
        r.click('#segBpSwap button:nth-of-type(2)', after=1000)
    r.park(); r.hold(1500)


def scene_printer(r):
    nav(r, 'build')
    r.caption('Printers: queue, driver and port, no installer', 1200); r.nocap()
    r.click('#segKind [data-val="printer"]', after=600)
    r.click('#driver-lib-import-builtin', after=300)
    r.until("() => /Done/.test(document.getElementById('builtin-import-status').textContent)")
    r.run(800)
    r.hover('#builtin-import-status', 1200)
    r.click('#f-driverid', after=200); r.pg.keyboard.press('Escape')
    setsel(r, '#f-driverid', 'BrotherHL'); r.run(700)
    r.caption('One driver covers a whole model family', 500); r.nocap()
    r.hover('#f-drivermodel', 400); setsel(r, '#f-drivermodel', 'Brother HL-L2410DW'); r.run(800)
    r.type('#f-printername', 'Finance 3F', per=2)
    r.type('#f-porthost', '10.20.3.41', per=2)
    r.type('#f-printerlocation', 'Level 3, finance', per=3)
    r.hover('#manifest', 1500)
    r.park(); r.hold(1500)


def scene_tour(r):
    nav(r, 'home')
    r.caption('Home: what needs you, and did last week\u2019s deploys work?', 1500); r.nocap()
    if js(r, "() => !!document.querySelector('[data-feedback][data-outcome=\"ok\"]')"):
        r.hover('[data-feedback][data-outcome="ok"]', 700)
        r.click('[data-feedback][data-outcome="ok"]', after=800)
    nav(r, 'fleet')
    r.caption('App fleet: every version built, tested, deployed, installed', 1300); r.nocap()
    r.hover('#fleet-table tr.r:nth-of-type(6) .ledger', 900)
    r.click('[data-fleet-view="needs"]', after=700)
    r.click('[data-fleet-view="newer"]', after=700)
    r.click('[data-fleet-view="all"]', after=400)
    r.type('#fleet-filter', 'note', per=1); r.hold(700)
    js(r, "() => { const f = document.getElementById('fleet-filter'); f.value = ''; f.dispatchEvent(new Event('input', { bubbles: true })); }"); r.run(300)
    r.click('[data-select="Slack"]', after=200); r.click('[data-select="7Zip"]', after=600)
    r.hover('#fleet-bulk-bar', 800)
    r.click('#fleet-bulk-clear', after=300)
    nav(r, 'history'); r.hold(1300)
    nav(r, 'profiles'); r.hold(1100)
    nav(r, 'worker'); r.hold(1100)
    for name in ('checks', 'pc', 'look'): seg(r, name); r.hold(800)
    seg(r, 'conn'); r.hold(500)
    nav(r, 'docs'); r.hold(700); r.hover('#screen-docs [data-help="the-interface"]', 900)
    r.park(); r.hold(600)


def scene_keys(r):
    nav(r, 'home')
    r.caption('Ctrl K: every screen and action', 1100); r.nocap()
    r.key('Control+k', 500)
    for ch in 'epm':
        r.pg.keyboard.type(ch); r.snap(160)
    r.hold(1200)
    r.key('ArrowDown', 400); r.key('ArrowUp', 400)
    r.key('Enter', 900); r.hold(800)
    r.key('Control+k', 400)
    for ch in 'printer':
        r.pg.keyboard.type(ch); r.snap(110)
    r.hold(900); r.key('Enter', 1000)
    nav(r, 'worker'); seg(r, 'look')
    r.reveal('#tgl-reduce-motion', 220); r.hold(500)
    r.caption('High contrast and a colour-blind safe palette', 600); r.nocap()
    r.click('#tgl-high-contrast', after=900)
    r.click('#tgl-colorblind', after=900)
    nav(r, 'fleet'); r.hold(1700)
    nav(r, 'worker'); seg(r, 'look'); r.reveal('#tgl-reduce-motion', 220)
    r.click('#tgl-high-contrast', after=400); r.click('#tgl-colorblind', after=600)
    r.park(); r.hold(800)


def scene_cloudflare(r):
    nav(r, 'home')
    r.caption('Getting started lists what is left to set up', 1100); r.nocap()
    r.click('#getting-started-card button[data-setup-goals]', after=700); r.hold(1300)
    dlg_ok(r, 700); r.hold(1300)
    dlg_ok(r, 500)
    r.type('#ui-f-token', 'cf_9Jq2xV7mT4pL0wR8sK3nB6dY1zA5cE', per=4)
    dlg_ok(r, 400)
    r.pg.wait_for_selector('#ui-f-orgName', timeout=10000); r.run(500)
    radio(r, 'a' * 32)
    r.type('#ui-f-orgName', 'Contoso IT', per=2)
    r.type('#ui-f-pass', 'correct-horse-42', per=3)
    r.type('#ui-f-again', 'correct-horse-42', per=3)
    dlg_ok(r, 200)
    r.caption('Setup runs in the background with a live log', 300)
    dlg_close(r, 1300); r.nocap()
    js(r, "() => { if (!document.getElementById('ui-dlg').hidden) document.querySelector('#ui-dlg [data-ui=\"cancel\"]')?.click(); }")
    nav(r, 'worker'); r.hold(900); details(r, '#worker-connect-card')
    r.reveal('#screen-worker [data-worker-act]', 120); r.hold(1500)
    r.park(); r.hold(800)


def scene_worker(r):
    js(r, "window.__workerUrl = 'https://app-updater.contoso.workers.dev'; send('get-worker', {}); send('get-fleet', {}); send('get-status', {});")
    nav(r, 'worker'); r.run(400); details(r, '#worker-connect-card')
    r.caption('Every worker action is a dialog with a live log', 1100); r.nocap()
    r.click('[data-worker-act="domain"]', after=500)
    r.type('#ui-f-domain', 'updates.contoso.com', per=2)
    r.type('#ui-f-token', 'cf_9Jq2xV7mT4pL0wR8sK3nB6dY1zA5cE', per=5)
    dlg_ok(r, 200); dlg_close(r, 1100)
    r.click('[data-worker-act="rotate"]', after=900)
    r.hold(900); dlg_cancel(r)
    r.click('[data-worker-act="disconnect"]', after=900)
    r.hold(1500); dlg_cancel(r)
    r.park(); r.hold(700)


def scene_epm(r):
    nav(r, 'build')
    r.caption('EPM rule: let standard users run one installer elevated', 800)
    r.click('#segTarget [data-val="epm"]', after=900); r.nocap()
    for i in range(3):
        r.hold(1500); r.click('#tour-next', after=700)
    r.hold(1300); r.click('#tour-skip', after=500)
    js(r, "() => { if (!document.getElementById('ui-dlg').hidden) document.querySelector('#ui-dlg [data-ui=\"cancel\"]').click(); }")
    pick_installer(r); r.run(900)
    r.hover('#manifest', 1200)
    r.click('#btn-build', after=200); wait_done(r); r.run(900)
    r.caption('No package: the hash, signer and policy to use', 1300); r.nocap()
    r.reveal('#done-sheet', 60); r.hover('#done-sheet', 1200)
    r.park(); r.hold(1200)


def scene_intune(r):
    nav(r, 'worker'); r.reveal('#intune-section', 60); r.hold(500); details(r, '#intune-section')
    r.caption('Adding rules stays off until you switch it on', 900); r.nocap()
    r.click('#tgl-intune-write', after=600); r.hold(1200); dlg_ok(r, 400)
    r.click('#intune-set-connect', after=600); r.hold(1200)
    dlg_ok(r, 300)
    r.caption('Device-code sign-in, nothing registered in your tenant', 300)
    dlg_close(r, 1200); r.nocap()
    nav(r, 'fleet'); r.click('[data-fleet-view="epm"]', after=900)
    r.caption('Your EPM policies next to the versions AppUpdater verified', 1300); r.nocap()
    r.reveal('#intune-pol-sec', 80); r.hold(1400)
    r.reveal('#fleet-epm', 20); r.hold(400)
    r.click('[data-epm-add="powertoys"]', after=700); r.hold(1800)
    r.caption('Previewed, written, then read back from Intune', 300)
    dlg_ok(r, 200); dlg_close(r, 1500); r.nocap()
    r.park(); r.hold(900)


def scene_setup(r):
    nav(r, 'fleet'); r.click('[data-fleet-view="epm"]', after=500)
    r.click('#epm-fleet-setup', after=400)
    r.caption('Example versions run along the real path', 600); r.nocap()
    r.run(9000, 110)
    dlg_cancel(r)
    nav(r, 'worker'); r.reveal('#epm-section', 60); r.hold(400)
    r.click('#epm-setup', after=600)
    r.caption('Choose where checks run, with the cost of each', 1400); r.nocap()
    radio(r, 'azure'); r.hold(600); dlg_ok(r, 500)
    r.hold(1800); dlg_ok(r, 300); r.run(900)
    r.pg.wait_for_selector('#ui-dlg input[value="westeurope"]', timeout=10000)
    radio(r, 'westeurope'); r.hold(700)
    dlg_ok(r, 200); dlg_close(r, 1200)
    r.hold(1200); dlg_ok(r, 200); dlg_close(r, 900)
    r.caption('A test run proves it before you rely on it', 300)
    dlg_close(r, 1500); r.nocap()
    r.reveal('#epm-section', 60); r.hold(1500)
    nav(r, 'fleet'); r.click('[data-fleet-view="epm"]', after=500)
    r.reveal('#epm-runs-sec', 60)
    r.caption('Runs: what each check did, and why', 1900); r.nocap()
    r.park(); r.hold(800)


SCENES = {'hero': scene_hero, 'build': scene_build, 'test': scene_test, 'checks': scene_checks, 'psadt': scene_psadt,
          'printer': scene_printer, 'tour': scene_tour, 'keys': scene_keys, 'cloudflare': scene_cloudflare,
          'worker': scene_worker, 'epm': scene_epm, 'intune': scene_intune, 'epm-setup': scene_setup}

if __name__ == '__main__':
    names = sys.argv[1:] or list(SCENES)
    with sync_playwright() as p:
        for n in names:
            t = time.time()
            b, pg, errs = page(p)
            r = Rec(pg)
            try:
                SCENES[n](r)
            except Exception as e:
                pg.screenshot(path=os.path.join(OUT, n + '-FAIL.png')); print(f'{n}: FAILED {str(e)[:300]}'); b.close(); continue
            out = os.path.join(OUT, n + '.gif')
            fr, ms = r.save(out)
            b.close()
            os.system(f'{os.environ["GIF_TOOLS"]}/libs/usr/bin/gifsicle -O3 --batch "{out}"')
            print(f'{n}: {fr} frames {ms/1000:.1f}s {os.path.getsize(out)/1e6:.2f}MB {time.time()-t:.0f}s errs={errs or "none"}', flush=True)

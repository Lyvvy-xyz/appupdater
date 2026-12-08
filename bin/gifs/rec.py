"""Motion recorder for README GIFs: real mouse, visible cursor, typing, smooth scroll, 2x render."""
import os, io, math, hashlib
from PIL import Image

VW, VH, DSF, OUTW = 1280, 760, 2, 1280   # viewport, render scale, output width

CURSOR_CSS = """
#__cur{position:fixed;left:0;top:0;width:22px;height:22px;z-index:2147483647;pointer-events:none;transform:translate(-100px,-100px);
  filter:drop-shadow(0 1px 1.5px rgba(0,0,0,.6))}
#__cur svg{width:22px;height:22px;display:block}
.__rip{position:fixed;z-index:2147483646;pointer-events:none;width:34px;height:34px;margin:-17px 0 0 -17px;border-radius:50%;
  border:2.5px solid #F38020;background:rgba(243,128,32,.22);transform:scale(.3);opacity:1;transition:transform .35s ease-out,opacity .45s ease-out}
.__rip.go{transform:scale(1.25);opacity:0}
#__cap{position:fixed;left:50%;bottom:44px;transform:translateX(-50%);z-index:2147483645;pointer-events:none;
  font:600 14px/1.3 'Segoe UI',system-ui,sans-serif;color:#fff;background:rgba(20,22,26,.92);border:1px solid #F38020;
  border-radius:8px;padding:7px 14px;box-shadow:0 6px 24px rgba(0,0,0,.5);opacity:0;transition:opacity .25s;white-space:nowrap}
#__cap.on{opacity:1}
#__tag{position:fixed;bottom:34px;right:16px;z-index:9999;font:11px system-ui;color:#8A8881;border:1px solid #3a3d44;
  border-radius:10px;padding:2px 9px;background:#16181c;pointer-events:none}
#pv-bar{display:none!important} body > div[style*="bottom:8px"]{display:none!important}
"""
CURSOR_SVG = ('<svg viewBox="0 0 22 22"><path d="M3 2 L3 18 L7.2 14.2 L10 20.5 L12.8 19.3 L10.1 13.1 L15.8 13.1 Z" '
              'fill="#fff" stroke="#111" stroke-width="1.3" stroke-linejoin="round"/></svg>')


def ease(t): return 0.5 - 0.5 * math.cos(math.pi * t)


class Rec:
    def __init__(self, pg):
        self.pg, self.frames, self.last, self.cx, self.cy = pg, [], None, VW * 0.55, VH * 0.6
        pg.add_style_tag(content=CURSOR_CSS)
        pg.evaluate("""svg => { const c = document.createElement('div'); c.id = '__cur'; c.innerHTML = svg; document.body.appendChild(c);
          const k = document.createElement('div'); k.id = '__cap'; document.body.appendChild(k);
          const t = document.createElement('div'); t.id = '__tag'; t.textContent = 'Example data'; document.body.appendChild(t); }""", CURSOR_SVG)
        self._place()

    # --- frames -------------------------------------------------------------
    def snap(self, ms=40):
        png = self.pg.screenshot(type='png')
        h = hashlib.md5(png).digest()
        if self.frames and h == self.last:
            self.frames[-1][1] += ms
            return
        im = Image.open(io.BytesIO(png)).convert('RGB')
        if im.width != OUTW:
            im = im.resize((OUTW, round(im.height * OUTW / im.width)), Image.LANCZOS)
        self.frames.append([im, ms]); self.last = h

    def hold(self, ms): self.snap(ms)

    def run(self, ms, step=90):
        """Record live for about ms (logs, progress bars, animations)."""
        for _ in range(max(1, ms // step)):
            self.pg.wait_for_timeout(step * 0.6); self.snap(step)

    def until(self, js, step=110, timeout=20000, arg=None):
        t = 0
        while not self.pg.evaluate(js, arg):
            self.pg.wait_for_timeout(step * 0.6); self.snap(step); t += step
            if t > timeout: raise TimeoutError(js)

    # --- cursor -------------------------------------------------------------
    def _place(self):
        self.pg.evaluate("([x, y]) => document.getElementById('__cur').style.transform = `translate(${x - 3}px, ${y - 2}px)`", [self.cx, self.cy])

    def move(self, x, y, n=None):
        d = math.hypot(x - self.cx, y - self.cy)
        n = n or max(4, min(14, int(d / 55)))
        x0, y0 = self.cx, self.cy
        for i in range(1, n + 1):
            t = ease(i / n)
            self.cx, self.cy = x0 + (x - x0) * t, y0 + (y - y0) * t
            self._place(); self.snap(28)
        self.pg.mouse.move(x, y)

    def box(self, sel):
        self.pg.wait_for_selector(sel, state='visible', timeout=15000)
        self.reveal(sel)
        b = self.pg.locator(sel).first.bounding_box()
        return b['x'] + b['width'] / 2, b['y'] + b['height'] / 2

    def reveal(self, sel, top=90):
        """Smoothly scroll the nearest scroller so sel is in view."""
        info = self.pg.evaluate("""([sel, top]) => { const el = document.querySelector(sel); if (!el) return null;
          let s = el.parentElement; while (s && !(s.scrollHeight > s.clientHeight + 4 && /(auto|scroll)/.test(getComputedStyle(s).overflowY))) s = s.parentElement;
          const r = el.getBoundingClientRect(); const vh = s ? s.getBoundingClientRect() : { top: 0, bottom: innerHeight };
          if (r.top >= vh.top + 10 && r.bottom <= vh.bottom - 10) return null;
          if (!s) return null; s.setAttribute('data-__scr', '1');
          return [s.scrollTop, Math.max(0, Math.min(s.scrollHeight - s.clientHeight, s.scrollTop + r.top - vh.top - top))]; }""", [sel, top])
        if info: self.scroll_to(info[0], info[1])

    def scroll_to(self, a, b, n=None, sel='[data-__scr="1"]'):
        n = n or max(5, min(16, int(abs(b - a) / 40)))
        for i in range(1, n + 1):
            self.pg.evaluate("([s, y]) => { const e = document.querySelector(s); if (e) e.scrollTop = y; }", [sel, a + (b - a) * ease(i / n)])
            self.snap(30)
        self.pg.evaluate("() => document.querySelectorAll('[data-__scr]').forEach(e => e.removeAttribute('data-__scr'))")

    def scroll_el(self, sel, by):
        a = self.pg.evaluate("s => document.querySelector(s).scrollTop", sel)
        self.pg.evaluate("s => document.querySelector(s).setAttribute('data-__scr', '1')", sel)
        mx = self.pg.evaluate("s => document.querySelector(s).scrollHeight - document.querySelector(s).clientHeight", sel)
        self.scroll_to(a, max(0, min(mx, a + by)))

    def ripple(self):
        self.pg.evaluate("""([x, y]) => { const r = document.createElement('div'); r.className = '__rip'; r.style.left = x + 'px'; r.style.top = y + 'px';
          document.body.appendChild(r); requestAnimationFrame(() => requestAnimationFrame(() => r.classList.add('go'))); setTimeout(() => r.remove(), 600); }""", [self.cx, self.cy])

    def click(self, sel, after=350, dx=0, dy=0):
        x, y = self.box(sel)
        self.move(x + dx, y + dy)
        self.snap(120)
        self.ripple(); self.pg.mouse.click(x + dx, y + dy)
        self.run(after, 70)

    def hover(self, sel, ms=500):
        x, y = self.box(sel); self.move(x, y); self.hold(ms)

    def type(self, sel, text, per=2, clear=True):
        self.click(sel, after=120)
        if clear: self.pg.locator(sel).first.fill('')
        for i in range(0, len(text), per):
            self.pg.keyboard.type(text[i:i + per]); self.snap(45)
        self.hold(250)

    def key(self, k, after=300):
        self.pg.keyboard.press(k); self.run(after, 70)

    def caption(self, text, ms=1400):
        self.pg.evaluate("t => { const c = document.getElementById('__cap'); if (!t) { c.classList.remove('on'); return; } c.textContent = t; c.classList.add('on'); }", text)
        self.pg.wait_for_timeout(260); self.snap(ms)

    def nocap(self): self.caption('', 120)

    def park(self, x=None, y=None):
        self.move(x if x is not None else VW - 60, y if y is not None else VH - 120)

    # --- output -------------------------------------------------------------
    def save(self, out, colors=255):
        frames = self.frames
        # One palette for every frame keeps colours steady between frames.
        sample = [f[0] for f in frames[:: max(1, len(frames) // 24)]]
        w, h = sample[0].size
        sheet = Image.new('RGB', (w, h * len(sample)))
        for i, im in enumerate(sample): sheet.paste(im, (0, h * i))
        sheet = sheet.resize((w // 2, h * len(sample) // 2), Image.BOX)
        pal = sheet.quantize(colors=colors, method=Image.Quantize.MEDIANCUT)
        q = [f[0].quantize(palette=pal, dither=Image.Dither.NONE) for f in frames]
        q[0].save(out, save_all=True, append_images=q[1:], duration=[max(20, f[1]) for f in frames], loop=0, optimize=False, disposal=1)
        return len(frames), sum(f[1] for f in frames)

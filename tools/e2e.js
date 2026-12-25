// The built site in a real browser, on an emulated phone and a computer, driven by real touches and keys.
// node tools/e2e.js   (after tools/web_build.sh; uses the installed Google Chrome)
const fs = require('fs');
const http = require('http');
const path = require('path');
const { chromium, devices } = require('playwright');

const site = path.join(__dirname, '..', 'site');
const shots = path.join(__dirname, '..', 'test-results');
const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json', '.png': 'image/png' };
const failures = [];
const expect = (ok, what) => { console.log(`${ok ? '  ok  ' : '  FAIL'} ${what}`); if (!ok) failures.push(what); };

function serve() {
  const server = http.createServer((request, response) => {
    const name = decodeURIComponent(request.url.split('?')[0]);
    const file = path.join(site, name === '/' ? 'index.html' : name);
    if (!file.startsWith(site) || !fs.existsSync(file)) { response.writeHead(404); response.end(); return; }
    response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream' });
    fs.createReadStream(file).pipe(response);
  });
  return new Promise(done => server.listen(0, '127.0.0.1', () => done(server)));
}

async function open(browser, url, options) {
  const context = await browser.newContext({ serviceWorkers: 'block', ...options });
  const page = await context.newPage();
  const errors = [];
  page.on('pageerror', e => errors.push(String(e)));
  page.on('console', m => { if (/SCRIPT ERROR|Uncaught/.test(m.text())) errors.push(m.text()); });
  await page.goto(url);
  await page.waitForFunction(() => window.bike !== undefined, null, { timeout: 90000 });
  await page.waitForTimeout(2000);
  return { context, page, errors };
}

const bike = page => page.evaluate(() => window.bike);

// Holds the gas until the bike is at `speed` km/h, then keeps about there for as long as `during` runs.
async function atSpeed(page, gas, speed, during) {
  let on = false;
  const set = async down => { if (down !== on) { on = down; await gas(down); } };
  const giveUp = Date.now() + 60000;
  const until = async (done) => {
    while (!(await done())) {
      const now = await bike(page);
      if (now.crashed || Date.now() > giveUp) throw new Error(`never got to ${speed} km/h: ${JSON.stringify(now)}`);
      await set(now.speed < speed);
      await page.waitForTimeout(100);
    }
  };
  await until(async () => (await bike(page)).speed >= speed);
  const end = Date.now() + during.ms;
  await during.start();
  await until(async () => Date.now() >= end);
  await set(false);
}

(async () => {
  if (!fs.existsSync(path.join(site, 'index.pck'))) { console.log('no build: run tools/web_build.sh first'); process.exit(1); }
  fs.mkdirSync(shots, { recursive: true });
  const server = await serve();
  const url = `http://127.0.0.1:${server.address().port}/index.html?perf=1`;
  const browser = await chromium.launch({ channel: 'chrome', headless: true, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist'] });
  try {
    console.log('phone');
    const phone = await open(browser, url, { viewport: { width: 812, height: 375 }, deviceScaleFactor: 3, hasTouch: true, isMobile: true, userAgent: devices['Pixel 7'].userAgent });
    const cdp = await phone.context.newCDPSession(phone.page);
    const held = new Map();
    const pads = { left: [70, 303], right: [198, 303], gas: [738, 276] };
    const finger = async (pad, down) => {
      const id = pad === 'gas' ? 1 : 0;
      const point = { x: pads[pad][0], y: pads[pad][1], id };
      if (down) held.set(id, point); else held.delete(id);
      // a start names every finger down; an end names the one that lifts
      await cdp.send('Input.dispatchTouchEvent', { type: down ? 'touchStart' : 'touchEnd', touchPoints: down ? [...held.values()] : [point] });
    };
    const sharp = await phone.page.evaluate(() => document.querySelector('canvas').width);
    expect(sharp === 812 * 3, `draws at the screen's own resolution (${sharp} pixels wide)`);
    for (const [pad, way] of [['right', 1], ['left', -1]]) {
      const before = await bike(phone.page);
      await atSpeed(phone.page, down => finger('gas', down), 12, { ms: 2000, start: () => finger(pad, true) });
      const after = await bike(phone.page);
      await finger(pad, false);
      const turned = (after.heading - before.heading) * way;
      expect(turned > 25 && !after.crashed, `${pad} arrow turns the bike at walking pace (${turned.toFixed(0)} degrees)`);
      await phone.page.screenshot({ path: path.join(shots, `phone-${pad}.png`), scale: 'css' });
      // start again from the middle of the road
      await phone.page.touchscreen.tap(758, 38);
      await phone.page.waitForTimeout(500);
      await phone.page.touchscreen.tap(228, 72);  // Restart
      await phone.page.waitForTimeout(1500);
      held.clear();
      const again = await bike(phone.page);
      expect(Math.abs(again.x) < 0.5 && Math.abs(again.z) < 3 && again.speed < 3, 'Menu, then Restart, puts the bike back at the start');
    }
    expect(phone.errors.length === 0, `no errors ${phone.errors.join(' | ')}`);
    await phone.context.close();

    console.log('computer');
    const desk = await open(browser, url, { viewport: { width: 1280, height: 720 } });
    await desk.page.keyboard.press('Escape');
    const before = await bike(desk.page);
    const key = down => desk.page.keyboard[down ? 'down' : 'up']('w');
    await atSpeed(desk.page, key, 15, { ms: 1500, start: () => desk.page.keyboard.down('d') });
    const after = await bike(desk.page);
    await desk.page.keyboard.up('d');
    expect(after.heading - before.heading > 25 && !after.crashed, `D turns the bike (${(after.heading - before.heading).toFixed(0)} degrees)`);
    await desk.page.screenshot({ path: path.join(shots, 'computer.png') });
    expect(desk.errors.length === 0, `no errors ${desk.errors.join(' | ')}`);
  } finally {
    await browser.close();
    server.close();
  }
  console.log(failures.length ? 'browser checks FAILED' : 'browser checks passed');
  process.exit(failures.length ? 1 : 0);
})().catch(e => { console.log(e); process.exit(1); });

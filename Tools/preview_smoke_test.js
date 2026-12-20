const path = require('path');
const { pathToFileURL } = require('url');
// Requires playwright-core in .tools/preview-node (see README). Drives the installed Edge.
const { chromium } = require(path.resolve(__dirname, '..', '.tools', 'preview-node', 'node_modules', 'playwright-core'));
const EDGE = process.env.EDGE_PATH || 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe';
(async () => {
  const browser = await chromium.launch({ executablePath: EDGE, headless: true });
  const context = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, locale: 'en-US', timezoneId: 'UTC' });
  const page = await context.newPage();
  const errors = [];
  page.on('pageerror', e => errors.push('pageerror: ' + e.message));
  page.on('console', m => { if (m.type() === 'error') errors.push('console: ' + m.text()); });
  const results = [];
  async function step(name, fn) {
    try { await fn(); results.push(['PASS', name]); } catch (e) { results.push(['FAIL', name + ' :: ' + e.message]); }
  }
  await page.goto(pathToFileURL(path.resolve(__dirname, '..', 'preview', 'index.html')).href, { waitUntil: 'load' });
  await page.waitForFunction(() => window.__previewReady === true);
  const startCount = await page.evaluate(() => DATA.records.length);
  await step('camera toggles and controls', async () => {
    await page.evaluate(() => { toggleSetting('gps'); toggleSetting('gps'); cycleFlash(); cycleTimer(); setZoom(2); setZoom(1); flipCamera(); flipCamera(); toggleExposure(); setExposure(-1); toggleExposure(); });
    await page.waitForTimeout(250);
    const s = await page.evaluate(() => ({ screen: state.screen, sim: state.settings.sim, zoom: state.camera.zoom, front: state.camera.front }));
    if (!s.sim || s.screen !== 'camera' || s.zoom !== 1 || s.front !== false) throw new Error('bad state ' + JSON.stringify(s));
  });
  await step('photo shutter saves a preview capture', async () => {
    await page.evaluate(() => shutterPressed());
    await page.waitForTimeout(150);
    const n = await page.evaluate(() => DATA.records.length);
    if (n !== startCount + 1) throw new Error('expected ' + (startCount + 1) + ' records, got ' + n);
    const title = await page.evaluate(() => DATA.records[0].record.title);
    if (!title.includes('photo')) throw new Error('unexpected title ' + title);
  });
  await step('video record start/stop adds a video capture', async () => {
    await page.evaluate(() => { toggleVideo(); shutterPressed(); });
    await page.waitForTimeout(700);
    await page.evaluate(() => shutterPressed());
    await page.waitForTimeout(200);
    const r = await page.evaluate(() => ({ rec: state.camera.recording, video: state.camera.video, rec0: DATA.records[0].record }));
    if (r.rec) throw new Error('still recording');
    if (r.rec0.kind !== 'video' || r.rec0.title.indexOf('video') < 0) throw new Error('video capture not saved');
    await page.evaluate(() => toggleVideo());
  });
  await step('library renders every record and filters/search work', async () => {
    await page.evaluate(() => go('library'));
    await page.waitForTimeout(200);
    const count = await page.evaluate(() => document.querySelectorAll('.capture-card').length);
    const total = await page.evaluate(() => DATA.records.length);
    if (count !== total) throw new Error('cards ' + count + ' vs records ' + total);
    await page.evaluate(() => setFilter('videos'));
    await page.waitForTimeout(100);
    const vids = await page.evaluate(() => document.querySelectorAll('.capture-card').length);
    if (!vids) throw new Error('no video cards');
    await page.evaluate(() => setFilter('all'));
    await page.evaluate(() => setSearch('drive'));
    await page.waitForTimeout(100);
    const found = await page.evaluate(() => document.querySelectorAll('.capture-card').length);
    if (!found) throw new Error('search found nothing');
    await page.evaluate(() => setSearch(''));
  });
  await step('library select mode', async () => {
    await page.evaluate(() => toggleSelecting());
    await page.waitForTimeout(100);
    await page.evaluate(() => toggleSelect(DATA.records[0].record.id));
    await page.waitForTimeout(100);
    const s = await page.evaluate(() => ({ sel: state.selected.size, bar: document.getElementById('selectionBar').classList.contains('show') }));
    if (s.sel !== 1 || !s.bar) throw new Error('select mode failed ' + JSON.stringify(s));
    await page.evaluate(() => { toggleSelecting(); go('library'); });
  });
  await step('detail tabs and raw file modal', async () => {
    await page.evaluate(() => { var b = DATA.records.find(function (x) { return !x.record.simulatedPreview && x.record.hasLocation && x.record.hasSensors; }); openCapture(b.record.id); });
    await page.waitForTimeout(200);
    for (const tab of ['location', 'heading', 'motion', 'files', 'overview']) {
      await page.evaluate((t) => setDetailTab(t), tab);
      await page.waitForTimeout(150);
    }
    await page.evaluate(() => setDetailTab('files'));
    await page.waitForTimeout(150);
    await page.evaluate(() => openRaw(encodeURIComponent('manifest.json')));
    await page.waitForTimeout(150);
    const modalBody = await page.evaluate(() => { var m = document.getElementById('modal'); return m ? m.classList.contains('open') : false; });
    if (!modalBody) throw new Error('raw modal did not open');
    await page.evaluate(() => closeModal());
  });
  await step('settings and simulation lab render', async () => {
    await page.evaluate(() => go('settings'));
    await page.waitForTimeout(150);
    await page.evaluate(() => { setRate(50); setRate(20); openLab(); });
    await page.waitForTimeout(200);
    const ok = await page.evaluate(() => state.screen === 'lab' && !!document.querySelector('.lab-screen'));
    if (!ok) throw new Error('lab did not open');
  });
  await step('export-all toast', async () => {
    await page.evaluate(() => { go('library'); exportAll(); });
    await page.waitForTimeout(1200);
    const toast = await page.evaluate(() => document.getElementById('toast').innerText);
    if (!toast.length) throw new Error('no toast');
  });
  await browser.close();
  for (const [status, name] of results) console.log(status, name);
  console.log('ERRORS', errors.length ? errors.join(' || ') : 'none');
  if (errors.length || results.some(r => r[0] === 'FAIL')) process.exitCode = 1;
})();

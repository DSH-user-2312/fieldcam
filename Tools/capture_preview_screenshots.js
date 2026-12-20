#!/usr/bin/env node
/* Capture browser design-preview screenshots with Playwright driving the installed Edge. */
const path = require('path');
const fs = require('fs');
const { pathToFileURL } = require('url');
const { chromium } = require(path.resolve(__dirname, '..', '.tools', 'preview-node', 'node_modules', 'playwright-core'));

const ROOT = path.resolve(__dirname, '..');
const EDGE = process.env.EDGE_PATH || 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe';
const base = pathToFileURL(path.join(ROOT, 'preview', 'index.html')).href;
const outDir = path.join(ROOT, 'docs', 'screenshots');
fs.mkdirSync(outDir, { recursive: true });

const mobile = { width: 390, height: 844 };
const shots = [
  { name: '00-overview-desktop.png', viewport: { width: 1440, height: 1000 }, isMobile: false, query: '?screen=library&still=1' },
  { name: '01-camera.png', query: '?screen=camera&still=1' },
  { name: '02-camera-video.png', query: '?screen=camera&still=1&video=1' },
  { name: '03-library.png', query: '?screen=library&still=1' },
  { name: '04-detail-overview.png', query: '?screen=detail&still=1&scroll=0' },
  { name: '05-detail-location.png', query: '?screen=detail&still=1', after: async (page) => { await page.evaluate(() => setDetailTab('location')); } },
  { name: '06-detail-heading.png', query: '?screen=detail&still=1', after: async (page) => { await page.evaluate(() => setDetailTab('heading')); } },
  { name: '07-detail-motion.png', query: '?screen=detail&still=1', after: async (page) => { await page.evaluate(() => setDetailTab('motion')); } },
  { name: '08-detail-files.png', query: '?screen=detail&still=1', after: async (page) => { await page.evaluate(() => setDetailTab('files')); } },
  { name: '09-settings-top.png', query: '?screen=settings&still=1' },
  { name: '10-settings-testing.png', query: '?screen=settings&still=1', after: async (page) => { await page.evaluate(() => { var el = document.querySelector('.card.accentline'); var vp = document.getElementById('viewport'); if (el && vp) vp.scrollTop = Math.max(0, el.offsetTop - 58); }); } },
  { name: '11-simulation-lab.png', query: '?screen=lab&still=1' },
  { name: '12-simulation-lab-generated.png', query: '?screen=lab&still=1&generated=1&genkind=video&scenario=drive', after: async (page) => { await page.evaluate(() => { var el = document.querySelector('.lab-success'); var vp = document.getElementById('viewport'); if (el && vp) { var top = el.getBoundingClientRect().top - vp.getBoundingClientRect().top + vp.scrollTop; vp.scrollTop = Math.max(0, top - 140); } }); } },
  { name: '13-detail-video.png', query: '?screen=detail&still=1', after: async (page) => { await page.evaluate(() => { var b = DATA.records.filter(function (x) { return x.record.kind === 'video'; })[0]; if (b) openCapture(b.record.id); }); await page.waitForTimeout(300); await page.evaluate(() => { var el = document.querySelector('.detail-hero'); var vp = document.getElementById('viewport'); if (el && vp) vp.scrollTop = el.offsetTop - 4; }); } }
];

(async () => {
  const browser = await chromium.launch({ executablePath: EDGE, headless: true, args: ['--hide-scrollbars', '--force-color-profile=srgb'] });
  let failures = 0;
  for (const shot of shots) {
    const viewport = shot.viewport || mobile;
    const context = await browser.newContext({
      viewport,
      deviceScaleFactor: 1,
      isMobile: shot.isMobile !== undefined ? shot.isMobile : true,
      hasTouch: shot.isMobile !== undefined ? shot.isMobile : true,
      locale: 'en-US',
      timezoneId: 'UTC',
      colorScheme: 'dark'
    });
    const page = await context.newPage();
    const errors = [];
    page.on('pageerror', (error) => errors.push(error.message));
    try {
      await page.goto(base + shot.query, { waitUntil: 'load' });
      await page.waitForFunction(() => window.__previewReady === true, { timeout: 8000 });
      await page.evaluate(() => (document.fonts ? document.fonts.ready : Promise.resolve()));
      if (shot.after) await shot.after(page);
      await page.waitForTimeout(450);
      const output = path.join(outDir, shot.name);
      await page.screenshot({ path: output, type: 'png' });
      const size = fs.statSync(output).size;
      console.log('wrote', path.relative(ROOT, output), size.toLocaleString(), 'bytes');
      if (errors.length) { failures += 1; console.log('  page errors:', errors.join(' | ')); }
    } catch (error) {
      failures += 1;
      console.log('FAILED', shot.name, String(error.message || error));
    } finally {
      await context.close();
    }
  }
  await browser.close();
  if (failures) process.exitCode = 1;
})();

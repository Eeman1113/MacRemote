// node render.js preview t1,t2,...   -> frames/preview-<t>.png
// node render.js video out.mp4 [fps] [motionBlurSubframes]
const puppeteer = require('puppeteer-core');
const { spawn } = require('child_process');
const path = require('path');
const fs = require('fs');

(async () => {
  const [mode, arg, fpsArg, subArg] = process.argv.slice(2);
  const browser = await puppeteer.launch({
    executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    headless: 'new',
    args: ['--force-device-scale-factor=1', '--hide-scrollbars', '--disable-gpu-vsync', '--font-render-hinting=none'],
  });
  const page = await browser.newPage();
  await page.setViewport({ width: 1080, height: 1920, deviceScaleFactor: 1 });
  await page.goto('file://' + path.join(__dirname, 'reel.html'));
  await page.evaluate(() => window.ready);
  const cdp = await page.target().createCDPSession();
  const shot = async () => {
    const r = await cdp.send('Page.captureScreenshot', { format: 'png', clip: { x: 0, y: 0, width: 1080, height: 1920, scale: 1 }, captureBeyondViewport: false });
    return Buffer.from(r.data, 'base64');
  };
  const at = async (t) => { await page.evaluate((t) => window.render(t), t); await page.evaluate(() => new Promise(r => requestAnimationFrame(() => r()))); return shot(); };

  if (mode === 'preview') {
    fs.mkdirSync(path.join(__dirname, 'frames'), { recursive: true });
    for (const t of arg.split(',').map(Number)) {
      fs.writeFileSync(path.join(__dirname, 'frames', `preview-${t.toFixed(2)}.png`), await at(t));
    }
  } else {
    const fps = Number(fpsArg || 60), sub = Number(subArg || 1);
    const dur = await page.evaluate(() => window.DURATION);
    const n = Math.round(dur * fps);
    // sub > 1: render sub-frames and let ffmpeg average them (motion blur)
    const ff = spawn('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'image2pipe', '-framerate', String(fps * sub), '-i', '-',
      ...(sub > 1 ? ['-vf', `tmix=frames=${sub}:weights='${Array(sub).fill(1).join(' ')}',select='not(mod(n\\,${sub}))',setpts=N/${fps}/TB`] : []),
      '-r', String(fps), '-c:v', 'libx264', '-preset', 'slow', '-crf', '14', '-pix_fmt', 'yuv420p', '-profile:v', 'high', '-movflags', '+faststart', arg]);
    ff.stderr.pipe(process.stderr);
    const t0 = Date.now();
    for (let i = 0; i < n * sub; i++) {
      const buf = await at(i / (fps * sub));
      if (!ff.stdin.write(buf)) await new Promise(r => ff.stdin.once('drain', r));
      if (i % 120 === 0) process.stdout.write(`frame ${i}/${n * sub} ${((Date.now() - t0) / 1000).toFixed(0)}s\n`);
    }
    ff.stdin.end();
    await new Promise(r => ff.on('close', r));
  }
  await browser.close();
})();

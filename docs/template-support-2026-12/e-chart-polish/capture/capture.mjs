// Screenshots the pages render.rb wrote. Usage: node capture.mjs <pages dir> <png dir> <before|after>
// Screen: the Chart.js element, scrolled into view, 1440 wide, deviceScaleFactor 2.
// PDF: the SVG page printed to PDF by Chromium and rasterised with pdftoppm (page 1, A4 landscape).
import { createRequire } from 'node:module';
import { readdirSync, mkdirSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import path from 'node:path';

// `require` so that NODE_PATH finds the preinstalled Playwright (ES imports ignore it).
const { chromium } = createRequire(import.meta.url)('playwright');

const [pages, outDir, phase] = process.argv.slice(2);
mkdirSync(outDir, { recursive: true });
const browser = await chromium.launch();
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 });
const page = await context.newPage();
for (const file of readdirSync(pages).filter((name) => name.endsWith('-screen.html'))) {
  const base = file.replace('-screen.html', '');
  await page.goto('file://' + path.resolve(pages, file));
  await page.waitForTimeout(1500); // fonts and the Chart.js draw
  const card = page.locator('#card');
  await card.scrollIntoViewIfNeeded();
  await card.screenshot({ path: path.join(outDir, `${base}-${phase}-screen.png`) });
  const print = await context.newPage();
  await print.goto('file://' + path.resolve(pages, `${base}-pdf.html`));
  const pdf = path.join(outDir, `${base}-${phase}.pdf`);
  await print.pdf({ path: pdf, landscape: true, format: 'A4', printBackground: true });
  await print.close();
  execFileSync('pdftoppm', ['-png', '-r', '192', '-f', '1', '-l', '1', '-singlefile', pdf,
    path.join(outDir, `${base}-${phase}-pdf-page`)]);
  // Crop the page raster to the chart card so the PDF shot is as tight as the screen one.
  execFileSync('convert', [path.join(outDir, `${base}-${phase}-pdf-page.png`), '-trim', '+repage', '-bordercolor', 'white',
    '-border', '12', path.join(outDir, `${base}-${phase}-pdf.png`)]);
  execFileSync('rm', [pdf, path.join(outDir, `${base}-${phase}-pdf-page.png`)]);
}
await browser.close();

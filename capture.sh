#!/usr/bin/env bash
set -euo pipefail

: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR to the evidence output directory}"
SCRIPT_PATH="$(/usr/bin/time -p readlink -f "${BASH_SOURCE[0]}")"
PROJECT_DIR="${SCRIPT_PATH%/*}"
cd "$PROJECT_DIR"
/usr/bin/time -p mkdir -p "$CAPTURE_DIR"

/usr/bin/time -p node --input-type=module <<'NODE'
import { createRequire } from 'node:module'
import { mkdirSync, realpathSync, readFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

const url = process.env.CAPTURE_URL
const output = resolve(process.env.CAPTURE_DIR)
const project = realpathSync(process.cwd())
if (!url || !process.env.CAPTURE_DIR) throw new Error('CAPTURE_URL and CAPTURE_DIR are required.')
if (output === project || output.startsWith(project + '/')) throw new Error('CAPTURE_DIR must be outside the project source.')
let origin
try { origin = new URL(url).origin } catch { throw new Error('CAPTURE_URL must be an absolute URL.') }
mkdirSync(output, { recursive: true })
const runtime = join(process.env.HOME, '.local/share/omgithub-playwright')
const require = createRequire(join(runtime, 'package.json'))
const { chromium } = require('playwright')
const config = JSON.parse(readFileSync(join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json'), 'utf8'))
if (process.platform === 'linux') process.env.DISPLAY ||= ':' + (await (await import('node:fs/promises')).readFile(join(runtime, 'display'), 'utf8')).trim()
const transient = error => Object.assign(error, { exitCode: 75 })
let browser
let exitCode = 0
try {
  browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 }).catch(transient)
  for (const [name, width, height] of [['desktop', 1280, 800], ['mobile', 390, 844]]) {
    const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 }).catch(transient)
    page.setDefaultTimeout(30000)
    const defects = []
    page.on('pageerror', error => defects.push(`JavaScript error: ${error.message}`))
    page.on('response', response => {
      try { if (response.status() >= 400 && new URL(response.url()).origin === origin) defects.push(`HTTP ${response.status()}: ${response.url()}`) } catch {}
    })
    const response = await page.goto(url, { waitUntil: 'load', timeout: 45000 }).catch(transient)
    if (!response?.ok()) throw Object.assign(new Error(`Preview navigation returned HTTP ${response?.status() ?? 'no response'}`), {
      exitCode: !response || [408, 429, 500, 502, 503, 504].includes(response.status()) ? 75 : 1
    })
    await page.locator('#game').waitFor({ state: 'visible' })
    await page.waitForFunction(() => {
      const canvas = document.querySelector('#game')
      return document.readyState === 'complete' && canvas && canvas.width > 0 && canvas.height > 0 && canvas.getBoundingClientRect().width > 0
    })
    const initial = await page.evaluate(() => {
      const c = document.querySelector('#game'), x = c.getContext('2d')
      const a = x.getImageData(5, 5, 1, 1).data
      const b = x.getImageData(Math.floor(c.width / 2), Math.floor(c.height / 2), 1, 1).data
      return { title: document.title, differs: [...a].some((v, i) => v !== b[i]), stage: document.querySelector('#stageStat')?.textContent }
    })
    if (!initial.title || !initial.differs || !initial.stage?.includes('/ 30')) throw new Error(`Rendered game check failed on ${name}: ${JSON.stringify(initial)}`)
    const start = page.locator('#startBtn')
    await start.click()
    await page.waitForFunction(() => document.querySelector('#waveStatus')?.textContent === 'INCOMING')
    await page.waitForTimeout(1100)
    await page.screenshot({ path: join(output, `final-${name}.png`), fullPage: false, timeout: 30000 }).catch(error => {
      if (error.name === 'TimeoutError' || !browser.isConnected()) throw transient(error)
      throw error
    })
    if (defects.length) throw new Error(`${name} rendering defects: ${defects.join('; ')}`)
    console.log(`Captured ${name} (${width}x${height}) at ${url}`)
    await page.close()
  }
} catch (error) {
  console.error(error)
  exitCode = error.exitCode || 1
} finally {
  if (browser) await browser.close().catch(error => { console.error(error); exitCode ||= 75 })
}
process.exitCode = exitCode
NODE

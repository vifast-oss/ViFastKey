// E2E chọn vùng chọn trong playground (Shift+mũi tên, bôi chuột).
// Chạy: cd web/test && npm install && npm test
// (nếu chưa cài playwright ở đây, script dùng bản trong chrome-extension/test)
const http = require("http");
const path = require("path");
const net = require("net");
const { spawn } = require("child_process");

const WEB_ROOT = path.resolve(__dirname, "..");

function loadPlaywright() {
  const candidates = [
    "playwright",
    path.resolve(WEB_ROOT, "../chrome-extension/test/node_modules/playwright"),
  ];
  for (const candidate of candidates) {
    try {
      return require(candidate);
    } catch {
      // thử ứng viên kế tiếp
    }
  }
  throw new Error("Thiếu playwright: chạy `cd web/test && npm install` trước.");
}

function freePort() {
  return new Promise((resolve, reject) => {
    const server = net.createServer();
    server.once("error", reject);
    server.listen(0, "127.0.0.1", () => {
      const { port } = server.address();
      server.close(() => resolve(port));
    });
  });
}

function waitForServer(url, timeoutMs = 15000) {
  const deadline = Date.now() + timeoutMs;
  return new Promise((resolve, reject) => {
    const tick = () => {
      const req = http.get(url, (res) => {
        res.resume();
        resolve();
      });
      req.on("error", () => {
        if (Date.now() > deadline) reject(new Error(`Không mở được ${url}`));
        else setTimeout(tick, 150);
      });
    };
    tick();
  });
}

async function main() {
  const { chromium } = loadPlaywright();
  const port = await freePort();
  const url = `http://127.0.0.1:${port}/`;
  const server = spawn("python3", ["-m", "http.server", String(port), "--directory", WEB_ROOT], {
    stdio: "ignore",
  });

  const results = [];
  const check = (name, got, want) => {
    results.push({ name, ok: JSON.stringify(got) === JSON.stringify(want), got, want });
  };
  const selection = (page) => page.evaluate(() => [pad.selectionStart, pad.selectionEnd]);
  const value = (page) => page.inputValue("#pad");

  let browser;
  try {
    await waitForServer(url);
    browser = await chromium.launch({ headless: true });
    const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
    await page.goto(url, { waitUntil: "networkidle" });
    await page.waitForFunction(() => document.querySelector("[data-output-mode].active"));

    for (const mode of ["preedit", "replace"]) {
      await page.click(`[data-output-mode="${mode}"]`);
      await page.click("#clear-pad");
      await page.click("#pad");

      // 1. Gõ một câu rồi quét khối ngược bằng Shift+ArrowLeft.
      await page.keyboard.type("Tieengs Vieejt", { delay: 12 });
      await page.waitForTimeout(120);
      check(`${mode}: gõ xong`, [await value(page), await selection(page)], ["Tiếng Việt", [10, 10]]);

      await page.keyboard.down("Shift");
      for (let i = 0; i < 4; i++) await page.keyboard.press("ArrowLeft");
      await page.keyboard.up("Shift");
      await page.waitForTimeout(120);
      check(`${mode}: Shift+Left x4 giữ vùng chọn`, [await value(page), await selection(page)], ["Tiếng Việt", [6, 10]]);

      // 2. Shift+ArrowRight phải thu hẹp được vùng chọn (giữ hướng caret).
      await page.keyboard.down("Shift");
      for (let i = 0; i < 2; i++) await page.keyboard.press("ArrowRight");
      await page.keyboard.up("Shift");
      await page.waitForTimeout(120);
      check(`${mode}: Shift+Right x2 thu hẹp`, [await value(page), await selection(page)], ["Tiếng Việt", [8, 10]]);

      // 3. Gõ đè lên vùng chọn.
      await page.keyboard.type("a");
      await page.waitForTimeout(150);
      check(`${mode}: gõ đè vùng chọn`, [await value(page), await selection(page)], ["Tiếng Via", [9, 9]]);

      // 4. Shift+Home chọn từ đầu dòng, rồi Backspace xoá vùng chọn.
      await page.keyboard.down("Shift");
      await page.keyboard.press("Home");
      await page.keyboard.up("Shift");
      await page.waitForTimeout(120);
      check(`${mode}: Shift+Home`, await selection(page), [0, 9]);
      await page.keyboard.press("Backspace");
      await page.waitForTimeout(120);
      check(`${mode}: Backspace xoá vùng chọn`, [await value(page), await selection(page)], ["", [0, 0]]);

      // 5. Bôi chuột vẫn giữ được vùng chọn sau mouseup/click.
      await page.keyboard.type("Tieengs Vieejt", { delay: 12 });
      await page.waitForTimeout(150);
      const box = await page.locator("#pad").boundingBox();
      await page.mouse.move(box.x + 100, box.y + 25);
      await page.mouse.down();
      await page.mouse.move(box.x + 15, box.y + 25, { steps: 8 });
      await page.mouse.up();
      await page.waitForTimeout(150);
      const mouse = await selection(page);
      check(`${mode}: bôi chuột giữ vùng chọn`, [mouse[0] < mouse[1], await value(page)], [true, "Tiếng Việt"]);

      // 6. Mũi tên thường vẫn di chuyển caret và gõ đúng chỗ.
      await page.evaluate(() => pad.setSelectionRange(3, 3));
      await page.keyboard.press("ArrowRight");
      await page.waitForTimeout(120);
      check(`${mode}: ArrowRight`, await selection(page), [4, 4]);
      await page.keyboard.type("x");
      await page.waitForTimeout(150);
      check(`${mode}: gõ tại caret`, [await value(page), await selection(page)], ["Tiếnxg Việt", [5, 5]]);
    }
  } finally {
    if (browser) await browser.close();
    server.kill();
  }

  for (const result of results) {
    console.log(
      `${result.ok ? "PASS" : "FAIL"}  ${result.name}` +
        (result.ok ? "" : `  got=${JSON.stringify(result.got)} want=${JSON.stringify(result.want)}`),
    );
  }
  const failed = results.filter((result) => !result.ok);
  console.log(`\n${results.length - failed.length}/${results.length} PASS`);
  if (failed.length) process.exit(1);
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});

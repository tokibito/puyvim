// The page with puyvim in it, in Chromium: node tests/web.cjs [FOLDER FOR SCREENSHOTS]
//
// Needs Playwright and, before, packages/web/build.sh. What the editor does is tested in packages/core; here it is about the page.

const { readFile } = require("node:fs/promises");
const http = require("node:http");
const path = require("node:path");
const { chromium, devices } = require("playwright");

const root = path.join(__dirname, "..", "dist", "site");
const shots = process.argv[2];
const types = { ".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml", ".wasm": "application/wasm" };

// Under a folder, as GitHub Pages has it
const server = http.createServer(async (request, response) => {
  const name = new URL(request.url, "http://x").pathname.replace(/^\/puyvim\//, "") || "index.html";
  try {
    const body = await readFile(path.join(root, path.basename(name)));
    response.writeHead(200, { "content-type": types[path.extname(name)] ?? "application/octet-stream" }).end(body);
  } catch {
    response.writeHead(404).end();
  }
});

const screen = (page) => page.evaluate(() => [...document.querySelectorAll(".xterm-rows > div")].map((row) => row.textContent.replaceAll("\u00a0", " ").trimEnd()).join("\n"));

async function sees(page, text, wanted = true) {
  const end = Date.now() + 8000;
  while ((await screen(page)).includes(text) !== wanted) {
    if (Date.now() > end) throw new Error(`${wanted ? "no" : "still"} ${JSON.stringify(text)} on the screen:\n${await screen(page)}\n${await page.locator("#cover").innerText()}`);
    await page.waitForTimeout(30);
  }
}

async function shoot(page, name) {
  if (shots) await page.screenshot({ path: path.join(shots, `${name}.png`) });
}

const fits = (page) => page.evaluate(() => {
  const box = document.querySelector(".xterm-screen").getBoundingClientRect();
  const main = document.querySelector("main").getBoundingClientRect();
  return document.documentElement.scrollWidth <= innerWidth && box.right <= main.right && box.bottom <= main.bottom && box.width > main.width - 40;
});

function check(condition, what) {
  if (!condition) throw new Error(what);
}

const tests = {
  async desktop_edits_and_saves(open) {
    const page = await open({ viewport: { width: 1100, height: 720 } });
    await sees(page, "Welcome to puyvim");
    await shoot(page, "desktop");
    check(await fits(page), "the terminal does not fit");
    check(await page.locator("#keys").isHidden(), "the key bar is there");
    await page.keyboard.type("Onew line");
    await page.keyboard.press("Escape");
    await page.keyboard.type(":w\r");
    await sees(page, "written");
    await page.keyboard.type(":vs hello.pas\r");
    await sees(page, "program Hello");
    await shoot(page, "desktop-split");
    await page.setViewportSize({ width: 700, height: 500 });
    await page.waitForTimeout(600);
    check(await fits(page), "the terminal does not follow the window");
    await page.keyboard.type(":qa\r");
    await sees(page, "puyvim has ended");
    await page.keyboard.press("Enter");
    await sees(page, "new line");
  },

  async other_programs_are_refused(open) {
    const page = await open();
    await sees(page, "Welcome");
    for (const command of [":!ls", ":%!sort", ":r !date"]) {
      await page.keyboard.type(`${command}\r`);
      await sees(page, "no other programs");
      await page.keyboard.type(":echo\r");
      await sees(page, "no other programs", false);
    }
    await page.keyboard.press("Control+z");
    await sees(page, "no shell");
    await sees(page, "Welcome");
  },

  async clipboard(open) {
    const page = await open({ permissions: ["clipboard-read", "clipboard-write"] });
    await sees(page, "Welcome");
    await page.keyboard.type('"+yy');
    await page.waitForFunction(async () => (await navigator.clipboard.readText()) === "# Welcome to puyvim\n");
    await page.evaluate(() => navigator.clipboard.writeText("外からのtext\n"));
    await page.keyboard.type('"+P');
    await sees(page, "外からのtext");
  },

  async clipboard_refused(open) {
    const page = await open({ permissions: [] });
    await sees(page, "Welcome");
    await page.evaluate(() => { navigator.clipboard.readText = () => Promise.reject(new Error("no")); });
    await page.keyboard.type('yy"+pOstill works');
    await sees(page, "still works");
  },

  async sticky_ctrl(open) {
    const page = await open();
    await sees(page, "Welcome");
    await page.locator("#show-keys").click();
    await page.keyboard.type(":vs\r");
    await page.locator("#ctrl").click();
    await page.keyboard.type("wwihere");
    await sees(page, "-- INSERT --");
    check((await page.locator("#ctrl").getAttribute("aria-pressed")) === "false", "Ctrl stays");
    await sees(page, "here# Welcome");
  },

  async phone_types(open) {
    const page = await open(devices["Pixel 7"]);
    await sees(page, "Welcome");
    check(await fits(page), "the terminal does not fit");
    await shoot(page, "phone");
    const keys = page.locator("#keys");
    check(await keys.isVisible(), "no key bar");
    await page.locator("#touch").tap({ position: { x: 20, y: 12 } });
    check(await page.evaluate(() => document.activeElement.id === "typing"), "no keyboard after a tap");

    // As Gboard does: a word grows, and each letter has to count at once
    const cdp = await page.context().newCDPSession(page);
    const compose = (text) => cdp.send("Input.imeSetComposition", { text, selectionStart: text.length, selectionEnd: text.length });
    await compose("O");
    await sees(page, "-- INSERT --");
    await compose("Oz");
    await compose("Ozi");
    await compose("Ozig");
    await sees(page, "zig");
    await cdp.send("Input.insertText", { text: "Ozig" });
    // Japanese counts when it is chosen
    await compose("に");
    await compose("にほん");
    await page.waitForTimeout(200);
    await sees(page, "にほん", false);
    await cdp.send("Input.insertText", { text: "日本" });
    await sees(page, "zig日本");
    await page.keyboard.press("Backspace");
    await sees(page, "日本", false);
    // As Android does it, without a key
    await page.evaluate(() => document.execCommand("delete"));
    await sees(page, "zig日", false);
    await page.keyboard.press("Enter");
    await cdp.send("Input.insertText", { text: "next" });
    await sees(page, "next");

    await page.locator("#keys button", { hasText: "Esc" }).tap();
    await sees(page, "-- INSERT --", false);
    check(await page.evaluate(() => document.activeElement.id === "typing"), "the key bar closes the keyboard");
    await cdp.send("Input.insertText", { text: "u" });
    await sees(page, "zig", false);
    await shoot(page, "phone-typing");
  },

  async phone_fingers(open) {
    const page = await open({ ...devices["iPhone 13"], defaultBrowserType: undefined });
    await sees(page, "Welcome");
    check(await fits(page), "the terminal does not fit");
    const cdp = await page.context().newCDPSession(page);
    const touch = (type, y) => cdp.send("Input.dispatchTouchEvent", { type, touchPoints: type === "touchEnd" ? [] : [{ x: 150, y }] });
    await touch("touchStart", 400);
    for (let y = 390; y >= 150; y -= 20) await touch("touchMove", y);
    await touch("touchEnd");
    await sees(page, "Welcome to puyvim", false);
    check(await page.evaluate(() => document.activeElement.id !== "typing"), "a swipe opens the keyboard");
    await touch("touchStart", 150);
    for (let y = 160; y <= 420; y += 20) await touch("touchMove", y);
    await touch("touchEnd");
    await sees(page, "Welcome to puyvim");
    // The cursor goes where the finger is: in the middle of the third line
    const row = await page.locator(".xterm-rows > div").nth(2).boundingBox();
    await page.touchscreen.tap(row.x + 1, row.y + row.height / 2);
    await page.locator("#keys button", { hasText: ":" }).tap();
    await page.keyboard.type("d");
    await page.keyboard.press("Enter");
    await sees(page, "A Vim-compatible editor", false);
  },

  async small_screens(open) {
    for (const viewport of [{ width: 320, height: 568 }, { width: 740, height: 340 }]) {
      const page = await open({ viewport, hasTouch: true, isMobile: true });
      await sees(page, "Welcome");
      check(await fits(page), `does not fit into ${viewport.width}x${viewport.height}`);
      await page.locator("#show-help").tap();
      check(await page.locator("#help .main").isVisible(), "no help");
      await shoot(page, `help-${viewport.width}`);
      await page.locator("#help .main").tap();
      await shoot(page, `small-${viewport.width}`);
    }
  },
};

(async () => {
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const browser = await chromium.launch();
  const results = await Promise.all(Object.entries(tests).map(async ([name, test]) => {
    const contexts = [];
    const problems = [];
    const open = async (options = {}) => {
      const context = await browser.newContext(options);
      contexts.push(context);
      const page = await context.newPage();
      page.on("pageerror", (error) => problems.push(error.message));
      page.on("response", (response) => { if (response.status() >= 400) problems.push(response.url()); });
      await page.goto(`http://127.0.0.1:${server.address().port}/puyvim/`);
      return page;
    };
    try {
      await test(open);
      check(problems.length === 0, problems.join("\n"));
      console.log("ok    ", name);
      return true;
    } catch (error) {
      console.log("FAILED", name, "\n", error.message, problems.join("\n"));
      return false;
    } finally {
      for (const context of contexts) await context.close();
    }
  }));
  await browser.close();
  server.close();
  process.exitCode = results.every(Boolean) ? 0 : 1;
})();

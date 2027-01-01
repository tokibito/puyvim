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
    const body = await readFile(path.join(root, path.normalize(name)));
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

// Not with waitForFunction, which takes the promise of readText for a yes
async function holds(page, text) {
  const end = Date.now() + 5000;
  let found;
  while ((found = await page.evaluate(() => navigator.clipboard.readText())) !== text) {
    if (Date.now() > end) throw new Error(`the clipboard has ${JSON.stringify(found)} and not ${JSON.stringify(text)}`);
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
    // As another program does it, in another window
    const change = (text) => page.evaluate(async (content) => {
      await navigator.clipboard.writeText(content);
      dispatchEvent(new Event("blur"));
    }, text);
    await sees(page, "Welcome");
    await change("before");
    await page.keyboard.type("yy");
    await holds(page, "# Welcome to puyvim\n");
    await change("外からのtext\n");
    await page.keyboard.type("P");
    await sees(page, "外からのtext");
    await page.keyboard.type('j"+yy');
    await holds(page, "# Welcome to puyvim\n");
    await change("again\n");
    await page.keyboard.type('"+P');
    await sees(page, "again");
    await page.keyboard.type(":set clipboard=\ryy");
    await page.waitForTimeout(400);
    await holds(page, "again\n");
  },

  async clipboard_buttons(open) {
    const page = await open({ permissions: ["clipboard-read", "clipboard-write"] });
    await sees(page, "Welcome");
    await page.evaluate(() => navigator.clipboard.writeText("before"));
    await page.locator("#show-keys").click();
    await page.locator("#copy").click();
    await holds(page, "# Welcome to puyvim\n");
    await page.keyboard.type("wve");
    await sees(page, "-- VISUAL --");
    await page.locator("#copy").click();
    await holds(page, "Welcome");
    await page.keyboard.press("Escape");
    await page.keyboard.type("O");
    await page.locator("#paste").click();
    await sees(page, "Welcome\n# Welcome");
    await page.keyboard.type("!");
    await sees(page, "Welcome!");
  },

  async clipboard_refused(open) {
    const page = await open({ permissions: [] });
    await sees(page, "Welcome");
    await page.evaluate(() => {
      window.reads = 0;
      window.written = [];
      navigator.clipboard.readText = () => { window.reads++; return Promise.reject(new Error("no")); };
      // As a browser that takes a text only while a key is pressed
      navigator.clipboard.writeText = (text) => {
        if (window.event?.type !== "keydown") return Promise.reject(new Error("no"));
        window.written.push(text);
        return Promise.resolve();
      };
    });
    await page.keyboard.type("yy");
    await page.waitForTimeout(400);
    check((await page.evaluate(() => window.written.length)) === 0, "written without a key");
    await page.keyboard.type("j");
    check((await page.evaluate(() => window.written[0])) === "# Welcome to puyvim\n", "not written with the next key");
    await page.keyboard.type("p");
    check((await page.evaluate(() => window.reads)) === 0, "reads its own text");
    await page.evaluate(() => dispatchEvent(new Event("blur")));
    await page.keyboard.type("ppOstill works");
    await sees(page, "still works");
    check((await page.evaluate(() => window.reads)) === 1, "asks again and again");
    check((await screen(page)).split("# Welcome to puyvim").length === 5, "p does not put the last text");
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
    // The letter before it was sent at once, and is taken back
    await compose("n");
    await sees(page, "zign");
    await compose("に");
    await sees(page, "zign", false);
    await compose("にほん");
    await page.waitForTimeout(200);
    await sees(page, "にほん", false);
    const composing = page.locator("#composing");
    check((await composing.innerText()) === "にほん", "what is composed is not shown");
    const at = await composing.boundingBox();
    const cursor = await page.locator(".xterm-cursor").boundingBox();
    check(Math.abs(at.x - cursor.x) < 2 && Math.abs(at.y - cursor.y) < 3, `composed at ${at.x},${at.y} and not at ${cursor.x},${cursor.y}`);
    await shoot(page, "phone-composing");
    await compose("長い文を変換するときも画面の中に収まるように表示する".repeat(3));
    const long = await composing.boundingBox();
    check(long.x >= 0 && long.x + long.width <= page.viewportSize().width, "a long one leaves the screen");
    await compose("");
    check(await composing.isHidden(), "still shown after it was given up");
    await compose("にほん");
    await cdp.send("Input.insertText", { text: "日本" });
    await sees(page, "zig日本");
    check(await composing.isHidden(), "still shown after it was chosen");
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

  // The Japanese keyboard of Gboard composes English letters, too, and its first Enter only ends that
  async phone_enter_after_a_command(open) {
    const page = await open(devices["Pixel 7"]);
    await sees(page, "Welcome");
    await page.locator("#touch").tap({ position: { x: 20, y: 12 } });
    await page.evaluate(() => {
      window.composes = false;
      const typing = document.getElementById("typing");
      // After the page, which may have broken it off by another value; no `compositionend` tells that
      typing.addEventListener("input", (event) => { window.composes = event.isComposing && typing.value.endsWith(event.data); });
      typing.addEventListener("compositionend", () => { window.composes = false; });
    });
    const cdp = await page.context().newCDPSession(page);
    const compose = (text) => cdp.send("Input.imeSetComposition", { text, selectionStart: text.length, selectionEnd: text.length });
    const enter = async (text) => {
      if (await page.evaluate(() => window.composes)) await cdp.send("Input.insertText", { text });
      else await page.keyboard.press("Enter");
    };
    await compose("A");
    await sees(page, "-- INSERT --");
    await enter("A");
    await sees(page, "puyvim\n\n\nA Vim");
    // Where text is typed, the letters go on to become Japanese
    await compose("k");
    await compose("か");
    check((await page.locator("#composing").innerText()) === "か", "the composition was broken off");
    await cdp.send("Input.insertText", { text: "蚊" });
    await sees(page, "蚊");
    await sees(page, "k蚊", false);
    // The same after an operator, and not where a pattern is typed
    await page.locator("#keys button", { hasText: "Esc" }).tap();
    await sees(page, "-- INSERT --", false);
    await compose("c");
    await compose("c");
    await sees(page, "-- INSERT --");
    await enter("c");
    await sees(page, "蚊", false);
    await page.locator("#keys button", { hasText: "Esc" }).tap();
    await sees(page, "-- INSERT --", false);
    await page.locator("#keys button", { hasText: "/" }).tap();
    await page.waitForTimeout(200);
    await compose("k");
    await compose("か");
    check((await page.locator("#composing").innerText()) === "か", "the composition of a pattern was broken off");
    await cdp.send("Input.insertText", { text: "互換" });
    await sees(page, "/互換");
  },

  // A click that nobody asks for must not be left for the next one
  async phone_taps_in_every_mode(open) {
    const page = await open({ ...devices["iPhone 13"], defaultBrowserType: undefined });
    await sees(page, "Welcome");
    const tap = async (row, column) => {
      const screen = await page.locator(".xterm-screen").boundingBox();
      const height = (await page.locator(".xterm-rows > div").first().boundingBox()).height;
      const width = (await page.locator(".xterm-cursor").boundingBox()).width;
      await page.touchscreen.tap(screen.x + (column + 0.5) * width, screen.y + (row + 0.5) * height);
    };
    const button = (text) => page.locator("#keys button", { hasText: text }).tap();
    await tap(0, 2);
    await page.keyboard.type("i");
    await sees(page, "-- INSERT --");
    await tap(2, 2);
    await page.keyboard.type("1");
    await sees(page, "A 1Vim-compatible");
    await button("Esc");
    await sees(page, "-- INSERT --", false);
    await button(":");
    await tap(4, 0);
    await button("Esc");
    await tap(0, 2);
    await page.keyboard.type("i2");
    await sees(page, "# 2Welcome");
  },

  // Chromium made to look like iOS, whose keyboard does not notice that the text area has changed and ends with what it has
  async ios_enter_after_a_command(open) {
    const page = await open(devices["Pixel 7"], () => {
      const supports = CSS.supports.bind(CSS);
      CSS.supports = (...args) => args[0] === "-webkit-touch-callout" || supports(...args);
    });
    await sees(page, "Welcome");
    await page.locator("#touch").tap({ position: { x: 20, y: 12 } });
    const cdp = await page.context().newCDPSession(page);
    const compose = (text) => cdp.send("Input.imeSetComposition", { text, selectionStart: text.length, selectionEnd: text.length });
    // As Safari: the composition is deleted, and then comes what was chosen
    const finish = (text) => page.evaluate((chosen) => {
      const typing = document.getElementById("typing");
      const change = (value, inputType) => {
        typing.value = value;
        // Chromium does not take the names that only Safari has
        typing.dispatchEvent(Object.defineProperty(new InputEvent("input"), "inputType", { value: inputType }));
      };
      const before = typing.value.replace(/[^\u00a0]+$/, "");
      change(before, "deleteByComposition");
      change(before + chosen, "insertFromComposition");
      typing.dispatchEvent(new CompositionEvent("compositionend", { data: chosen }));
    }, text);
    await compose("A");
    await sees(page, "-- INSERT --");
    await finish("A");
    await sees(page, "puyvim\n\n\nA Vim");
    await page.keyboard.type("new");
    await sees(page, "puyvim\nnew\n");
    await page.locator("#keys button", { hasText: "Esc" }).tap();
    await sees(page, "-- INSERT --", false);
    // The letters behind the command belong to the same composition. Enter only ends that, as everywhere on iOS
    await compose("A");
    await sees(page, "-- INSERT --");
    await compose("Ab");
    await compose("Abc");
    await sees(page, "newbc");
    await finish("Abc");
    await page.waitForTimeout(200);
    await sees(page, "puyvim\nnewbc\n\nA Vim");
    // A space ends it, too
    await page.locator("#keys button", { hasText: "Esc" }).tap();
    await sees(page, "-- INSERT --", false);
    await compose("A");
    await sees(page, "-- INSERT --");
    await finish("A");
    await cdp.send("Input.insertText", { text: " " });
    await page.keyboard.type("d");
    await sees(page, "newbc d\n\nA Vim");
  },

  // Some keyboards tell the text area nothing until the end
  async phone_composes_without_input(open) {
    const page = await open(devices["Pixel 7"]);
    await sees(page, "Welcome");
    await page.locator("#touch").tap({ position: { x: 20, y: 12 } });
    await page.keyboard.type("O");
    await sees(page, "-- INSERT --");
    const tell = (type, data) => page.evaluate(([name, text]) => {
      const typing = document.getElementById("typing");
      if (name === "compositionend") typing.value += text;
      typing.dispatchEvent(new CompositionEvent(name, { data: text }));
    }, [type, data]);
    await tell("compositionstart", "");
    await tell("compositionupdate", "にほん");
    check((await page.locator("#composing").innerText()) === "にほん", "what is composed is not shown");
    await tell("compositionend", "日本");
    await sees(page, "日本");
    check(await page.locator("#composing").isHidden(), "still shown after it was chosen");
  },

  // A reload asks only for index.html again, so the rest needs new names
  async versions_do_not_mix(open) {
    const page = await open();
    await sees(page, "Welcome");
    const names = await page.evaluate(() => performance.getEntriesByType("resource").map((entry) => new URL(entry.name).pathname));
    check(names.some((name) => name.endsWith("/touch.js")), "no scripts");
    for (const name of names.filter((each) => /\.(js|mjs|css|wasm|puyc)$/.test(each))) {
      check(/^\/puyvim\/[0-9a-f]{12}\//.test(name), `${name} has the same name in each version`);
    }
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
  const run = async ([name, test]) => {
    const contexts = [];
    const problems = [];
    const open = async (options = {}, prepare = undefined) => {
      const context = await browser.newContext(options);
      contexts.push(context);
      const page = await context.newPage();
      if (prepare) await page.addInitScript(prepare);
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
  };
  // All pages share the clipboard, and others copy to it, too
  const entries = Object.entries(tests);
  const results = await Promise.all(entries.filter(([name]) => !name.startsWith("clipboard")).map(run));
  for (const entry of entries.filter(([name]) => name.startsWith("clipboard"))) results.push(await run(entry));
  await browser.close();
  server.close();
  process.exitCode = results.every(Boolean) ? 0 : 1;
})();

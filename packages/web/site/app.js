// The page of puyvim: a terminal (xterm.js) around the program that Puy has compiled for the browser

import { Terminal } from "./xterm.mjs";
import { FitAddon } from "./addon-fit.mjs";
import { start } from "./puy.js";
import { watchTouch } from "./touch.js";

const $ = (id) => document.getElementById(id);
const coarse = matchMedia("(pointer: coarse)");

// Private windows may have no storage
const stored = (name) => { try { return localStorage.getItem(name); } catch { return null; } };
const store = (name, value) => { try { localStorage.setItem(name, value); } catch { /* only for this time */ } };

const term = new Terminal({
  fontFamily: 'ui-monospace, "SF Mono", Menlo, Consolas, "DejaVu Sans Mono", "Noto Sans Mono", monospace',
  fontSize: Number(stored("puyvim-font-size")) || (coarse.matches ? 13 : 15),
  scrollback: 0,
  cursorInactiveStyle: "block",
  macOptionIsMeta: true,
  theme: { background: "#1b1f27", foreground: "#d8dce4", cursor: "#d8dce4", cursorAccent: "#1b1f27" },
});
const fit = new FitAddon();
term.loadAddon(fit);
term.open($("terminal"));
fit.fit();

let toastTimer;
function toast(text) {
  $("toast").textContent = text;
  $("toast").hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { $("toast").hidden = true; }, 3000);
}

function cover(text) {
  $("cover-text").textContent = text;
  $("reload").hidden = false;
  $("cover").hidden = false;
}

// ---- The program ----

let hasTyped = false;
let hasEnded = false;
let errors = "";

const run = start({
  args: [],
  env: { COLUMNS: String(term.cols), LINES: String(term.rows) },
  stdin: { pipe: true },
  process: null,
  wasm: new URL("puyvim-web.wasm", import.meta.url),
  payload: new URL("puyvim-web.puyc", import.meta.url),
  onStdout(text) {
    term.write(text);
    $("cover").hidden = true;
  },
  onStderr(text) {
    errors += text;
  },
});
run.then(
  () => { hasEnded = true; cover(errors || "puyvim has ended."); },
  (e) => { hasEnded = true; cover(errors || `puyvim cannot start: ${e.message ?? e}`); },
);

const ignore = () => {};

// Everything typed goes through here, as the Ctrl of the key bar counts for the next key
function send(data) {
  if (hasEnded) return;
  hasTyped = true;
  const ctrl = $("ctrl");
  if (ctrl.getAttribute("aria-pressed") === "true") {
    ctrl.setAttribute("aria-pressed", "false");
    if (/^[@-_a-z ]/.test(data)) {
      data = String.fromCharCode(data.charCodeAt(0) & 0x1f) + data.slice(1);
    }
  }
  run.stdin.write(data).catch(ignore);
}

term.onData(send);
term.onResize(({ cols, rows }) => run.call("resize", cols, rows).catch(ignore));
new ResizeObserver(() => fit.fit()).observe($("terminal"));

addEventListener("beforeunload", (event) => {
  if (hasTyped && !hasEnded) event.preventDefault();
});

// ---- The clipboard ----

term.parser.registerOscHandler(52, (data) => {
  const content = data.slice(data.indexOf(";") + 1);
  if (content === "?") {
    const reading = navigator.clipboard?.readText?.() ?? Promise.reject();
    reading
      .catch(() => { toast("The browser does not let puyvim read the clipboard"); return ""; })
      .then((text) => run.call("clipboard", text))
      .catch(ignore);
  } else {
    const text = new TextDecoder().decode(Uint8Array.from(atob(content), (c) => c.charCodeAt(0)));
    const writing = navigator.clipboard?.writeText?.(text) ?? Promise.reject();
    writing.then(
      () => toast("Copied to the clipboard"),
      () => toast("The browser does not let puyvim write to the clipboard"),
    );
  }
  return true;
});

// ---- The buttons ----

const touch = watchTouch({ term, send, area: $("touch"), typing: $("typing") });
const focus = () => (touch.isOn ? touch.focus() : term.focus());

function useTouch() {
  touch.turn(coarse.matches);
  showKeys(coarse.matches || stored("puyvim-keys") === "1");
}

function showKeys(on) {
  $("keys").hidden = !on;
  $("show-keys").setAttribute("aria-pressed", String(on));
}

// A button that took the focus would close the keyboard of the phone
for (const button of document.querySelectorAll("header button, footer button")) {
  button.addEventListener("mousedown", (event) => event.preventDefault());
}

for (const button of document.querySelectorAll("[data-send], [data-key]")) {
  const press = () => send(button.dataset.send ?? `\x1b[${button.dataset.key}`);
  let timer;
  const stop = () => { clearTimeout(timer); clearInterval(timer); };
  button.addEventListener("pointerdown", (event) => {
    if (event.button !== 0) return;
    press();
    if ("repeat" in button.dataset) {
      stop();
      timer = setTimeout(() => { timer = setInterval(press, 60); }, 400);
    }
  });
  for (const name of ["pointerup", "pointercancel", "pointerleave"]) button.addEventListener(name, stop);
  button.addEventListener("contextmenu", (event) => event.preventDefault());
  // Only from a keyboard or a screen reader: a pointer has pressed it already
  button.addEventListener("click", (event) => { if (event.detail === 0) press(); });
}

$("ctrl").addEventListener("click", () => {
  const ctrl = $("ctrl");
  ctrl.setAttribute("aria-pressed", String(ctrl.getAttribute("aria-pressed") !== "true"));
});

$("paste").addEventListener("click", async () => {
  try {
    term.paste(await navigator.clipboard.readText());
  } catch {
    toast("The browser does not let puyvim read the clipboard");
  }
});

$("keyboard").addEventListener("click", () => (touch.isOn ? touch.toggle() : term.focus()));
$("show-keys").addEventListener("click", () => {
  const on = $("keys").hidden;
  showKeys(on);
  store("puyvim-keys", on ? "1" : "0");
});

function changeFont(by) {
  term.options.fontSize = Math.min(28, Math.max(9, term.options.fontSize + by));
  store("puyvim-font-size", term.options.fontSize);
  fit.fit();
}
$("smaller").addEventListener("click", () => changeFont(-1));
$("larger").addEventListener("click", () => changeFont(1));

$("show-help").addEventListener("click", () => $("help").showModal());
$("help").addEventListener("close", () => { if (!touch.isOn) term.focus(); });
$("reload").addEventListener("click", () => location.reload());

// Only where the page can have Esc: elsewhere Esc would leave the full screen
if (!coarse.matches && navigator.keyboard?.lock && document.fullscreenEnabled) {
  $("full-screen").hidden = false;
  $("full-screen").addEventListener("click", async () => {
    if (document.fullscreenElement) {
      await document.exitFullscreen();
    } else {
      await document.documentElement.requestFullscreen();
      await navigator.keyboard.lock(["Escape", "KeyW", "KeyN", "KeyT"]).catch(ignore);
      toast("Hold Esc to leave the full screen");
    }
    focus();
  });
}

// ---- The size ----

function followViewport() {
  const view = visualViewport;
  if (!view || view.scale > 1.01) return;
  document.documentElement.style.setProperty("--height", `${view.height}px`);
  // iOS moves the page up for the keyboard
  scrollTo(0, 0);
}
visualViewport?.addEventListener("resize", followViewport);
visualViewport?.addEventListener("scroll", followViewport);
followViewport();

coarse.addEventListener("change", useTouch);
useTouch();
if (!touch.isOn) term.focus();

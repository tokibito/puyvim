// Touch: fingers as a mouse, and the keyboards of phones.
//
// Those keyboards tell no keys. They change a text, often a whole word at once, and may take letters back. xterm.js waits for the end
// of the word, but in normal mode each letter is a command. So the changes of a text area are followed here.

// Something for Backspace to delete, which would not be told otherwise
const Filler = "\u00a0".repeat(8);

// Safari on iOS, and the other browsers there, which are all WebKit
const isIOS = CSS.supports("-webkit-touch-callout", "none");

const Keys = {
  Enter: "\r", Escape: "\x1b", Tab: "\t", Backspace: "\x7f", Delete: "\x1b[3~",
  ArrowUp: "\x1b[A", ArrowDown: "\x1b[B", ArrowRight: "\x1b[C", ArrowLeft: "\x1b[D",
  Home: "\x1b[H", End: "\x1b[F", PageUp: "\x1b[5~", PageDown: "\x1b[6~", F4: "\x1bOS",
};

export function watchTouch({ term, send, area, typing, composing }) {
  let isOn = false;
  let seen = Filler;
  let isComposing = false;
  let takesText = false;
  // How much of `seen` were commands, while a composition goes on
  let spent = 0;
  let enterTimer;
  term.parser.registerOscHandler(7770, (data) => {
    takesText = data === "text";
    return true;
  });

  // The program hears of Japanese only when it is chosen, so until then the page shows it
  function show(text) {
    composing.textContent = text;
    composing.hidden = text === "";
    place();
  }

  function place() {
    if (composing.hidden) return;
    const box = term.element.querySelector(".xterm-screen").getBoundingClientRect();
    const main = composing.parentElement.getBoundingClientRect();
    const height = box.height / term.rows;
    composing.style.font = `${term.options.fontSize}px ${term.options.fontFamily}`;
    composing.style.lineHeight = `${height}px`;
    // Measured at the left, where it has all the room
    composing.style.left = "0";
    const left = box.left - main.left + (term.buffer.active.cursorX * box.width) / term.cols;
    const top = box.top - main.top + term.buffer.active.cursorY * height;
    composing.style.left = `${Math.max(0, Math.min(left, main.width - composing.offsetWidth))}px`;
    composing.style.top = `${Math.max(0, Math.min(top, main.height - composing.offsetHeight))}px`;
  }
  // The cursor may still be on its way
  term.onRender(place);

  function reset() {
    // The change of the value ends a composition without a `compositionend`
    isComposing = false;
    typing.value = Filler;
    typing.setSelectionRange(Filler.length, Filler.length);
    seen = Filler;
    spent = 0;
  }

  function follow() {
    const now = typing.value;
    const old = [...seen];
    const next = [...now];
    let same = 0;
    while (same < old.length && same < next.length && old[same] === next[same]) same++;
    const added = next.slice(same).join("");
    const gone = old.length - same;
    // Commands cannot be taken back when the keyboard turns them into other letters; without others, it was Backspace
    const back = added === "" ? gone : old.length - Math.max(same, spent);
    if (back > 0) send("\x7f".repeat(back));
    spent = Math.min(spent, same);
    // Japanese and the like: only what has been chosen counts
    if (isComposing && /[^\x20-\x7e]/.test(added)) {
      seen = next.slice(0, same).join("");
      show(added);
      return;
    }
    show("");
    // One by one, as Ctrl counts for one key
    for (const char of added) send(char === "\n" ? "\r" : char);
    seen = now;
    // The Japanese keyboard of Gboard composes English letters, too, and the next Enter would only end that. A command is complete, so
    // the change of the text area breaks it off. The keyboard of iOS would not notice, and put the letters in once more
    if (isComposing && added !== "" && !takesText) {
      if (isIOS) spent = next.length;
      else reset();
    }
  }

  // Enter on iOS only ends the composition, and there is no other sign of it. After a command it has to count. What comes right behind
  // it, such as a space, or the end of typing tells that it was something else
  function awaitEnter() {
    enterTimer = setTimeout(() => { if (document.activeElement === typing) send("\r"); }, 30);
  }

  typing.addEventListener("compositionstart", () => { clearTimeout(enterTimer); isComposing = true; });
  // Before the text area has it, or where no `input` comes until the end
  typing.addEventListener("compositionupdate", (event) => {
    if (/[^\x20-\x7e]/.test(event.data ?? "")) show(event.data);
  });
  typing.addEventListener("compositionend", () => {
    const isSpent = spent > 0 && typing.value === seen && spent === [...seen].length;
    isComposing = false;
    follow();
    reset();
    if (isSpent) awaitEnter();
  });
  typing.addEventListener("input", (event) => {
    clearTimeout(enterTimer);
    // Safari takes the composition away before it puts in what was chosen
    if (isComposing && /^delete(ByComposition|CompositionText)$/.test(event.inputType)) return;
    follow();
    if (!isComposing) reset();
  });
  typing.addEventListener("paste", (event) => {
    event.preventDefault();
    term.paste(event.clipboardData.getData("text/plain"));
  });
  typing.addEventListener("keydown", (event) => {
    if (event.isComposing || event.keyCode === 229) return;
    let data = Keys[event.key];
    if (event.ctrlKey && !event.altKey && !event.metaKey && /^[@-_a-z ]$/.test(event.key)) {
      data = String.fromCharCode(event.key.charCodeAt(0) & 0x1f);
    }
    if (data === undefined) return;
    clearTimeout(enterTimer);
    event.preventDefault();
    send(data);
    reset();
  });

  // xterm.js draws the cursor of the program only while it has the focus
  const tell = (name) => term.textarea.dispatchEvent(new FocusEvent(name));
  typing.addEventListener("focus", () => { document.body.classList.add("typing"); tell("focus"); });
  typing.addEventListener("blur", () => { document.body.classList.remove("typing"); tell("blur"); });

  // ---- Fingers ----

  function cellOf(touch) {
    const box = term.element.querySelector(".xterm-screen").getBoundingClientRect();
    const cell = (at, size, count) => Math.min(count, Math.max(1, Math.floor((at / size) * count) + 1));
    return [cell(touch.clientX - box.left, box.width, term.cols), cell(touch.clientY - box.top, box.height, term.rows)];
  }

  function report(button, touch, end = "M") {
    // As `mouse` can be turned off in puyvim
    if (term.modes.mouseTrackingMode !== "none") send(`\x1b[<${button};${cellOf(touch).join(";")}${end}`);
  }

  let first = null;
  let lastY = 0;
  let hasMoved = false;

  area.addEventListener("touchstart", (event) => {
    first = event.touches.length === 1 ? event.touches[0] : null;
    lastY = first?.clientY ?? 0;
    hasMoved = false;
  }, { passive: true });
  area.addEventListener("touchmove", (event) => {
    if (!first) return;
    const touch = event.touches[0];
    // The wheel moves by three lines
    const step = (term.element.querySelector(".xterm-screen").clientHeight / term.rows) * 3;
    if (Math.hypot(touch.clientX - first.clientX, touch.clientY - first.clientY) > 10) hasMoved = true;
    while (Math.abs(touch.clientY - lastY) >= step) {
      const down = touch.clientY < lastY;
      report(down ? 65 : 64, first);
      lastY += down ? -step : step;
    }
  }, { passive: true });
  area.addEventListener("touchend", (event) => {
    // No made-up mouse events, which would take the focus away
    event.preventDefault();
    if (!first || hasMoved) return;
    report(0, first);
    report(0, first, "m");
    first = null;
    typing.focus({ preventScroll: true });
  });

  reset();
  return {
    get isOn() { return isOn; },
    turn(on) {
      isOn = on;
      area.hidden = !on;
      typing.hidden = !on;
    },
    focus() { typing.focus({ preventScroll: true }); },
    toggle() {
      if (document.activeElement === typing) typing.blur();
      else typing.focus({ preventScroll: true });
    },
  };
}

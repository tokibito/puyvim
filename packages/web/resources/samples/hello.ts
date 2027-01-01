type Mode = "normal" | "insert" | "visual";

const keys: Record<Mode, string> = {
  normal: "Esc",
  insert: "i",
  visual: "v",
};

// How to get into each mode
export function describe(mode: Mode): string {
  return `${keys[mode]} starts ${mode} mode`;
}

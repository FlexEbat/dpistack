// The code editor of the Configs screen. CodeMirror 6 is loaded from
// vendor/codemirror.js; when it cannot load (an old browser, a test) the
// plain textarea stays and everything still works through the same object:
// `value`, `setMode`, `mark`, `goTo`, `diff`.
// mount gives CodeMirror a shadow root to live in. In the page itself it adds
// a <style> element, which the panel's content security policy refuses; in a
// shadow root it uses a constructable stylesheet, which the policy allows.
// The panel's own stylesheet is linked inside, so its tokens and the .cm-* and
// .tok-* rules reach the editor.
export function mount(host) {
  const root = host.shadowRoot || host.attachShadow({ mode: "open" });
  if (!root.querySelector(".cm-mount")) {
    const link = document.createElement("link");
    link.rel = "stylesheet";
    link.href = document.querySelector('link[rel="stylesheet"][href="app.css"]').href;
    const box = document.createElement("div");
    box.className = "cm-mount";
    root.append(link, box);
  }
  return root.querySelector(".cm-mount");
}

export function createAdapter({ textarea, host, onChange, onCursor }) {
  let disposed = false;
  const input = () => onChange?.(textarea.value);
  let cm = null;
  let lib = null;
  let mode = "plain";
  const adapter = {
    get value() {
      return cm ? cm.get() : textarea.value;
    },
    set value(text) {
      if (cm) cm.set(text);
      else textarea.value = text;
    },
    get ready() {
      return cm !== null;
    },
    setMode(name) {
      mode = name;
      if (cm) cm.setMode(name);
    },
    // marks: [{ line, message, severity }]; a plain textarea shows none
    mark(marks) {
      if (cm) cm.mark(marks);
    },
    goTo(line) {
      if (cm) cm.goTo(line);
      else textarea.focus();
    },
    // diff draws the saved version beside the editor text; null when the
    // editor library is not there and the caller shows a text diff instead.
    diff(parent, original) {
      return lib ? lib.createDiff(mount(parent), { original, modified: adapter.value, mode }) : null;
    },
    destroy() {
      disposed = true;
      textarea.removeEventListener?.("input", input);
      cm?.destroy();
      cm = null;
      host.hidden = true;
      textarea.hidden = false;
      textarea.value = "";
    },
    async load() {
      try {
        lib = await import("../vendor/codemirror.js");
        if (disposed) return;
        cm = lib.createEditor(mount(host), { doc: textarea.value, mode, onChange, onCursor });
        host.hidden = false;
        textarea.hidden = true;
      } catch {
        cm = null;
        lib = null;
      }
    },
  };
  textarea.addEventListener?.("input", input);
  return adapter;
}

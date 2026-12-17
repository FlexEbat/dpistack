// The code editor of the panel: CodeMirror 6, bundled once into
// panel/web/vendor/codemirror.js by build.sh (npm run build). The panel
// serves that file as it is; nothing is fetched at run time.
import { autocompletion, snippet } from "@codemirror/autocomplete";
import { EditorState, Compartment } from "@codemirror/state";
import { hoverTooltip, EditorView, keymap, lineNumbers, highlightActiveLine, highlightActiveLineGutter, drawSelection, highlightSpecialChars, placeholder } from "@codemirror/view";
import { defaultKeymap, history, historyKeymap, indentWithTab } from "@codemirror/commands";
import { StreamLanguage, syntaxHighlighting, foldGutter, foldKeymap, bracketMatching, indentOnInput, indentUnit } from "@codemirror/language";
import { classHighlighter } from "@lezer/highlight";
import { search, searchKeymap, highlightSelectionMatches } from "@codemirror/search";
import { linter, lintGutter, setDiagnostics } from "@codemirror/lint";
import { MergeView } from "@codemirror/merge";
import { yaml } from "@codemirror/lang-yaml";
import { shell } from "@codemirror/legacy-modes/mode/shell";
import { properties } from "@codemirror/legacy-modes/mode/properties";

// A Suricata rule: action protocol source port direction destination port (options).
const ACTIONS = /^(alert|drop|pass|reject|rejectsrc|rejectdst|rejectboth|config)\b/;
const OPTION_KEYS = /^(msg|sid|rev|gid|classtype|priority|reference|metadata|flow|flowbits|content|pcre|nocase|depth|offset|distance|within|threshold|detection_filter|app-layer-protocol|ndpi-protocol|ndpi-risk|tag|target|noalert|dsize|itype|icode|ttl|http\.[a-z_.]+|tls\.[a-z_.]+|dns\.[a-z_.]+|ja3\.[a-z_.]+|ip\.[a-z_.]+|stream_size|fast_pattern|bsize|startswith|endswith)(?=\s*:|\s*;)/;
const rules = StreamLanguage.define({
  name: "suricata-rules",
  startState: () => ({ inOptions: false }),
  token(stream, state) {
    if (stream.sol()) state.inOptions = false;
    if (stream.eatSpace()) return null;
    if (stream.peek() === "#") {
      stream.skipToEnd();
      return "comment";
    }
    if (stream.peek() === '"') {
      stream.next();
      while (!stream.eol()) {
        const c = stream.next();
        if (c === "\\") stream.next();
        else if (c === '"') break;
      }
      return "string";
    }
    if (state.inOptions) {
      if (stream.match(OPTION_KEYS) || stream.match(/^[a-z][\w.-]*(?=\s*[:;])/i)) return "keyword";
      if (stream.match(/^[0-9]+\b/)) return "number";
      if (stream.match(/^[;:,!]/)) return "punctuation";
      if (stream.match(/^\)/)) {
        state.inOptions = false;
        return "bracket";
      }
      stream.next();
      return null;
    }
    if (stream.match(ACTIONS)) return "keyword";
    if (stream.match(/^(<>|->|<-)/)) return "operator";
    if (stream.match(/^\(/)) {
      state.inOptions = true;
      return "bracket";
    }
    if (stream.match(/^[$@][A-Za-z_]+/)) return "variableName";
    if (stream.match(/^(\d{1,3}\.){3}\d{1,3}(\/\d+)?/)) return "number";
    if (stream.match(/^(tcp|udp|icmp|ip|http|tls|dns|ssh|smb|ftp|smtp|dcerpc|mqtt|ntp|quic|any)\b/)) return "typeName";
    if (stream.match(/^[0-9:]+\b/)) return "number";
    stream.next();
    return null;
  },
  languageData: { commentTokens: { line: "#" } },
});

// ntopng.conf: one command-line flag on each line, "-i=eth0", "-w=3000",
// "--redis=127.0.0.1:6379", comments with #. The flag is the key, the part
// after = is the value (a number, an address, or text).
const ntopng = StreamLanguage.define({
  token(stream) {
    if (stream.sol() && stream.eatSpace()) return null;
    if (stream.sol() && stream.peek() === "#") {
      stream.skipToEnd();
      return "comment";
    }
    if (stream.sol() && stream.match(/^--?[A-Za-z][A-Za-z0-9-]*/)) return "keyword";
    if (stream.match("=")) return "operator";
    if (stream.match(/^(\d{1,3}\.){3}\d{1,3}(:\d+)?/)) return "number";
    if (stream.match(/^\d+\b/)) return "number";
    if (stream.match(/^[^\s=,]+/)) return "string";
    stream.next();
    return null;
  },
  languageData: { commentTokens: { line: "#" } },
});

const LANGUAGES = {
  yaml: () => yaml(),
  rules: () => rules,
  shell: () => StreamLanguage.define(shell),
  ntopng: () => ntopng,
  properties: () => StreamLanguage.define(properties),
  plain: () => [],
};

// The look comes from the stylesheet of the panel (its tokens), so this only
// names the parts. No colour is written here.
const theme = EditorView.theme({
  "&": { height: "100%" },
  ".cm-scroller": { fontFamily: "var(--mono)", lineHeight: "1.65" },
});

// Only complete an option name, never a message or a content value.
function ruleTools(getKeywords) {
  function complete(context) {
    const prefix = context.state.sliceDoc(context.state.doc.lineAt(context.pos).from, context.pos);
    const match = /[(;]\s*([\w.-]*)$/.exec(prefix);
    if (!match || (!context.explicit && !match[1])) return null;
    return { from: context.pos - match[1].length, validFor: /^[\w.-]*$/,
      options: getKeywords().map((k) => ({ label: k.name, info: k.description, type: "keyword" })) };
  }
  return [
    EditorState.allowMultipleSelections.of(true),
    autocompletion({ override: [complete] }),
    hoverTooltip((view, pos) => {
      const line = view.state.doc.lineAt(pos);
      const word = [...line.text.matchAll(/[(;]\s*([\w.-]+)(?=\s*[:;])/g)].find((m) =>
        pos >= line.from + m.index + m[0].length - m[1].length && pos <= line.from + m.index + m[0].length);
      const k = word && getKeywords().find((entry) => entry.name === word[1]);
      if (!k) return null;
      const end = line.from + word.index + word[0].length;
      return { pos: end - k.name.length, end, above: true, create() {
        const dom = document.createElement("div");
        dom.className = "cm-rule-help";
        dom.textContent = k.description;
        if (k.documentation && k.documentation.startsWith("https://docs.suricata.io/")) {
          const link = document.createElement("a");
          link.href = k.documentation;
          link.textContent = k.name;
          link.target = "_blank";
          link.rel = "noopener noreferrer";
          dom.append(document.createElement("br"), link);
        }
        return { dom };
      } };
    }),
  ];
}

export function createEditor(parent, { getKeywords, doc = "", mode = "plain", onChange, onCursor, readOnly = false } = {}) {
  const lang = new Compartment();
  const lock = new Compartment();
  let lintSource = [];
  const view = new EditorView({
    parent,
    state: EditorState.create({
      doc,
      extensions: [
        getKeywords ? ruleTools(getKeywords) : [],
        lineNumbers(),
        highlightActiveLineGutter(),
        highlightSpecialChars(),
        history(),
        foldGutter(),
        drawSelection(),
        indentOnInput(),
        bracketMatching(),
        indentUnit.of("  "),
        highlightActiveLine(),
        highlightSelectionMatches(),
        search({ top: true }),
        lintGutter(),
        linter(() => lintSource, { delay: 0 }),
        syntaxHighlighting(classHighlighter),
        keymap.of([...defaultKeymap, ...historyKeymap, ...foldKeymap, ...searchKeymap, indentWithTab]),
        lang.of((LANGUAGES[mode] || LANGUAGES.plain)()),
        lock.of(EditorState.readOnly.of(readOnly)),
        placeholder("Empty file"),
        theme,
        EditorView.darkTheme.of(true),
        EditorView.updateListener.of((u) => {
          if (u.docChanged && onChange) onChange(u.state.doc.toString());
          if ((u.selectionSet || u.docChanged) && onCursor) {
            const head = u.state.selection.main.head;
            const line = u.state.doc.lineAt(head);
            onCursor({ line: line.number, col: head - line.from + 1, lines: u.state.doc.lines });
          }
        }),
      ],
    }),
  });
  return {
    view,
    insertSnippet(text, from, to) {
      snippet(text)(view, null, from, to);
      view.focus();
    },
    get: () => view.state.doc.toString(),
    set(text) {
      view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: text }, selection: { anchor: 0 } });
    },
    setMode(name) {
      view.dispatch({ effects: lang.reconfigure((LANGUAGES[name] || LANGUAGES.plain)()) });
    },
    setReadOnly(on) {
      view.dispatch({ effects: lock.reconfigure(EditorState.readOnly.of(on)) });
    },
    // marks: [{ line, message, severity }], line counted from 1
    mark(marks) {
      lintSource = marks
        .filter((m) => m.line >= 1 && m.line <= view.state.doc.lines)
        .map((m) => {
          const l = view.state.doc.line(m.line);
          return { from: l.from, to: l.to, severity: m.severity || "error", message: m.message };
        });
      view.dispatch(setDiagnostics(view.state, lintSource));
    },
    goTo(line) {
      const n = Math.min(Math.max(1, line), view.state.doc.lines);
      const l = view.state.doc.line(n);
      view.dispatch({ selection: { anchor: l.from }, effects: EditorView.scrollIntoView(l.from, { y: "center" }) });
      view.focus();
    },
    focus: () => view.focus(),
    destroy: () => view.destroy(),
  };
}

// A side by side comparison: the saved version on the left, the editor on the right.
export function createDiff(parent, { original, modified, mode = "plain" }) {
  const ext = [EditorView.darkTheme.of(true), lineNumbers(), syntaxHighlighting(classHighlighter), EditorState.readOnly.of(true), EditorView.editable.of(false), lang(mode), theme];
  function lang(name) {
    return (LANGUAGES[name] || LANGUAGES.plain)();
  }
  const merge = new MergeView({
    parent,
    a: { doc: original, extensions: ext },
    b: { doc: modified, extensions: ext },
    highlightChanges: true,
    gutter: true,
    collapseUnchanged: { margin: 3, minSize: 6 },
  });
  return { destroy: () => merge.destroy() };
}

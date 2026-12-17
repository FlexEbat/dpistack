import { parseRule, buildRule, actions, protocols, buffers } from "./rule-model.js";

function node(tag, text) {
  const n = document.createElement(tag);
  if (text) n.textContent = text;
  return n;
}

export function ruleForm(area, line, sid, replace) {
  const f = line.trim() ? parseRule(line) : {
    action: "alert", protocol: "tcp", src: "$HOME_NET", sport: "any", direction: "->", dest: "any", dport: "any",
    message: "LOCAL", category: "", sid, rev: 1, matches: [],
  };
  if (!f) {
    area.replaceChildren(node("p", "This line is text only. Choose a simple rule or an empty line."));
    return;
  }
  const header = node("fieldset");
  header.append(node("legend", "Rule header"));
  const note = node("p");
  note.className = "error";
  function input(parent, obj, key, title, choices) {
    const label = node("label", title);
    const field = node(choices ? "select" : "input");
    field.name = key;
    if (choices) {
      for (const value of choices) {
        const option = node("option", value || "Current buffer");
        option.value = value;
        field.append(option);
      }
    }
    const flag = typeof obj[key] === "boolean";
    if (flag) {
      field.type = "checkbox";
      field.checked = obj[key];
    } else field.value = obj[key];
    field.addEventListener("input", () => {
      obj[key] = flag ? field.checked : field.value;
      update();
    });
    label.append(field);
    parent.append(label);
  }
  input(header, f, "action", "Action", actions);
  input(header, f, "protocol", "Protocol", protocols);
  input(header, f, "src", "Source address");
  input(header, f, "sport", "Source port");
  input(header, f, "direction", "Direction", ["->", "<>"]);
  input(header, f, "dest", "Destination address");
  input(header, f, "dport", "Destination port");
  input(header, f, "message", "Message");
  input(header, f, "category", "Class");
  area.replaceChildren(header);
  const matches = [0, 1].map((i) => {
    const m = f.matches[i] || { buffer: "", value: "", nocase: false, endswith: false };
    const box = node("fieldset");
    box.append(node("legend", i ? "Second match" : "First match"));
    input(box, m, "buffer", "Buffer", buffers);
    input(box, m, "value", "Content");
    input(box, m, "nocase", "Ignore case");
    input(box, m, "endswith", "Match the end");
    area.append(box);
    return m;
  });
  area.append(note);
  function update() {
    const next = buildRule({ ...f, matches: matches.filter((m) => m.value) });
    note.textContent = next ? "" : "Check the header and message. The editor keeps the last valid rule.";
    if (next) replace(next);
  }
}

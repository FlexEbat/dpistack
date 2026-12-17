// The icons of the Settings category list: one stroke drawing per category,
// built with createElementNS (the panel puts no markup into the page from
// strings). They carry no text: the name next to them says what they are.

const NS = "http://www.w3.org/2000/svg";

// Paths of a 24 by 24 drawing, drawn with a stroke only.
export const PATHS = {
  capture: ["M2 12h4l3-7 4 14 3-7h6"],
  components: ["M12 3l8 4.5v9L12 21l-8-4.5v-9L12 3z", "M12 12l8-4.5M12 12v9M12 12L4 7.5"],
  eve: ["M4 6c0-1.7 3.6-3 8-3s8 1.3 8 3-3.6 3-8 3-8-1.3-8-3z", "M4 6v12c0 1.7 3.6 3 8 3s8-1.3 8-3V6", "M4 12c0 1.7 3.6 3 8 3s8-1.3 8-3"],
  rules: ["M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6l8-3z", "M9 12l2 2 4-4"],
  access: ["M6 11h12v9H6z", "M8 11V8a4 4 0 018 0v3"],
  metrics: ["M5 20V11M12 20V4M19 20v-6"],
  watch: ["M6 16v-5a6 6 0 0112 0v5l2 2H4l2-2z", "M10 21h4"],
  tests: ["M12 21a9 9 0 100-18 9 9 0 000 18z", "M8.5 12.5l2.5 2.5 4.5-5"],
  about: ["M12 21a9 9 0 100-18 9 9 0 000 18z", "M12 11v6M12 7.5v.01"],
};

// icon returns the drawing of a category, or null for a category without one.
export function icon(id) {
  const paths = PATHS[id];
  if (!paths) return null;
  const svg = document.createElementNS(NS, "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("aria-hidden", "true");
  svg.setAttribute("focusable", "false");
  for (const d of paths) {
    const p = document.createElementNS(NS, "path");
    p.setAttribute("d", d);
    svg.append(p);
  }
  return svg;
}

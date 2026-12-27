// Draws docs/banner-light.svg and docs/banner-dark.svg, the moving lines at the top of the README:
// deno run -A scripts/banner.mjs
// The geometry is the one of scripts/icon/Mark.swift, stretched to the width of the page.
import { writeFileSync } from "node:fs";

const LINES = 11;
const [WIDTH, HEIGHT] = [1280, 280];
/** How wide the wing is, and how far it flies to each side. */
const [SPAN, FLIGHT] = [620, 250];

const bell = (distance, width) => Math.exp(-((distance / width) ** 2));

function wing(x, y) {
  const crest = 0.72 - 0.42 * y + 0.05 * Math.sin(Math.PI * y);
  return 0.17 * bell(x - crest, x < crest ? 0.17 : 0.12) * bell(y - 0.56, 0.36);
}

function line(index) {
  const upper = [];
  const lower = [];
  for (let x = -FLIGHT; x <= WIDTH + FLIGHT; x += 10) {
    const at = (line) => {
      const y = (line + 0.5) / LINES;
      return HEIGHT * (y - wing((x - WIDTH / 2) / SPAN + 0.51, y));
    };
    const half = 0.23 * (at(index + 0.5) - at(index - 0.5));
    upper.push(`${x} ${(at(index) - half).toFixed(1)}`);
    lower.push(`${x} ${(at(index) + half).toFixed(1)}`);
  }
  return `M${upper.join("L")}L${lower.reverse().join("L")}Z`;
}

function banner(ink, coral) {
  const paths = Array.from({ length: LINES }, (_, index) =>
    `<path${index === (LINES - 1) / 2 ? ` fill="${coral}"` : ""} d="${line(index)}"/>`);
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${WIDTH} ${HEIGHT}" fill="${ink}">
<style>
g { animation: fly 9s ease-in-out infinite alternate }
@keyframes fly { from { transform: translateX(-${FLIGHT}px) } to { transform: translateX(${FLIGHT}px) } }
@media (prefers-reduced-motion: reduce) { g { animation: none } }
</style>
<g>
${paths.join("\n")}
</g>
</svg>
`;
}

for (const [name, ink, coral] of [["light", "#111315", "#FF4B2E"], ["dark", "#E6E9EB", "#FF6A52"]]) {
  writeFileSync(new URL(`../docs/banner-${name}.svg`, import.meta.url), banner(ink, coral));
}

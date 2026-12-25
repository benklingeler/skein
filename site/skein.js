// Draws the lines of the app icon at the size of the page. The geometry is the one of scripts/icon/Mark.swift:
// lines lifted by a wing that is not drawn, as thick as the space between them allows.

const LINES = 11;
const MIDDLE = 5;
const THICKNESS = 0.23;

/** The middle of each of the eleven sidebar rows in images/window-*.png, in points of its 690 points of height. */
const WINDOW_HEIGHT = 690;
const ROWS = [114, 152, 193, 238, 345, 390, 435, 473, 572, 610, 647];

const isStill = matchMedia("(prefers-reduced-motion: reduce)");

const bell = (distance, width) => Math.exp(-((distance / width) ** 2));
const mix = (from, to, share) => from + (to - from) * share;
const clamp = (value, low, high) => Math.min(high, Math.max(low, value));
const smooth = (from, to, value) => {
  const share = clamp((value - from) / (to - from), 0, 1);
  return share * share * (3 - 2 * share);
};

/** How far the wing lifts a point, in units of the icon's side. `shift` moves the wing sideways, `center` up and down. */
function wing(x, y, shift = 0, center = 0.56) {
  const crest = 0.72 - 0.42 * y + 0.05 * Math.sin(Math.PI * y) + shift;
  return 0.17 * bell(x - crest, x < crest ? 0.17 : 0.12) * bell(y - center, 0.36);
}

/** An outline from the upper and the lower edge of a line at every column. */
function band(columns, edges) {
  const upper = [];
  const lower = [];
  for (const x of columns) {
    const [top, bottom] = edges(x);
    upper.push(`${x.toFixed(1)} ${top.toFixed(2)}`);
    lower.push(`${x.toFixed(1)} ${bottom.toFixed(2)}`);
  }
  return `M${upper.join("L")}L${lower.reverse().join("L")}Z`;
}

function range(from, to, step) {
  const count = Math.max(1, Math.ceil((to - from) / step));
  return Array.from({ length: count + 1 }, (_, index) => mix(from, to, index / count));
}

function addPaths(svg, count) {
  return Array.from({ length: count }, (_, index) => {
    const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
    if (count === LINES && index === MIDDLE) path.classList.add("needed");
    svg.append(path);
    return path;
  });
}

/** Calls `step` with the share of the time that has passed, once per frame. */
function animate(duration, step, done) {
  const start = performance.now();
  requestAnimationFrame(function frame(now) {
    const share = clamp((now - start) / duration, 0, 1);
    step(share);
    if (share < 1) requestAnimationFrame(frame);
    else done?.();
  });
}

// The field behind the window

function drawField(field) {
  const paths = addPaths(field.querySelector(".lines"), LINES);
  const picture = field.querySelector(".window");
  const rest = { x: 0.5, y: 0.56 };
  const now = { ...rest, lift: isStill.matches ? 1 : 0 };
  let goal = rest;
  let isMoving = false;
  let size;

  function measure() {
    const outer = field.getBoundingClientRect();
    const inner = picture.getBoundingClientRect();
    const rows = ROWS.map((row) => inner.top - outer.top + (row / WINDOW_HEIGHT) * inner.height);
    size = { width: outer.width, height: outer.height, left: inner.left - outer.left, right: inner.right - outer.left, rows };
    size.columns = [
      ...range(0, size.left + 12, 5),
      ...(size.right < size.width ? range(size.right - 12, size.width, 8) : []),
    ];
    draw();
  }

  /** The height of a line, or of the space between two at a half, where the lines meet the window. */
  function rowAt(line) {
    const index = clamp(Math.floor(line), 0, LINES - 2);
    return mix(size.rows[index], size.rows[index + 1], line - index);
  }

  function draw() {
    const { height, left, right, columns } = size;
    // The strip next to the window is narrower than the icon, so the wing gets smaller with it.
    const unit = Math.min(height, left * 1.7);
    const shift = (now.x * left) / unit - 0.51;
    paths.forEach((path, index) => {
      path.setAttribute("d", band(columns, (x) => {
        const isLeft = x < (left + right) / 2;
        const toRows = isLeft ? smooth(left * 0.45, left, x) : 1 - smooth(right, right + left * 0.5, x);
        const lift = isLeft ? now.lift * (1 - smooth(left * 0.75, left, x)) : 0;
        const at = (line) => {
          const share = (line + 0.5) / LINES;
          const y = mix(share * height, rowAt(line), toRows);
          return y - unit * lift * wing(x / unit, share, shift, now.y);
        };
        const half = THICKNESS * (at(index + 0.5) - at(index - 0.5));
        return [at(index) - half, at(index) + half];
      }));
    });
  }

  function follow() {
    now.x += (goal.x - now.x) * 0.09;
    now.y += (goal.y - now.y) * 0.09;
    draw();
    isMoving = Math.abs(goal.x - now.x) + Math.abs(goal.y - now.y) > 0.001;
    if (isMoving) requestAnimationFrame(follow);
  }

  function moveTo(place) {
    goal = place;
    if (isMoving || isStill.matches) return;
    isMoving = true;
    requestAnimationFrame(follow);
  }

  field.addEventListener("pointermove", (event) => {
    if (event.pointerType !== "mouse") return;
    const box = field.getBoundingClientRect();
    moveTo({
      x: clamp((event.clientX - box.left) / size.left, 0.1, 0.8),
      y: clamp((event.clientY - box.top) / box.height, 0.2, 0.8),
    });
  });
  field.addEventListener("pointerleave", () => moveTo(rest));

  new ResizeObserver(measure).observe(field);
  if (!isStill.matches) {
    animate(1400, (share) => {
      now.lift = 1 - (1 - share) ** 3;
      if (size && !isMoving) draw();
    });
  }
}

// One line per state

const LINE = 9;

/** A straight line with one bump, which thins where it rises. */
function bump(x, middle, crest, height) {
  const lift = bell(x - crest, x < crest ? height * 1.05 : height * 0.75);
  const half = LINE * (1 - 0.32 * lift);
  return [middle - height * lift - half, middle - height * lift + half];
}

const TRACES = {
  working: { parts: 1, passes: true, draw: ([line], width, middle, share) => {
    line(0, width, (x) => bump(x, middle, mix(-0.1, 1.15, share) * width, middle * 0.5));
  } },
  waiting: { parts: 1, draw: ([line], width, middle) => {
    line(0, width, (x) => bump(x, middle, width * 0.42, middle * 0.92));
  } },
  failed: { parts: 1, draw: ([line], width, middle) => {
    line(0, width * 0.42, () => [middle - LINE, middle + LINE]);
  } },
  finished: { parts: 1, draw: ([line], width, middle) => {
    line(0, width, () => [middle - LINE, middle + LINE]);
  } },
  paused: { parts: 2, draw: ([before, after], width, middle) => {
    const flat = () => [middle - LINE, middle + LINE];
    before(0, width * 0.42 - 26, flat);
    after(width * 0.42 + 26, width, flat);
  } },
};

function drawTrace(row) {
  const svg = row.querySelector(".trace");
  const trace = TRACES[row.dataset.trace];
  const lines = addPaths(svg, trace.parts).map((path) => (from, to, edges) => {
    path.setAttribute("d", band(range(from, to, 5), edges));
  });
  let share = 0.41;
  const draw = () => trace.draw(lines, svg.clientWidth, svg.clientHeight / 2, share);
  new ResizeObserver(draw).observe(svg);
  if (!trace.passes || isStill.matches) return;

  // The bump runs through once when the row comes into view, and again under the pointer.
  let isRunning = false;
  function run() {
    if (isRunning) return;
    isRunning = true;
    animate(2600, (passed) => {
      share = (0.41 + passed) % 1;
      draw();
    }, () => { isRunning = false; });
  }
  row.addEventListener("pointerenter", run);
  new IntersectionObserver((entries, observer) => {
    if (!entries.some((entry) => entry.isIntersecting)) return;
    observer.disconnect();
    run();
  }, { threshold: 1 }).observe(row);
}

// The lines that close into the last section

function drawDusk(dusk) {
  const paths = addPaths(dusk.querySelector(".lines"), LINES);
  new ResizeObserver(() => {
    const { clientWidth: width, clientHeight: height } = dusk;
    const unit = height * 1.25;
    const shift = (width * 0.68) / unit - 0.51;
    paths.forEach((path, index) => {
      const thickness = mix(0.06, 0.5, index / (LINES - 1));
      path.setAttribute("d", band(range(0, width, 6), (x) => {
        const at = (line) => {
          const share = (line + 0.5) / LINES;
          // Room above the first line, which the wing lifts too.
          return height * mix(0.05, 1, share) - unit * wing(x / unit, share, shift, 0.5);
        };
        const half = thickness * (at(index + 0.5) - at(index - 0.5));
        // The last line reaches the edge, whatever the browser rounds.
        return [at(index) - half, index === LINES - 1 ? height + 1 : at(index) + half];
      }));
    });
  }).observe(dusk);
}

// Copy the build commands

function offerCopy(button) {
  const label = button.textContent;
  let reset;
  button.hidden = false;
  button.addEventListener("click", async () => {
    clearTimeout(reset);
    try {
      await navigator.clipboard.writeText(document.getElementById("steps").textContent);
      button.textContent = "Copied";
    } catch {
      getSelection().selectAllChildren(document.getElementById("steps"));
      button.textContent = "Selected, press ⌘C";
    }
    reset = setTimeout(() => { button.textContent = label; }, 2500);
  });
}

drawField(document.getElementById("field"));
document.querySelectorAll("[data-trace]").forEach(drawTrace);
drawDusk(document.getElementById("dusk"));
offerCopy(document.getElementById("copy"));

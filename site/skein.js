// Draws the lines of the app icon at the size of the page. The geometry is the one of scripts/icon/Mark.swift:
// lines lifted by a wing that is not drawn, as thick as the space between them allows.
// Nothing moves with "Pause motion" or when the system is set to reduce motion: everything is then in its last state.

const LINES = 11;
const THICKNESS = 0.23;

/** The size of images/window-*, in points. */
const WINDOW = { width: 1180, height: 690 };
/** The middle of each of the eleven sidebar rows in it, and of their icons. */
const ROWS = [114, 152, 193, 238, 345, 390, 435, 473, 572, 610, 647];
const ICON_X = 24;

/** What the sidebar shows, one after the other: the row that needs you, and the rows that work. */
const SCENES = [
  { needed: 5, working: [0, 3, 4, 8] },
  { needed: 8, working: [0, 3, 4, 5], picture: "scene-2" },
  { needed: 3, working: [0, 4, 5, 8], picture: "scene-3" },
];
const SCENE_SECONDS = 4.5;

const bell = (distance, width) => Math.exp(-((distance / width) ** 2));
const mix = (from, to, share) => from + (to - from) * share;
const clamp = (value, low, high) => Math.min(high, Math.max(low, value));
const smooth = (from, to, value) => {
  const share = clamp((value - from) / (to - from), 0, 1);
  return share * share * (3 - 2 * share);
};
const easeOut = (share) => 1 - (1 - share) ** 3;

/** How far the wing lifts a point, in units of the icon's side. `shift` moves the wing sideways, `center` up and down. */
function wing(x, y, shift = 0, center = 0.56) {
  const crest = 0.72 - 0.42 * y + 0.05 * Math.sin(Math.PI * y) + shift;
  return 0.17 * bell(x - crest, x < crest ? 0.17 : 0.12) * bell(y - center, 0.36);
}

/** Lifts a height without crossing the upper edge at 0: the lines press together below it and keep their order. */
const liftBelowEdge = (y, lift) => (y > 0 ? y * Math.exp(-lift / y) : 0);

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
  return Array.from({ length: count }, () => {
    const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
    svg.append(path);
    return path;
  });
}

/** A picture from images/ that follows light and dark. */
function addPicture(parent, name) {
  const picture = document.createElement("picture");
  const dark = document.createElement("source");
  dark.media = "(prefers-color-scheme: dark)";
  dark.srcset = `images/${name}-dark.avif`;
  const image = document.createElement("img");
  image.alt = "";
  picture.append(dark, image);
  parent.append(picture);
  image.src = `images/${name}-light.avif`;
  return image;
}

const isLoaded = (image) => image.complete && image.naturalWidth > 0;

// Motion

const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");
let isPaused = false;
const isStill = () => isPaused || reducedMotion.matches;
const whenStillChanges = [];

function updateStill() {
  document.documentElement.classList.toggle("still", isStill());
  whenStillChanges.forEach((change) => change());
}
reducedMotion.addEventListener("change", updateStill);

/** Calls `step` with the share of the time that has passed, once per frame. Returns how to stop it. */
function animate(duration, step, done) {
  const start = performance.now();
  let request = requestAnimationFrame(function frame(now) {
    const share = isStill() ? 1 : clamp((now - start) / duration, 0, 1);
    step(share);
    if (share < 1) request = requestAnimationFrame(frame);
    else done?.();
  });
  return () => cancelAnimationFrame(request);
}

/** Calls `step` with the seconds since the last frame, as long as the element is in view. */
function moveInView(element, step) {
  let isVisible = false;
  let last;
  function frame(now) {
    if (!isVisible || isStill()) {
      last = undefined;
      return;
    }
    step(clamp(now - last, 0, 50) / 1000);
    last = now;
    requestAnimationFrame(frame);
  }
  function start() {
    if (last !== undefined || !isVisible || isStill()) return;
    last = performance.now();
    requestAnimationFrame(frame);
  }
  new IntersectionObserver((entries) => {
    isVisible = entries.at(-1).isIntersecting;
    start();
  }).observe(element);
  whenStillChanges.push(start);
}

/** Calls `run` the first time that this share of the element is in view. */
function onceInView(element, share, run) {
  new IntersectionObserver((entries, observer) => {
    if (!entries.some((entry) => entry.isIntersecting)) return;
    observer.disconnect();
    run();
  }, { threshold: share }).observe(element);
}

function offerPause(button) {
  const update = () => { button.hidden = reducedMotion.matches; };
  button.addEventListener("click", () => {
    isPaused = !isPaused;
    button.textContent = isPaused ? "Play motion" : "Pause motion";
    updateStill();
  });
  whenStillChanges.push(update);
  update();
}

// The field behind the window

function drawField(field) {
  const paths = addPaths(field.querySelector(".lines"), LINES);
  const picture = field.querySelector(".window");
  const showScene = addScenes(field.querySelector(".frame"), paths);
  /** The wing leans towards the line that needs you. */
  const homeOf = (row) => mix(0.56, (row + 0.5) / LINES, 0.6);
  const now = { x: 0.5, y: 0.56 };
  let pointer;
  /** How far the flock has come, from 0 to 1. */
  let arrival = isStill() ? 1 : 0;
  let time = 0;
  let size;

  function measure() {
    const outer = field.getBoundingClientRect();
    const inner = picture.getBoundingClientRect();
    const rows = ROWS.map((row) => inner.top - outer.top + (row / WINDOW.height) * inner.height);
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
    const { width, height, left, right, columns } = size;
    // The strip next to the window is narrower than the icon, so the wing gets smaller with it.
    const unit = Math.min(height, left * 1.7);
    const shift = (now.x * left) / unit - 0.51;
    const lag = left * 0.13;
    paths.forEach((path, index) => {
      // The lines come in as a V, with the one that needs you at the tip.
      const front = arrival < 1
        ? easeOut(arrival) * (width + 6 * lag) - Math.abs(index - SCENES[0].needed) * lag
        : width;
      const reached = front < width ? columns.map((x) => clamp(x, 0, front)) : columns;
      path.setAttribute("d", front <= 0 ? "" : band(reached, (x) => {
        const isLeft = x < (left + right) / 2;
        const toRows = isLeft ? smooth(left * 0.45, left, x) : 1 - smooth(right, right + left * 0.5, x);
        const lift = isLeft ? 1 - smooth(left * 0.75, left, x) : 0;
        const at = (line) => {
          const share = (line + 0.5) / LINES;
          // Room above the first line, or it would stick to the edge when the wing is high.
          const y = mix(height * mix(0.03, 1, share), rowAt(line), toRows);
          return liftBelowEdge(y, unit * lift * wing(x / unit, share, shift, now.y));
        };
        const half = THICKNESS * (at(index + 0.5) - at(index - 0.5));
        return [at(index) - half, at(index) + half];
      }));
    });
  }

  field.addEventListener("pointermove", (event) => {
    if (event.pointerType !== "mouse") return;
    const box = field.getBoundingClientRect();
    pointer = {
      x: clamp((event.clientX - box.left) / size.left, 0.1, 0.8),
      y: clamp((event.clientY - box.top) / box.height, 0.2, 0.8),
    };
  });
  field.addEventListener("pointerleave", () => { pointer = undefined; });

  new ResizeObserver(measure).observe(field);
  whenStillChanges.push(() => {
    if (!isStill()) return;
    arrival = 1;
    if (size) draw();
  });
  moveInView(field, (seconds) => {
    if (!size) return;
    time += seconds;
    arrival = Math.min(1, arrival + seconds / 1.7);
    const scene = showScene(Math.floor(time / SCENE_SECONDS) % SCENES.length);
    // The wing never stands still: it drifts around its place, or follows the pointer.
    const goal = pointer ?? {
      x: 0.5 + 0.09 * Math.sin(time * 0.9),
      y: homeOf(scene.needed) + 0.05 * Math.sin(time * 0.63),
    };
    const pull = 1 - Math.exp(-seconds * 4);
    now.x += (goal.x - now.x) * pull;
    now.y += (goal.y - now.y) * pull;
    draw();
  });
}

/**
 * Lays the later states of the sidebar over the picture, and spinners that turn over the ones that cannot.
 * Returns how to show one of the scenes. It keeps the last one until the picture of the next is there.
 */
function addScenes(frame, paths) {
  const layer = document.createElement("div");
  layer.className = "scenes";
  layer.setAttribute("aria-hidden", "true");
  frame.append(layer);
  const pictures = SCENES.map((scene) => scene.picture && addPicture(layer, scene.picture));
  const spinners = [...new Set(SCENES.flatMap((scene) => scene.working))].map((row) => {
    const spinner = document.createElement("span");
    spinner.className = row === 0 ? "spinner selected" : "spinner";
    spinner.style.left = `${(ICON_X / WINDOW.width) * 100}%`;
    spinner.style.top = `${((ROWS[row] - 0.5) / WINDOW.height) * 100}%`;
    spinner.innerHTML = '<svg><use href="#working"/></svg>';
    layer.append(spinner);
    return { row, spinner };
  });

  let shown;
  function show(index) {
    const isReady = !pictures[index] || isLoaded(pictures[index]);
    if (index === shown || !isReady) return SCENES[shown];
    shown = index;
    const scene = SCENES[index];
    pictures.forEach((picture, at) => picture?.classList.toggle("shown", at === index));
    spinners.forEach(({ row, spinner }) => spinner.classList.toggle("shown", scene.working.includes(row)));
    paths.forEach((path, row) => path.classList.toggle("needed", row === scene.needed));
    return scene;
  }
  show(0);
  return show;
}

// One line per state. `loop` is in seconds, `once` in milliseconds, `rest` is the share to show without motion.

const LINE = 9;
const BREAK = 0.42;

/** A straight line with one bump, which thins where it rises. */
function bump(x, middle, crest, height) {
  const lift = height > 0 ? bell(x - crest, x < crest ? 55 : 39) : 0;
  const half = LINE * (1 - 0.32 * lift);
  return [middle - height * lift - half, middle - height * lift + half];
}

const TRACES = {
  // The bump passes through again and again.
  working: { parts: 1, loop: 3.2, rest: 0.41, draw: ([line], width, middle, share) => {
    line(0, width, (x) => bump(x, middle, mix(-0.1, 1.15, share) * width, middle * 0.5));
  } },
  // It stays up and waves twice.
  waiting: { parts: 1, loop: 3, rest: 0, draw: ([line], width, middle, share) => {
    const dip = bell(share - 0.3, 0.07) + bell(share - 0.5, 0.07);
    line(0, width, (x) => bump(x, middle, width * BREAK, middle * (0.92 - 0.34 * dip)));
  } },
  // The end breaks off and falls.
  failed: { parts: 2, once: 1300, rest: 1, draw: ([line, end], width, middle, share) => {
    const flat = () => [middle - LINE, middle + LINE];
    const fall = clamp((share - 0.35) / 0.65, 0, 1) ** 2;
    line(0, width * BREAK, flat);
    end(width * BREAK, width, flat);
    end.path.style.transformOrigin = `${width * BREAK}px ${middle}px`;
    end.path.style.transform = `translateY(${middle * 1.6 * fall}px) rotate(${3 * fall}deg)`;
    end.path.style.opacity = 1 - fall;
  } },
  // One last bump, then it is flat.
  finished: { parts: 1, once: 2200, rest: 1, draw: ([line], width, middle, share) => {
    const height = middle * 0.5 * (1 - smooth(0.35, 1, share));
    line(0, width, (x) => bump(x, middle, mix(-0.1, 0.95, easeOut(share)) * width, height));
  } },
  // The line opens a gap.
  paused: { parts: 2, once: 900, rest: 1, draw: ([before, after], width, middle, share) => {
    const flat = () => [middle - LINE, middle + LINE];
    // Before it opens, the parts overlap, so that no seam shows.
    const gap = mix(-1, 26, smooth(0.3, 1, share));
    before(0, width * BREAK - gap, flat);
    after(width * BREAK + gap, width, flat);
  } },
};

function drawTrace(row) {
  const svg = row.querySelector(".trace");
  const trace = TRACES[row.dataset.trace];
  const lines = addPaths(svg, trace.parts).map((path) => Object.assign((from, to, edges) => {
    path.setAttribute("d", band(range(from, to, 5), edges));
  }, { path }));
  let share = trace.loop || isStill() ? trace.rest : 0;
  const draw = () => trace.draw(lines, svg.clientWidth, svg.clientHeight / 2, share);
  new ResizeObserver(draw).observe(svg);

  if (trace.loop) {
    moveInView(row, (seconds) => {
      share = (share + seconds / trace.loop) % 1;
      draw();
    });
    return;
  }
  let isRunning = false;
  function run() {
    if (isRunning) return;
    isRunning = true;
    animate(trace.once, (passed) => {
      share = passed;
      draw();
    }, () => { isRunning = false; });
  }
  row.addEventListener("pointerenter", () => { if (!isStill()) run(); });
  onceInView(row, 1, run);
}

// The notification: it slides in, and the number in the Dock goes up

function playNotice(dock) {
  if (isStill()) return;
  const badge = dock.querySelector(".badge");
  dock.classList.add("before");
  badge.textContent = "1";
  onceInView(dock, 0.6, () => {
    dock.classList.remove("before");
    setTimeout(() => {
      badge.textContent = "2";
      if (!isStill()) badge.animate({ scale: [1, 1.22, 1] }, { duration: 320, easing: "ease-out" });
    }, isStill() ? 0 : 750);
  });
}

// The pointer moves to a terminal, and its card opens

function playCard(hover) {
  if (isStill()) return;
  hover.classList.add("before");
  onceInView(hover, 0.6, () => hover.classList.remove("before"));
}

// The window that changes its width. There is a picture from the app every 50 points.

const NARROWEST = 380;
const STEP = 50;

function makeResizable(stage, label) {
  const frame = stage.querySelector(".frame");
  const grip = stage.querySelector(".grip");
  const output = label.querySelector("output");
  const narrowPage = matchMedia("(max-width: 760px)");
  const pictures = new Map();
  let widest;
  let width;
  let stop = () => {};

  const snap = (value) => NARROWEST + STEP * Math.round((clamp(value, NARROWEST, widest) - NARROWEST) / STEP);

  function show(value) {
    width = clamp(value, NARROWEST, widest);
    const shown = snap(width);
    frame.style.width = `${(width / widest) * 100}%`;
    grip.style.left = frame.style.width;
    if (pictures.has(shown) && isLoaded(pictures.get(shown))) {
      pictures.forEach((picture, at) => picture.classList.toggle("shown", at === shown));
    }
    output.textContent = `${shown} points wide.`;
    grip.setAttribute("aria-valuenow", shown);
    grip.setAttribute("aria-valuetext", `${shown} points`);
  }

  function moveTo(goal, duration, done) {
    stop();
    const from = width;
    stop = animate(duration, (share) => show(mix(from, goal, smooth(0, 1, share))), done);
  }

  function load() {
    for (let at = NARROWEST; at <= widest; at += STEP) {
      if (pictures.has(at)) continue;
      const image = addPicture(frame, `width-${at}`);
      image.addEventListener("load", () => { if (snap(width) === at) show(width); });
      pictures.set(at, image);
    }
  }

  function measure() {
    widest = narrowPage.matches ? 880 : 1180;
    grip.setAttribute("aria-valuemin", NARROWEST);
    grip.setAttribute("aria-valuemax", widest);
    show(width ?? widest);
  }

  /** Through the three layouts and back, until somebody takes the grip. */
  function play() {
    const stops = [[730, 1500], [480, 1100], [widest, 1700]];
    (function next() {
      if (!stops.length || isStill()) return;
      const [goal, duration] = stops.shift();
      const wait = setTimeout(() => moveTo(goal, duration, next), 900);
      stop = () => clearTimeout(wait);
    })();
  }

  grip.addEventListener("pointerdown", (event) => {
    stop();
    grip.setPointerCapture(event.pointerId);
    const start = { x: event.clientX, width };
    const move = ({ clientX }) => show(start.width + ((clientX - start.x) / stage.clientWidth) * widest);
    grip.addEventListener("pointermove", move);
    grip.addEventListener("lostpointercapture", () => {
      grip.removeEventListener("pointermove", move);
      moveTo(snap(width), 150);
    }, { once: true });
  });
  grip.addEventListener("keydown", (event) => {
    const goal = {
      ArrowLeft: snap(width) - STEP, ArrowDown: snap(width) - STEP,
      ArrowRight: snap(width) + STEP, ArrowUp: snap(width) + STEP,
      Home: NARROWEST, End: widest,
    }[event.key];
    if (goal === undefined) return;
    event.preventDefault();
    stop();
    show(goal);
  });

  grip.hidden = false;
  label.hidden = false;
  stage.classList.add("resizable");
  measure();
  narrowPage.addEventListener("change", () => {
    stop();
    measure();
    if (pictures.size) load();
  });
  new IntersectionObserver((entries, observer) => {
    if (!entries.some((entry) => entry.isIntersecting)) return;
    observer.disconnect();
    load();
  }, { rootMargin: "900px" }).observe(stage);
  onceInView(stage, 0.6, play);
}

// The lines that close into the last section, as far as the page is scrolled

function drawDusk(dusk) {
  const paths = addPaths(dusk.querySelector(".lines"), LINES);
  let drawn;
  function draw() {
    const { clientWidth: width, clientHeight: height } = dusk;
    const passed = clamp((innerHeight - dusk.getBoundingClientRect().top) / (innerHeight * 0.75 + height * 0.25), 0, 1);
    const closed = isStill() ? 1 : passed;
    const state = `${closed.toFixed(3)} ${width} ${height}`;
    if (state === drawn) return;
    drawn = state;
    const unit = height * 1.25;
    const shift = (width * mix(0.25, 0.68, closed)) / unit - 0.51;
    paths.forEach((path, index) => {
      const thickness = mix(0.06, 0.5, index / (LINES - 1)) * mix(0.3, 1, closed);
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
  }
  new ResizeObserver(draw).observe(dusk);
  whenStillChanges.push(draw);
  moveInView(dusk, draw);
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

updateStill();
offerPause(document.getElementById("motion"));
drawField(document.getElementById("field"));
document.querySelectorAll("[data-trace]").forEach(drawTrace);
playNotice(document.querySelector(".dock"));
playCard(document.querySelector(".hover"));
makeResizable(document.getElementById("stage"), document.getElementById("width"));
drawDusk(document.getElementById("dusk"));
offerCopy(document.getElementById("copy"));

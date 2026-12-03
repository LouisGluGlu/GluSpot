import { useEffect, useRef } from "react";
import { ASSET, CAT } from "./data.js";
import { useInView } from "./lib/motion.js";

/*
 * The app's loading mark, ported from apple/GluSpot/UI/CatArt.swift (itself Android's CatLoader):
 * same shapes and timings. The canvas runs only while it is on screen and motion is allowed.
 */

function useCanvasLoop(draw, running) {
  const [host, visible] = useInView({ rootMargin: "80px" });
  const paint = useRef(draw);
  paint.current = draw;
  useEffect(() => {
    const canvas = host.current;
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    const fit = () => {
      const ratio = Math.min(2, window.devicePixelRatio || 1), box = canvas.getBoundingClientRect();
      canvas.width = Math.max(1, Math.round(box.width * ratio));
      canvas.height = Math.max(1, Math.round(box.height * ratio));
    };
    fit();
    let frame = 0;
    const start = performance.now();
    const tick = now => {
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.clearRect(0, 0, canvas.width, canvas.height);
      paint.current(ctx, canvas.width, canvas.height, (now - start) / 1000);
      if (running && visible) frame = requestAnimationFrame(tick);
    };
    tick(start);
    const observer = new ResizeObserver(() => { fit(); if (!(running && visible)) tick(start); });
    observer.observe(canvas);
    return () => { cancelAnimationFrame(frame); observer.disconnect(); };
  }, [running, visible]);
  return host;
}

/** The loading mark: two eyeballs and a striped tail going round, the tail stretching and gathering. */
export function CatLoader({ running = true, className = "", label = "正在加载" }) {
  const host = useCanvasLoop((g, w, h, t) => {
    const d = Math.min(w, h), cx = w / 2, cy = h / 2, ring = d * 0.34;
    const turn = (t % 1.8) / 1.8 * 360;
    const cycles = t / 1.3, n = Math.floor(cycles), f = cycles - n, grow = 176;
    const ease = x => x * x * (3 - 2 * x);
    const [off, sweep] = f < 0.5 ? [n * grow, 34 + grow * ease(f * 2)] : [n * grow + grow * ease((f - 0.5) * 2), 34 + grow - grow * ease((f - 0.5) * 2)];
    const start = (turn + off) % 360, rad = a => a * Math.PI / 180, tail = d * 0.15;
    const arc = (from, by, colour, cap) => {
      g.beginPath(); g.arc(cx, cy, ring, rad(from), rad(from + by));
      g.strokeStyle = colour; g.lineWidth = tail; g.lineCap = cap; g.stroke();
    };
    arc(start, sweep, CAT.orange, "round");
    for (const k of [0.38, 0.68]) arc(start + sweep * k, 8, CAT.stripe, "butt");
    const tip = start + sweep;
    for (const gap of [28, 60]) {
      const a = rad(tip + gap), x = cx + ring * Math.cos(a), y = cy + ring * Math.sin(a), r = d * 0.12;
      g.beginPath(); g.arc(x, y, r, 0, Math.PI * 2); g.fillStyle = CAT.cream; g.fill();
      const ahead = rad(tip + gap + 90);
      g.beginPath(); g.arc(x + r * 0.32 * Math.cos(ahead), y + r * 0.32 * Math.sin(ahead), r * 0.52, 0, Math.PI * 2); g.fillStyle = CAT.pupil; g.fill();
    }
  }, running);
  return <canvas ref={host} className={`cat-loader ${className}`} role="img" aria-label={label} />;
}

/** The shared app icon: the cat over the wordmark on black, cut to the platform's rounded square. */
export function AppIcon({ size = 56, className = "", alt = "" }) {
  return <img className={`app-icon ${className}`} src={`${ASSET}icon.png`} width={size} height={size} alt={alt} />;
}

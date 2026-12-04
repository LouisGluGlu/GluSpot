import { useLayoutEffect, useRef, useState } from "react";
import { ArrowCounterClockwise, ArrowsOutSimple, Check, Minus, SlidersHorizontal, Sparkle, Trash } from "@phosphor-icons/react";
import { ASSET, SONGS } from "./data.js";
import { Cover } from "./Phone.jsx";

/*
 * 首页卡片 (6.53): cards resize up to the full width and 4 rows high (a one-column card stops
 * at 2), the others slide into the space, and an undone delete flies its covers back out of
 * the trash. Web redraw over the three showcase covers; nothing here talks to a service.
 */

const CARDS = [
  { id: "daily", title: "每日推荐", short: "每天 6:00 更新", long: "根据你的口味，每天 6:00 更新", c: ["#ff5c7a", "#b0306e"], w: 2, h: 1 },
  { id: "roam", title: "漫游", short: "猜你喜欢", long: "风格：猜你喜欢", c: ["#3a7bd5", "#1b2a6b"], w: 1, h: 1 },
  { id: "songs", title: "歌曲排行榜", short: "综合排名", long: "多平台综合排名，每首标出在各平台的名次", c: ["#ff7a45", "#c2185b"], w: 1, h: 2 },
  { id: "pinned", title: "演示歌单", short: "置顶歌单", long: "置顶歌单 · 3 首", pinned: true, w: 2, h: 1 },
  { id: "artists", title: "歌手排行榜", short: "综合排名", long: "多平台综合排名的歌手名单", c: ["#7b4bff", "#2b1f7a"], w: 1, h: 1 },
  { id: "recent", title: "最近播放", short: "3 首", long: "播放过的歌曲将显示在这里", c: ["#2f3a40", "#14191c"], w: 2, h: 1 },
];
const SIZES = [[1, 1], [2, 1], [2, 2], [1, 2], [4, 2], [3, 3], [4, 4]];

function allowed(cols) {
  return SIZES.filter(([w, h]) => w <= cols && (w > 1 || h <= 2));
}

/** Records every card's box before a change and slides each one from there after it. */
function useFlip(host) {
  const before = useRef(null);
  const snap = () => {
    const boxes = new Map();
    host.current?.querySelectorAll("[data-card]").forEach(node => boxes.set(node.dataset.card, node.getBoundingClientRect()));
    before.current = boxes;
  };
  useLayoutEffect(() => {
    const boxes = before.current;
    before.current = null;
    if (!boxes || window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    host.current?.querySelectorAll("[data-card]").forEach(node => {
      const from = boxes.get(node.dataset.card), to = node.getBoundingClientRect();
      if (!from) { node.animate([{ opacity: 0, transform: "scale(.85)" }, { opacity: 1, transform: "none" }], { duration: 380, easing: "cubic-bezier(.2,.8,.2,1)" }); return; }
      const dx = from.left - to.left, dy = from.top - to.top, sx = from.width / to.width, sy = from.height / to.height;
      if (Math.abs(dx) < 1 && Math.abs(dy) < 1 && Math.abs(sx - 1) < .01 && Math.abs(sy - 1) < .01) return;
      node.animate([{ transformOrigin: "0 0", transform: `translate(${dx}px,${dy}px) scale(${sx},${sy})` }, { transformOrigin: "0 0", transform: "none" }],
        { duration: 520, easing: "cubic-bezier(.2,.9,.25,1)" });
    });
  });
  return snap;
}

function Card({ card, editing, cols, onResize, onRemove, returning }) {
  const w = Math.min(card.w, cols), h = card.w > 1 || card.h <= 2 ? card.h : 2;
  const size = w * h, covers = Math.min(SONGS.length, Math.max(1, w + h - 1));
  const style = { gridColumn: `span ${w}`, gridRow: `span ${h}`, "--c1": card.c?.[0], "--c2": card.c?.[1], "--fs": `${14 + Math.min(size, 6) * 1.6}px` };
  if (returning) return <div data-card={card.id} className="hcard placeholder" style={style} aria-label={`${card.title}正在撤回`} />;
  const vertical = card.pinned && h > w;
  return <article data-card={card.id} className={`hcard${card.pinned ? " pinned" : ""}${vertical ? " vertical" : ""}${h > 1 ? " tall" : ""}`} style={style}>
    {card.pinned && <img className="blur" src={`${ASSET}${SONGS[0].cover}`} alt="" />}
    {card.pinned
      ? <><Cover song={SONGS[0]} className="pin-cover" /><span className="txt"><small>{card.short}</small><b>{card.title}</b>{size > 2 && <small>{card.long}</small>}</span></>
      : <><span className="txt"><b>{card.title}</b><small>{h > 1 || w > 2 ? card.long : card.short}</small></span>
        <span className="stack">{SONGS.slice(0, covers).map((song, i) => <Cover key={song.tone} song={song} className={`s${i}`} />)}</span></>}
    {editing && <>
      <button type="button" className="remove" aria-label={`移除${card.title}`} onClick={() => onRemove(card.id)}><Minus size={14} weight="bold" /></button>
      <button type="button" className="resize" aria-label={`调整${card.title}大小，当前 ${w}×${h}`} onClick={() => onResize(card.id)}><ArrowsOutSimple size={14} weight="bold" /></button>
    </>}
  </article>;
}

export function HomeGrid() {
  const [cards, setCards] = useState(CARDS);
  const [cols, setCols] = useState(() => window.matchMedia("(max-width: 640px)").matches ? 2 : 4);
  const [editing, setEditing] = useState(false);
  const [removed, setRemoved] = useState(null);
  const [returning, setReturning] = useState(null);
  const [flight, setFlight] = useState(true);
  const host = useRef(null), stage = useRef(null), trash = useRef(null);
  const snap = useFlip(host);

  const change = next => { snap(); next(); };
  const resize = id => change(() => setCards(list => list.map(card => {
    if (card.id !== id) return card;
    const options = allowed(cols), at = options.findIndex(([w, h]) => w === Math.min(card.w, cols) && h === card.h);
    const [w, h] = options[(at + 1) % options.length];
    return { ...card, w, h };
  })));
  const remove = id => change(() => {
    const index = cards.findIndex(card => card.id === id);
    if (index < 0) return;
    setRemoved({ card: cards[index], index });
    setCards(cards.filter(card => card.id !== id));
  });
  const undo = () => {
    if (!removed) return;
    const { card, index } = removed;
    setRemoved(null);
    const still = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    change(() => {
      setCards(list => [...list.slice(0, index), card, ...list.slice(index)]);
      if (flight && !still) setReturning(card.id);
    });
  };
  const pickCols = next => change(() => setCols(next));

  // The covers come back out of the trash one by one; the first to land brings the card.
  useLayoutEffect(() => {
    if (!returning) return;
    const slot = host.current?.querySelector(`[data-card="${returning}"]`), bin = trash.current, box = stage.current;
    if (!slot || !bin || !box) { setReturning(null); return; }
    const origin = box.getBoundingClientRect(), from = bin.getBoundingClientRect(), to = slot.getBoundingClientRect();
    const flyers = SONGS.map((song, i) => {
      const img = document.createElement("img");
      img.src = `${ASSET}${song.cover}`;
      img.className = "flyer";
      const size = Math.min(72, to.height * .6);
      Object.assign(img.style, { width: `${size}px`, height: `${size}px`, left: `${from.left - origin.left + from.width / 2 - size / 2}px`, top: `${from.top - origin.top}px` });
      box.appendChild(img);
      const dx = to.left - from.left + to.width / 2 - from.width / 2 + (i - 1) * 14, dy = to.top - from.top + to.height / 2 - size / 2;
      return img.animate([
        { transform: "translate(0,0) scale(.3) rotate(-20deg)", opacity: 0 },
        { transform: `translate(${dx * .5}px,${dy * .5 - 120}px) scale(1) rotate(8deg)`, opacity: 1, offset: .55 },
        { transform: `translate(${dx}px,${dy}px) scale(.9) rotate(0)`, opacity: 1 },
      ], { duration: 820, delay: 260 + i * 140, easing: "cubic-bezier(.3,.7,.3,1)", fill: "both" });
    });
    let done = false;
    const land = () => { if (done) return; done = true; snap(); setReturning(null); };
    flyers[0].finished.then(land).catch(land);
    Promise.allSettled(flyers.map(f => f.finished)).then(() => flyers.forEach(f => f.effect.target.remove()));
    return () => flyers.forEach(f => { f.cancel(); f.effect.target.remove(); });
  }, [returning]);

  return <div ref={stage} className={`home-demo${editing ? " editing" : ""}`}>
    <div className="home-demo-bar">
      <div className="seg small" role="group" aria-label="列数">
        {[4, 3, 2].map(n => <button key={n} type="button" aria-pressed={cols === n} onClick={() => pickCols(n)}>{n} 列</button>)}
      </div>
      <button type="button" className="action-pill" aria-pressed={editing} onClick={() => setEditing(v => !v)}>
        {editing ? <Check size={15} weight="bold" /> : <SlidersHorizontal size={15} />}
        <span>{editing ? "完成编辑" : "编辑首页"}</span>
      </button>
      <button type="button" className="action-pill push-right" aria-pressed={flight} onClick={() => setFlight(v => !v)}>
        <Sparkle size={15} weight={flight ? "fill" : "regular"} />
        <span>撤回飞回动画</span>
      </button>
    </div>
    <div ref={host} className="home-cards" style={{ "--cols": cols }}>
      {cards.map(card => <Card key={card.id} card={card} cols={cols} editing={editing} returning={returning === card.id} onResize={resize} onRemove={remove} />)}
    </div>
    <div className={`undo-bar${removed || returning ? " show" : ""}`} aria-live="polite">
      <span ref={trash} className={`bin${returning ? " open" : ""}`}><Trash size={22} weight="fill" /></span>
      {removed && <><span>已移除「{removed.card.title}」</span><button type="button" onClick={undo}><ArrowCounterClockwise size={16} weight="bold" />撤回</button></>}
    </div>
    <p className="demo-note">{editing ? "点卡片右下角换大小，左上角移除；移除后点「撤回」。" : "点「编辑首页」开始排列。"} · 网页示意</p>
  </div>;
}

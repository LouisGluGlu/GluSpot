import { useLayoutEffect, useRef, useState } from "react";
import {
  CaretDown, DotsThree, Heart, House, MagnifyingGlass, Pause, Play, Playlist,
  Queue, ShareNetwork, SkipBack, SkipForward, SquaresFour, Translate, UserCircle,
} from "@phosphor-icons/react";
import { ASSET, SONGS, coverAlt } from "./data.js";

/*
 * Web redraws of the new GluSpot interface (iOS / Android / SwiftUI Mac), built from the
 * SwiftUI source: RootView (floating tabs + play bar), HomePage (feature cards), PlayerPage
 * and LyricView. They are illustrations, labelled as such wherever they appear.
 */

/** Lays out a fixed-size design (`w` x `h`) and scales it to the width it is given. */
export function Fit({ w, h, className = "", children, label }) {
  const host = useRef(null);
  const [k, setK] = useState(1);
  useLayoutEffect(() => {
    const node = host.current;
    if (!node) return;
    const observer = new ResizeObserver(([entry]) => setK(entry.contentRect.width / w));
    observer.observe(node);
    return () => observer.disconnect();
  }, [w]);
  return <div ref={host} className={`fit ${className}`} style={{ aspectRatio: `${w} / ${h}` }} role={label ? "img" : undefined} aria-label={label}>
    <div className="fit-inner" style={{ width: w, height: h, transform: `scale(${k})` }}>{children}</div>
  </div>;
}

export const Cover = ({ song, className = "", alt = "" }) =>
  <img className={`cover ${className}`} src={`${ASSET}${song.cover}`} alt={alt} draggable="false" />;

/* ---------- Backgrounds: 纯色 / 灵动, with 随副歌变色 (the sea level) on 纯色 ---------- */
export const CHORUS_LOOP = 12;
export const chorusOn = seconds => seconds % CHORUS_LOOP >= CHORUS_LOOP / 2;

export function Backdrop({ song, mode, seconds = 0 }) {
  const turned = mode === "sea" && chorusOn(seconds);
  return <div className={`backdrop ${mode}`} style={{ "--a": song.sea[0], "--b": song.sea[1], "--glow": song.glow }} aria-hidden="true">
    {mode === "flow"
      ? <><img src={`${ASSET}${song.cover}`} alt="" /><img src={`${ASSET}${song.cover}`} alt="" /><i /></>
      : <><span className="fill" /><span key={`${song.tone}-${turned}`} className={`fill${turned ? " turned" : ""}${mode === "sea" ? " sweep" : ""}`} /></>}
  </div>;
}

/* ---------- Word-by-word lyrics ---------- */
export const LINE_SECONDS = 3.4;

function Words({ text, progress }) {
  const words = text.split(/(\s+)/);
  const total = text.replace(/\s/g, "").length || 1;
  let before = 0;
  return words.map((word, i) => {
    if (/^\s+$/.test(word)) return word;
    const p = Math.min(1, Math.max(0, (progress * total - before) / word.length));
    before += word.length;
    return <span key={i} className="word" style={{ "--p": `${(p * 100).toFixed(1)}%` }}>{word}</span>;
  });
}

/** `look`: the app's 歌词字体 sheet — weight (400-900), scale, center, blur. */
export function Lyrics({ song, seconds, translated = true, className = "", look = {}, onSeek }) {
  const lines = song.lyrics;
  if (!lines.length) return <div className={`lyrics empty ${className}`}><p>演示不提供这首歌的歌词</p></div>;
  const at = seconds / LINE_SECONDS, current = Math.floor(at) % lines.length, progress = Math.min(1, (at % 1) / 0.82);
  const { weight = 700, scale = 1, center = false, blur = true, translationScale = 1 } = look;
  return <div className={`lyrics${center ? " center" : ""}${blur ? " blurred" : ""} ${className}`}
    style={{ "--line": current, "--lw": weight, "--ls": scale, "--lt": translationScale }}>
    <ol>
      {lines.map(([text, translation], i) => {
        const distance = i - current;
        const content = <>
          <span className="orig">{distance === 0 ? <Words text={text} progress={progress} /> : text}</span>
          {translated && <span className="trans">{translation}</span>}
        </>;
        return <li key={i} className={distance === 0 ? "now" : distance < 0 ? "past" : "next"} style={{ "--d": Math.abs(distance) }}>
          {onSeek
            ? <button type="button" onClick={() => onSeek(i)} aria-label={`跳到第 ${i + 1} 句`}>{content}</button>
            : content}
        </li>;
      })}
    </ol>
  </div>;
}

/* ---------- Phone chrome ---------- */
function StatusBar() {
  return <div className="status-bar" aria-hidden="true">
    <b>9:41</b><span className="island-pill" /><span className="status-icons"><i /><i /><i /></span>
  </div>;
}

export const TABS = [["推荐", House], ["歌单", Playlist], ["搜索", MagnifyingGlass], ["我的", UserCircle]];

export function TabBar({ active = 0, folded = false }) {
  const Icon = TABS[active][1];
  return <div className={`tab-bar glass${folded ? " folded" : ""}`} style={{ "--at": active }}>
    <span className="lens" />
    {TABS.map(([label, TabIcon], i) => <span key={label} className={i === active ? "on" : ""}><TabIcon size={22} weight="fill" /><small>{label}</small></span>)}
    <span className="fold-icon"><Icon size={22} weight="fill" /></span>
  </div>;
}

export function PlayBar({ song, playing = true, folded = false }) {
  return <div className={`play-bar glass${folded ? " folded" : ""}`}>
    <Cover song={song} />
    <span className="meta"><b>{song.title}</b><small>{song.artist}</small></span>
    {playing ? <Pause size={22} weight="fill" /> : <Play size={22} weight="fill" />}
    <SkipForward size={22} weight="fill" />
  </div>;
}

/* ---------- 推荐: the home page ---------- */
function Stack({ songs }) {
  return <span className="stack">{songs.map((song, i) => <Cover key={song.tone} song={song} className={`s${i}`} />)}</span>;
}

export function HomeScreen({ song, folded = false }) {
  const others = [song, ...SONGS.filter(s => s !== song)];
  return <div className="screen home-screen" style={{ "--tint": song.glow }}>
    <StatusBar />
    <div className="home-scroll">
      <header className="home-head"><h4>晚上好</h4><span className="glass round"><SquaresFour size={20} /></span></header>
      <div className="home-grid">
        <article className="feature wide" style={{ "--c1": "#ff5c7a", "--c2": "#b0306e" }}>
          <b>每日推荐</b><small>根据你的口味，每天 6:00 更新</small><Stack songs={others} />
        </article>
        <article className="feature tall" style={{ "--c1": "#3a7bd5", "--c2": "#1b2a6b" }}>
          <b>漫游</b><small>风格：猜你喜欢</small><Stack songs={others.slice(1)} />
        </article>
        <article className="feature tall" style={{ "--c1": "#ff7a45", "--c2": "#c2185b" }}>
          <b>歌曲排行榜</b><small>多平台综合排名</small><Stack songs={others.slice(0, 2)} />
        </article>
        <article className="feature wide short" style={{ "--c1": "#7b4bff", "--c2": "#2b1f7a" }}>
          <b>歌手排行榜</b><small>多平台综合排名</small>
        </article>
      </div>
      <h5>推荐歌单</h5>
      <div className="home-row">{others.map(item => <span key={item.tone}><Cover song={item} /><small>{item.album}</small></span>)}</div>
    </div>
    <div className="bars"><PlayBar song={song} folded={folded} /><TabBar folded={folded} /></div>
  </div>;
}

/* ---------- The player page: cover, or lyrics with the cover tucked into the song row ---------- */
export function PlayerScreen({ song, lyricMode = false, background = "sea", seconds = 0, playing = true, translated = true }) {
  const elapsed = 42 + Math.floor(seconds), length = 184;
  const clock = s => `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
  return <div className={`screen player-screen${lyricMode ? " lyric-mode" : ""}`}>
    <Backdrop song={song} mode={background} seconds={seconds} />
    <StatusBar />
    <span className="grabber glass round"><CaretDown size={18} weight="bold" /></span>
    <Cover song={song} className="player-cover" alt={coverAlt(song)} />
    <div className="player-meta"><b>{song.title}</b><small>{song.artist}</small></div>
    <span className="player-actions"><Heart size={22} weight="fill" /><DotsThree size={24} weight="bold" /></span>
    <Lyrics song={song} seconds={seconds} translated={translated} className="player-lyrics" />
    <div className="player-controls">
      <div className="seek"><span style={{ "--at": `${(elapsed % length) / length * 100}%` }} /><small>{clock(elapsed % length)}</small><small>-{clock(length - (elapsed % length))}</small></div>
      <div className="transport"><SkipBack size={30} weight="fill" />{playing ? <Pause size={40} weight="fill" /> : <Play size={40} weight="fill" />}<SkipForward size={30} weight="fill" /></div>
      <div className="extras"><Translate size={20} /><ShareNetwork size={20} /><Queue size={20} /></div>
    </div>
  </div>;
}

export function Phone({ children, className = "", label }) {
  return <div className={`phone ${className}`} role="img" aria-label={label}>
    <Fit w={390} h={844}><div className="phone-glass">{children}</div></Fit>
  </div>;
}

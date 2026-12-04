import { useState } from "react";
import { Pause, Play, SkipForward } from "@phosphor-icons/react";
import { ASSET, SONGS } from "./data.js";
import { CHORUS_LOOP, Cover, Fit, LINE_SECONDS, chorusOn } from "./Phone.jsx";
import { useClock, useNarrow } from "./lib/motion.js";

/*
 * Authentic web redraw of the SwiftUI Mac island (MacIsland.swift, 6.53):
 * - Anchored flush at top: 0 with square top corners; springs cleanly between compact and expanded.
 * - 玻璃 (glass): solid theme face fading smoothly at the bottom into clear Liquid Glass with a bottom rim.
 * - 纯色 (solid): hairline black top edge fading in top 10% into full opaque chorus-reactive colour, no glass rim.
 * - 有刘海时支持刘海歌词块：岛左 / 岛下（并入岛体下方一行）/ 岛右.
 * - Ripple light from cover on song change & press ring on Play/Pause.
 */
const BLOCK_SIDES = [["left", "岛左"], ["below", "岛下"], ["right", "岛右"]];

export function MacIsland({ motion }) {
  const [song, setSong] = useState(0);
  const [open, setOpen] = useState(true);
  const [look, setLook] = useState("glass");
  const [theme, setTheme] = useState("flow");
  const [notch, setNotch] = useState(true);
  const [blockSide, setBlockSide] = useState("below");
  const [playing, setPlaying] = useState(true);
  const [ripple, setRipple] = useState(null);
  const [host, seconds] = useClock(motion && playing);
  const narrow = useNarrow();

  const item = SONGS[song];
  const lines = item.lyrics.length ? item.lyrics : [["", ""]];
  const at = Math.floor(seconds / LINE_SECONDS) % lines.length;
  const row = offset => lines[(at + offset + lines.length) % lines.length][0];
  const currentLine = item.lyrics.length ? row(0) : item.title;
  const colour = chorusOn(seconds) ? item.sea[1] : item.sea[0];
  const blackTop = theme === "flow";
  const mergedBelow = notch && !open && blockSide === "below";
  const sideBlock = notch && !open && (blockSide === "left" || blockSide === "right") ? blockSide : null;

  const triggerRipple = kind => setRipple({ kind, id: Date.now() + Math.random() });
  const pickSong = i => {
    setSong(i);
    triggerRipple("cover");
  };
  const nextSong = event => {
    event.stopPropagation();
    pickSong((song + 1) % SONGS.length);
  };
  const togglePlay = event => {
    event.stopPropagation();
    setPlaying(v => !v);
    triggerRipple("play");
  };

  const style = { "--solid": colour, "--glow": item.glow };
  return <div ref={host} className="mac-demo">
    <Fit w={narrow ? 560 : 1180} h={narrow ? 340 : 460} className={`mac-screen${narrow ? " narrow" : ""}`}>
      <img className="wallpaper" src={`${ASSET}hero-wallpaper.jpg`} alt="" />
      <div className="menu-bar">
        <span><b>GluSpot</b><i>文件</i><i>编辑</i><i>显示</i><i>播放</i><i>窗口</i></span>
        <span><span className="menu-item"><Cover song={item} /></span><i>12月3日 周四 21:30</i></span>
      </div>
      {notch && <span className="notch" aria-hidden="true" />}

      {sideBlock && <button type="button"
        className={`notch-lyric-block side-${sideBlock}`}
        onClick={() => setBlockSide(side => side === "left" ? "below" : side === "below" ? "right" : "left")}
        title="点击切换刘海歌词块位置">
        <span>{currentLine}</span>
      </button>}

      <div
        className={`mac-island ${look}${blackTop ? " black-top" : ""}${open ? " open" : ""}${notch ? " notched" : ""}${mergedBelow ? " merged-below" : ""}`}
        style={style}
        onClick={() => setOpen(v => !v)}>
        <span className="island-surface" aria-hidden="true">
          <span className="island-glass-base" />
          <span className="island-face-fill" />
          {ripple && <span key={ripple.id} className={`island-ripple from-${ripple.kind}`} />}
        </span>

        <span className="compact">
          {notch ? <>
            <span className="compact-ears">
              <span className="ear-left"><Cover song={item} /></span>
              <span className="ear-notch-gap" aria-hidden="true" />
              <span className="ear-right"><span className="eq" aria-hidden="true"><i /><i /><i /><i /></span></span>
            </span>
            <span className="compact-below-lyric">{currentLine}</span>
          </> : <>
            <Cover song={item} />
            <span className="line">{currentLine}</span>
            <span className="eq" aria-hidden="true"><i /><i /><i /><i /></span>
          </>}
        </span>

        <span className="island-card">
          <span className="island-head">
            <Cover song={item} />
            <span className="meta"><b>{item.title}</b><small>{item.artist}</small></span>
            <button type="button" className="key" tabIndex={open ? 0 : -1} onClick={togglePlay} aria-label={playing ? "暂停" : "播放"}>
              {playing ? <Pause size={18} weight="fill" /> : <Play size={18} weight="fill" />}
            </button>
            <button type="button" className="key" tabIndex={open ? 0 : -1} onClick={nextSong} aria-label="下一首"><SkipForward size={18} weight="fill" /></button>
          </span>
          {item.lyrics.length
            ? <span className="rows" key={`${song}-${at}`}><small>{row(-1)}</small><b>{row(0)}</b><small>{row(1)}</small></span>
            : <span className="rows"><b>演示不提供这首歌的歌词</b></span>}
        </span>
      </div>
    </Fit>

    <div className="mac-controls">
      <div className="seg small" role="group" aria-label="岛材质">
        <button type="button" aria-pressed={look === "glass"} onClick={() => setLook("glass")}>玻璃材质</button>
        <button type="button" aria-pressed={look === "solid"} onClick={() => setLook("solid")}>实底材质</button>
      </div>
      <div className="seg small" role="group" aria-label="岛主题">
        <button type="button" aria-pressed={theme === "flow"} onClick={() => setTheme("flow")}>灵动</button>
        <button type="button" aria-pressed={theme === "solid"} onClick={() => setTheme("solid")}>纯色</button>
      </div>
      <div className="seg small" role="group" aria-label="屏幕刘海">
        <button type="button" aria-pressed={notch} onClick={() => setNotch(true)}>有刘海</button>
        <button type="button" aria-pressed={!notch} onClick={() => setNotch(false)}>无刘海</button>
      </div>
      <div className="seg small" role="group" aria-label="岛形态">
        <button type="button" aria-pressed={open} onClick={() => setOpen(true)}>展开卡片</button>
        <button type="button" aria-pressed={!open} onClick={() => setOpen(false)}>收起顶条</button>
      </div>
      {notch && <div className="seg small" role="group" aria-label="刘海歌词块位置">
        {BLOCK_SIDES.map(([value, label]) => <button key={value} type="button" aria-pressed={blockSide === value} onClick={() => { setBlockSide(value); setOpen(false); }}>{label}</button>)}
      </div>}
      <div className="song-picks" role="group" aria-label="切换演示歌曲">
        {SONGS.map((s, i) => <button key={s.tone} type="button" aria-pressed={i === song} aria-label={`${s.artist} · ${s.title}`} onClick={() => pickSong(i)}><Cover song={s} /></button>)}
      </div>
    </div>
    <p className="demo-note">点岛体展开或收起 · 玻璃材质底沿渐变溶出液态玻璃，实底材质无玻璃边；纯色主题每 {CHORUS_LOOP / 2} 秒模拟副歌换色 · 网页示意</p>
  </div>;
}

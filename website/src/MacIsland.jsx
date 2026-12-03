import { useState } from "react";
import { Pause, Play, SkipForward } from "@phosphor-icons/react";
import { ASSET, SONGS } from "./data.js";
import { CHORUS_LOOP, Cover, Fit, LINE_SECONDS, chorusOn } from "./Phone.jsx";
import { useClock, useNarrow } from "./lib/motion.js";

/*
 * The SwiftUI Mac island (6.53), redrawn over the simulated desktop: a compact strip at the top
 * of the screen (beside the notch when there is one) that opens into a card with the song,
 * two glass keys and three lyric rows. 玻璃 / 纯色 appearances; 纯色 follows the chorus colour.
 */
export function MacIsland({ motion }) {
  const [song, setSong] = useState(0);
  const [open, setOpen] = useState(true);
  const [look, setLook] = useState("glass");
  const [notch, setNotch] = useState(true);
  const [playing, setPlaying] = useState(true);
  const [host, seconds] = useClock(motion && playing);
  const narrow = useNarrow();
  const item = SONGS[song], lines = item.lyrics.length ? item.lyrics : [["", ""]];
  const at = Math.floor(seconds / LINE_SECONDS) % lines.length;
  const row = offset => lines[(at + offset + lines.length) % lines.length][0];
  const colour = chorusOn(seconds) ? item.sea[1] : item.sea[0];
  const style = { "--solid": colour, "--glow": item.glow };
  return <div ref={host} className="mac-demo">
    <Fit w={narrow ? 560 : 1180} h={narrow ? 340 : 460} className={`mac-screen${narrow ? " narrow" : ""}`}>
      <img className="wallpaper" src={`${ASSET}desktop-wallpaper.webp`} alt="" />
      <div className="menu-bar">
        <span><b>GluSpot</b><i>文件</i><i>编辑</i><i>显示</i><i>播放</i><i>窗口</i></span>
        <span><span className="menu-item"><Cover song={item} /></span><i>12月3日 周四 21:30</i></span>
      </div>
      {notch && <span className="notch" aria-hidden="true" />}
      <div className={`mac-island ${look}${open ? " open" : ""}${notch ? " notched" : ""}`} style={style} onClick={() => setOpen(v => !v)}>
        <span className="compact">
          <Cover song={item} />
          <span className="line">{item.lyrics.length ? row(0) : item.title}</span>
          <span className="eq" aria-hidden="true"><i /><i /><i /><i /></span>
        </span>
        <span className="island-card">
          <span className="island-head">
            <Cover song={item} />
            <span className="meta"><b>{item.title}</b><small>{item.artist}</small></span>
            <button type="button" className="key" tabIndex={open ? 0 : -1} onClick={event => { event.stopPropagation(); setPlaying(v => !v); }} aria-label={playing ? "暂停" : "播放"}>
              {playing ? <Pause size={18} weight="fill" /> : <Play size={18} weight="fill" />}
            </button>
            <button type="button" className="key" tabIndex={open ? 0 : -1} onClick={event => { event.stopPropagation(); setSong(i => (i + 1) % SONGS.length); }} aria-label="下一首"><SkipForward size={18} weight="fill" /></button>
          </span>
          {item.lyrics.length
            ? <span className="rows" key={`${song}-${at}`}><small>{row(-1)}</small><b>{row(0)}</b><small>{row(1)}</small></span>
            : <span className="rows"><b>演示不提供这首歌的歌词</b></span>}
        </span>
      </div>
    </Fit>
    <div className="mac-controls">
      <div className="seg small" role="group" aria-label="岛外观">
        <button type="button" aria-pressed={look === "glass"} onClick={() => setLook("glass")}>玻璃</button>
        <button type="button" aria-pressed={look === "solid"} onClick={() => setLook("solid")}>纯色</button>
      </div>
      <button type="button" className="chip-toggle" aria-pressed={notch} onClick={() => setNotch(v => !v)}>刘海{notch ? "：开" : "：关"}</button>
      <button type="button" className="chip-toggle" aria-pressed={open} onClick={() => setOpen(v => !v)}>{open ? "收起" : "展开"}</button>
      <div className="song-picks" role="group" aria-label="切换演示歌曲">
        {SONGS.map((s, i) => <button key={s.tone} type="button" aria-pressed={i === song} aria-label={`${s.artist} · ${s.title}`} onClick={() => setSong(i)}><Cover song={s} /></button>)}
      </div>
    </div>
    <p className="demo-note">点岛展开或收起 · 纯色外观每 {CHORUS_LOOP / 2} 秒模拟一次副歌变色 · 网页示意，模拟桌面为生成插画</p>
  </div>;
}

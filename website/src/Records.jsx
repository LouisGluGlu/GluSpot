import { useRef, useState } from "react";
import { Pause, Play, SkipBack, SkipForward } from "@phosphor-icons/react";
import { SONGS, coverAlt } from "./data.js";
import { Cover } from "./Phone.jsx";
import { useInView } from "./lib/motion.js";
import { allPlatformsAt, RECORDS_VERSION } from "./releases.js";

const formats = [
  ["vinyl", "黑胶", "唱片从纸套滑到唱盘上，唱针落下。切歌时，下一张封套跟着换上来。"],
  ["cd", "CD", "透明盒盖翻开，露出银色碟片。在应用里，还能调节盒子的深浅。"],
  ["sleeves", "排列封面", "喜欢看完整的封面？把队列排成一列，左右翻动，挑出下一首。"],
];

function Tonearm() {
  return <svg className="deck-arm" viewBox="0 0 120 300" aria-hidden="true">
    <defs>
      <linearGradient id="arm-steel">
        <stop stopColor="#575052" /><stop offset=".24" stopColor="#eee6d4" />
        <stop offset=".52" stopColor="#aba9a5" /><stop offset="1" stopColor="#454244" />
      </linearGradient>
    </defs>
    <circle cx="84" cy="50" r="30" fill="#111" stroke="#71665a" strokeWidth="2" />
    <path d="M84 8v188q0 18-14 30l-42 36" stroke="#141214" strokeWidth="15" fill="none" />
    <path d="M84 8v188q0 18-14 30l-42 36" stroke="url(#arm-steel)" strokeWidth="12" fill="none" />
    <path d="M81 8v188q0 18-14 30l-42 36" stroke="#fff9ec" strokeWidth="2" fill="none" />
    <rect x="68" y="1" width="32" height="26" rx="4" fill="url(#arm-steel)" />
    <circle cx="84" cy="50" r="19" fill="url(#arm-steel)" />
    <circle cx="84" cy="50" r="12" fill="#38383a" stroke="#181819" />
    <g transform="rotate(49 31 261)">
      <rect x="18" y="235" width="26" height="48" rx="4" fill="#1d1d20" stroke="#63636a" />
      <path d="M21 274h20" stroke="#f2a053" strokeWidth="8" />
    </g>
  </svg>;
}

export function Records({ motion, releases, songIndex, setSongIndex }) {
  const [format, setFormat] = useState("vinyl");
  const [playing, setPlaying] = useState(true);
  const [stage, visible] = useInView();
  const start = useRef(null);
  const song = SONGS[songIndex];
  const spinning = playing && motion && visible;
  const move = direction => setSongIndex(i => (i + direction + SONGS.length) % SONGS.length);
  const released = allPlatformsAt(releases, RECORDS_VERSION);
  return <section id="records" className="section records" aria-labelledby="records-title">
    <div className="shell">
      <div className="deck-heading" data-rv>
        <div>
          <span className="eyebrow">GluSpot {RECORDS_VERSION} · {released ? "唱片选项" : "新版预览"}</span>
          <h2 id="records-title">给队列换张唱片。</h2>
        </div>
        <p>从搜索结果打开一张专辑，或在歌单底部翻看常听的唱片。进入沉浸列表，选一款喜欢的样式，试试切歌。</p>
      </div>
      <div className="deck" ref={stage} style={{ "--deck-light": song.glow, "--deck-ink": song.sea[0] }}>
        <div className="deck-selector">
          <div className="deck-options" role="group" aria-label="唱片样式">
            {formats.map(([key, title]) => <button type="button" key={key} aria-pressed={key === format}
              onClick={() => setFormat(key)}>{title}</button>)}
          </div>
          <p aria-live="polite">{formats.find(([key]) => key === format)[2]}</p>
          <div className="deck-list" role="group" aria-label="选择歌曲">
            {SONGS.map((item, i) => <button type="button" key={item.tone} aria-label={item.artist + " · " + item.title} aria-pressed={i === songIndex}
              onClick={() => setSongIndex(i)}>
              <Cover song={item} />
              <span><strong>{item.title}</strong><small>{item.artist}</small></span>
              <span className="deck-number" aria-hidden="true">{i === songIndex ? "●" : "0" + (i + 1)}</span>
            </button>)}
          </div>
        </div>
        <div className="deck-stage">
          <div className={`deck-art deck-${format}`} aria-label="左右滑动切歌" role="group"
            onPointerDown={e => {
              if (e.button !== 0 || !e.isPrimary) return;
              start.current = e.clientX;
              e.currentTarget.setPointerCapture(e.pointerId);
            }}
            onPointerCancel={() => { start.current = null; }}
            onPointerUp={e => {
              if (start.current === null || !e.isPrimary) return;
              const dx = e.clientX - start.current;
              start.current = null;
              if (Math.abs(dx) > 36) move(dx > 0 ? -1 : 1);
            }}>
            {format === "sleeves" ? SONGS.map((item, i) =>
              <Cover key={item.tone} song={item} alt={coverAlt(item)}
                className={`deck-sleeve pos-${(i - songIndex + SONGS.length) % SONGS.length}`} />) : <>
              <div className="deck-unit" key={format + song.tone}>
                <div className="deck-disc">
                  <div className="deck-label" style={{ animationPlayState: spinning ? "running" : "paused" }}>
                    {format === "vinyl" && <span>GluSpot</span>}
                  </div>
                </div>
                {format === "vinyl" && <Tonearm />}
              </div>
              <div className="deck-jacket" key={song.tone}><Cover song={song} alt={coverAlt(song)} /></div>
            </>}
          </div>
          <div className="deck-transport">
            <button type="button" aria-label="上一首" onClick={() => move(-1)}><SkipBack weight="fill" /></button>
            <span aria-live="polite"><b>{song.title}</b><small>{song.artist}</small></span>
            <button type="button" aria-label="下一首" onClick={() => move(1)}><SkipForward weight="fill" /></button>
          </div>
          {format === "vinyl" && motion && <button className="deck-toggle" type="button"
            aria-label={playing ? "暂停唱片转动" : "继续唱片转动"} onClick={() => setPlaying(p => !p)}>
            {playing ? <Pause weight="fill" /> : <Play weight="fill" />}
          </button>}
        </div>
      </div>
      <div className="deck-note fine">
        <span>网页示意 · 无声演示</span>
        <span>{released ? "各平台功能请参阅发行说明。" : "新版功能预览，当前下载仍为各平台公开版本。"}</span>
      </div>
      <dl className="record-features">
        <div><dt>专辑墙</dt><dd>在封面上缩放，展开整面专辑墙。选中喜欢的封面，就能回到那首歌。</dd></div>
        <div><dt>沉浸歌词</dt><dd>让歌词铺满屏幕，或保留一张清晰的封面。歌词区从封面边缘取色。</dd></div>
        <div><dt>动态封面</dt><dd>有多个视频时，优先选分辨率更高的版本。想省电时，可以切回静态封面。</dd></div>
      </dl>
    </div>
  </section>;
}

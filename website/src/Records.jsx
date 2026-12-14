import { useState } from "react";
import { Pause, Play, SkipBack, SkipForward } from "@phosphor-icons/react";
import { SONGS, coverAlt } from "./data.js";
import { AlbumPreview } from "./AlbumPreview.jsx";
import { Cover, LINE_SECONDS } from "./Phone.jsx";
import { useClock, useInView, useRecordSwipe } from "./lib/motion.js";
import { allPlatformsAt, RECORDS_VERSION } from "./releases.js";

const formats = [
  ["vinyl", "黑胶", "从纸套抽出唱片，放上唱盘。等唱针轻轻落下。"],
  ["color", "彩胶", "从封面挑一种颜色，压成一张彩胶。换首歌，看看它是什么颜色。"],
  ["cd", "CD", "摊开透明的唱片盒。左边留给封面，右边留给旋转的银色盘面。"],
  ["sleeves", "排列封面", "封面一张张排开。左右滑动，挑出下一首。"],
];

function JacketWords({ song, running, motion }) {
  const [host, seconds] = useClock(running, 24);
  const position = seconds / LINE_SECONDS;
  const [line, translation] = song.lyrics[Math.floor(position) % song.lyrics.length];
  const progress = motion ? Math.min(1, .08 + (position % 1) * 1.4) : 1;
  const words = line.split(" ");
  const split = words.length > 3 ? Math.ceil(words.length / 2) : words.length;
  const rows = [words.slice(0, split).join(" "), words.slice(split).join(" ")].filter(Boolean);
  return <span className="jacket-words" ref={host}>
    {rows.map((row, i) => <span key={i} className="jacket-ink"
      style={{ "--write": `${Math.min(1, Math.max(0, progress * rows.length - i)) * 110 - 5}%` }}>{row}</span>)}
    <small>{translation}</small>
  </span>;
}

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
  const [showWords, setShowWords] = useState(false);
  const [playing, setPlaying] = useState(true);
  const [stage, visible] = useInView();
  const song = SONGS[songIndex];
  const spinning = playing && motion && visible;
  const stylus = format === "vinyl" || format === "color";
  const words = showWords && song.lyrics.length > 0
    ? <JacketWords key={song.tone} song={song} running={spinning} motion={motion} />
    : null;
  const move = direction => setSongIndex(i => (i + direction + SONGS.length) % SONGS.length);
  const swipe = useRecordSwipe(move);
  const released = allPlatformsAt(releases, RECORDS_VERSION);
  return <section id="records" className="section records" aria-labelledby="records-title">
    <div className="shell">
      <div className="deck-heading" data-rv>
        <div>
          <span className="eyebrow">GluSpot {RECORDS_VERSION} · {released ? "沉浸列表" : "新版预览"}</span>
          <h2 id="records-title">换歌，像换唱片一样。</h2>
        </div>
        <p>轻轻一滑，换到下一张。<br />听黑胶，还是翻开 CD？</p>
      </div>
      <div className="deck" ref={stage} style={{ "--deck-light": song.glow, "--deck-ink": song.sea[0] }}>
        <div className="deck-selector">
          <div className="deck-options" role="group" aria-label="唱片样式">
            {formats.map(([key, title]) => <button type="button" key={key} aria-pressed={key === format}
              onClick={() => setFormat(key)}>{title}</button>)}
          </div>
          <p aria-live="polite">{formats.find(([key]) => key === format)[2]}</p>
          <button className="jacket-toggle" type="button" aria-pressed={!!words}
            disabled={!song.lyrics.length} onClick={() => setShowWords(v => !v)}>
            {song.lyrics.length ? "封面歌词" : "本曲无演示歌词"}<i aria-hidden="true" />
          </button>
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
          <div className={`deck-art deck-${format}`} aria-label="左右滑动切歌" role="group" {...swipe}>
            {format === "sleeves" ? SONGS.map((item, i) =>
              <div key={item.tone} className={`deck-sleeve pos-${(i - songIndex + SONGS.length) % SONGS.length}`}>
                <Cover song={item} alt={coverAlt(item)} />
                {i === songIndex && words}
              </div>) : <>
              <div className="deck-unit" key={format + song.tone}>
                <div className="deck-disc">
                  <div className="deck-label" style={{ animationPlayState: spinning ? "running" : "paused" }}>
                    {stylus ? <span>GluSpot</span> : <i className="cd-hub" />}
                  </div>
                </div>
                {stylus && <Tonearm />}
              </div>
              <div className="deck-jacket" key={song.tone}><Cover song={song} alt={coverAlt(song)} />{words}</div>
            </>}
          </div>
          <div className="deck-transport">
            <button type="button" aria-label="上一首" onClick={() => move(-1)}><SkipBack weight="fill" /></button>
            <span aria-live="polite"><b>{song.title}</b><small>{song.artist}</small></span>
            <button type="button" aria-label="下一首" onClick={() => move(1)}><SkipForward weight="fill" /></button>
          </div>
          {(format !== "sleeves" || words) && motion && <button className="deck-toggle" type="button"
            aria-label={playing ? "暂停唱片转动" : "继续唱片转动"} onClick={() => setPlaying(p => !p)}>
            {playing ? <Pause weight="fill" /> : <Play weight="fill" />}
          </button>}
        </div>
      </div>
      <div className="deck-note fine">
        <span>网页示意 · 静音</span>
        {released ? <AlbumPreview song={song} />
          : <span>新版功能预览，当前下载仍为各平台公开版本。</span>}
      </div>
      <dl className="record-features">
        <div><dt>歌单里的专辑</dt><dd>歌单底部，常听的专辑排在最前。翻开一张，灰色的歌名，就是还没收进歌单的那几首。</dd></div>
        <div><dt>专辑墙</dt><dd>在封面上缩放，把队列铺成一面墙。点一张封面，下一首就从那里选。普通队列需超过 10 首并有封面。</dd></div>
        <div><dt>沉浸歌词</dt><dd>让一句歌词写在封套上，或把整屏留给它。有动态封面的歌，画面也会跟着播放。</dd></div>
      </dl>
    </div>
  </section>;
}

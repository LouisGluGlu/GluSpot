import { useEffect, useMemo, useRef, useState } from "react";
import {
  ArrowRight, CheckCircle, DotsThree, Heart, MagnifyingGlass, MusicNotes, Pause, Play,
  Queue, SkipBack, SkipForward, Sparkle, Translate, XCircle,
} from "@phosphor-icons/react";
import { SONGS, coverAlt } from "./data.js";
import { AlbumPreview } from "./AlbumPreview.jsx";
import { Backdrop, Cover, Fit, LINE_SECONDS, Lyrics } from "./Phone.jsx";
import { useClock } from "./lib/motion.js";

/* ============ 源 · 聚合搜索 and the playback order ============ */

// Which of the four searched catalogues return each showcase song: illustrative, not measured.
const LANES = 4;
const FOUND = { chace: [1, 1, 1, 0], alicks: [1, 0, 1, 1], noah: [1, 1, 0, 1] };
const SUGGEST = ["rain", "alicks", "airport", "noah"];
const SCENARIOS = [
  ["full", "已登录 · 完整可放"],
  ["trial", "仅限试听片段"],
  ["guest", "未登录体验"],
];

function fuzzy(query, text) {
  const needle = query.trim().toLowerCase().replace(/\s+/g, "");
  if (!needle) return true;
  let at = 0;
  for (const char of text.toLowerCase()) if (char === needle[at]) at += 1;
  return at === needle.length;
}

export function SourcesDemo({ setSongIndex }) {
  const [query, setQuery] = useState("rain");
  const [pick, setPick] = useState("chace");
  const [scenario, setScenario] = useState("full");
  const [round, setRound] = useState(0);
  const results = useMemo(() => SONGS.filter(song => [song.title, song.artist, song.album].some(field => fuzzy(query, field))), [query]);
  useEffect(() => { setRound(r => r + 1); if (results.length && !results.some(s => s.tone === pick)) setPick(results[0].tone); }, [query]);
  const song = results.find(s => s.tone === pick) ?? results[0];
  const direct = scenario === "full";
  const steps = [
    { title: "已登录平台里能放的版本", text: "优先播放账号有权收听的完整版本。", state: direct ? "used" : "skipped",
      why: scenario === "guest" ? "未登录任何平台" : scenario === "trial" ? "这首只有试听片段" : "整首可放" },
    { title: "自定义音源", text: "开启智能匹配后，再从已授权的音源里核对歌名和歌手。", state: direct ? "idle" : "used",
      why: direct ? "不需要" : "找到同一首，歌手一致" },
    { title: "挑音质最高的音轨", text: "从可用音轨中选择，也能在播放页切换。", state: "used", why: "已选" },
  ];
  return <div className="demo sources-demo">
    <div className="sources-left">
      <label className="search-field">
        <MagnifyingGlass size={18} />
        <input type="search" value={query} onChange={event => setQuery(event.target.value)} placeholder="搜歌名、歌手或专辑" aria-label="演示搜索" />
      </label>
      <div className="suggest">{SUGGEST.map(word => <button key={word} type="button" onClick={() => setQuery(word)}>{word}</button>)}</div>
      <div className="lanes" key={round} aria-label="同时查询的四个曲库">
        {Array.from({ length: LANES }, (_, i) => {
          const hits = results.filter(s => FOUND[s.tone][i]).length;
          return <span key={i} className="lane" style={{ "--i": i }}><i />曲库 {i + 1}<b>{hits ? `${hits} 首` : "无结果"}</b></span>;
        })}
      </div>
      <ul className="results" aria-label="合并后的结果">
        {results.length ? results.map(item => <li key={item.tone}>
          <button type="button" aria-pressed={item.tone === song?.tone} onClick={() => { setPick(item.tone); setSongIndex(SONGS.indexOf(item)); }}>
            <Cover song={item} alt={coverAlt(item)} />
            <span className="meta"><b>{item.title}</b><small>{item.artist} · {item.album}</small></span>
            <span className="dots" aria-label={`${FOUND[item.tone].filter(Boolean).length} 个曲库有这首`}>{FOUND[item.tone].map((on, i) => <i key={i} className={on ? "on" : ""} />)}</span>
          </button>
        </li>) : <li className="none">没有找到。试试 rain 或 alicks。</li>}
      </ul>
      {song && <AlbumPreview song={song} onSelect={() => setSongIndex(SONGS.indexOf(song))} />}
      <p className="demo-note left">网页示意 · 圆点代表找到这首歌的曲库。演示假设已开启智能匹配。</p>
    </div>
    <div className="order" aria-live="polite">
      <div className="order-head">
        <span><b>播放顺序</b><small>{song ? `${song.title} · ${song.artist}` : "先选一首"}</small></span>
      </div>
      <div className="seg small scenario-seg" role="group" aria-label="切换播放条件">
        {SCENARIOS.map(([value, label]) => <button key={value} type="button" aria-pressed={scenario === value} onClick={() => setScenario(value)}>{label}</button>)}
      </div>
      {song && <ol className="steps">
        {steps.map((step, i) => <li key={step.title} className={step.state}>
          <span className="num">{step.state === "skipped" ? <XCircle size={22} weight="fill" /> : step.state === "used" ? <CheckCircle size={22} weight="fill" /> : i + 1}</span>
          <span><b>{step.title}</b><small>{step.text}</small><em>{step.why}</em></span>
        </li>)}
      </ol>}
      <p className="order-result"><ArrowRight size={16} weight="bold" />{song ? `播放「${song.title}」· 来自${direct ? "已登录平台" : "自定义音源"} · 最高音质` : "换个关键词试试"}</p>
    </div>
  </div>;
}

/* ============ 海 · the player, landscape, with the app's lyric settings ============ */
const WEIGHTS = [["常规", 400], ["中等", 500], ["粗", 700], ["特粗", 900]];
const SIZES = [["偏小", 85], ["标准", 100], ["偏大", 115], ["特大", 130]];
const BACKGROUNDS = [["sea", "纯色 · 随副歌变色"], ["solid", "纯色"], ["flow", "灵动"]];

export function PlayerDemo({ motion, songIndex, setSongIndex }) {
  const [background, setBackground] = useState("sea");
  const [weight, setWeight] = useState(700);
  const [scale, setScale] = useState(100);
  const [center, setCenter] = useState(false);
  const [blur, setBlur] = useState(true);
  const [translated, setTranslated] = useState(true);
  const [playing, setPlaying] = useState(true);
  const [host, clock] = useClock(motion && playing);
  const [offset, setOffset] = useState(0);
  const seconds = clock + offset;
  const seekLine = index => setOffset(index * LINE_SECONDS + (motion ? .05 : LINE_SECONDS * .9) - clock);
  const song = SONGS[songIndex];
  const length = 184, elapsed = (42 + Math.floor(seconds)) % length;
  return <div ref={host} className="demo player-demo">
    <Fit w={1180} h={600} className="landscape-stage">
      <div className="screen landscape">
        <Backdrop song={song} mode={background} seconds={seconds} />
        <Cover song={song} className="land-cover" alt={coverAlt(song)} />
        <div className="land-right">
          <div className="land-head">
            <span><b>{song.title}</b><small>{song.artist}</small></span>
            <button type="button" className={`land-icon-btn${translated && song.lyrics.length ? " on" : ""}`} disabled={!song.lyrics.length} aria-pressed={translated && !!song.lyrics.length} aria-label="切换译文显示" onClick={() => setTranslated(v => !v)}><Translate size={22} /></button>
            <Queue size={22} /><Heart size={22} weight="fill" /><DotsThree size={26} weight="bold" />
          </div>
          <Lyrics song={song} seconds={seconds} translated={translated} className="land-lyrics" onSeek={seekLine}
            look={{ weight, scale: scale / 100, center, blur }} />
          <div className="land-bar glass">
            <span className="land-keys"><button type="button" onClick={() => setSongIndex(i => (i + SONGS.length - 1) % SONGS.length)} aria-label="上一首"><SkipBack size={24} weight="fill" /></button><button type="button" onClick={() => setPlaying(v => !v)} aria-label={playing ? "暂停演示" : "播放演示"}>{playing ? <Pause size={30} weight="fill" /> : <Play size={30} weight="fill" />}</button><button type="button" onClick={() => setSongIndex(i => (i + 1) % SONGS.length)} aria-label="下一首"><SkipForward size={24} weight="fill" /></button></span>
            <span className="land-seek"><i style={{ "--at": `${elapsed / length * 100}%` }} /><small>{`${Math.floor(elapsed / 60)}:${String(elapsed % 60).padStart(2, "0")}`}</small></span>
          </div>
        </div>
      </div>
    </Fit>
    <div className="settings">
      <div className="setting"><span>歌曲</span>
        <div className="song-picks" role="group" aria-label="切换演示歌曲">
          {SONGS.map((item, i) => <button key={item.tone} type="button" aria-pressed={i === songIndex} aria-label={`${item.artist} · ${item.title}`} onClick={() => setSongIndex(i)}><Cover song={item} /></button>)}
        </div>
      </div>
      <div className="setting"><span>背景</span>
        <div className="seg small" role="group" aria-label="背景">{BACKGROUNDS.map(([value, label]) => <button key={value} type="button" aria-pressed={background === value} onClick={() => setBackground(value)}>{label}</button>)}</div>
      </div>
      <div className="setting"><span>字重</span>
        <div className="seg small" role="group" aria-label="歌词字重">{WEIGHTS.map(([label, value]) => <button key={value} type="button" aria-pressed={weight === value} onClick={() => setWeight(value)}>{label}</button>)}</div>
      </div>
      <div className="setting"><span>字号</span>
        <div className="seg small" role="group" aria-label="歌词字号">{SIZES.map(([label, value]) => <button key={value} type="button" aria-pressed={scale === value} onClick={() => setScale(value)}>{label}</button>)}</div>
      </div>
      <div className="setting"><span>对齐</span>
        <div className="seg small" role="group" aria-label="对齐"><button type="button" aria-pressed={!center} onClick={() => setCenter(false)}>左对齐</button><button type="button" aria-pressed={center} onClick={() => setCenter(true)}>居中</button></div>
      </div>
      <div className="setting"><span>画面细节</span>
        <div className="pill-row">
          <button type="button" className="action-pill" aria-pressed={blur} onClick={() => setBlur(v => !v)}><Sparkle size={15} weight={blur ? "fill" : "regular"} />景深模糊</button>
          <button type="button" className="action-pill" disabled={!song.lyrics.length} aria-pressed={translated && !!song.lyrics.length} onClick={() => setTranslated(v => !v)}><Translate size={15} weight={translated ? "bold" : "regular"} />双语译文</button>
        </div>
      </div>
    </div>
    <p className="demo-note">网页示意 · 切换下方选项，预览歌词排版。演示仅显示歌词节选，不播放声音。</p>
  </div>;
}

/* ============ 睡眠定时: the same nonlinear curve as the app (1 + 400·p² minutes) ============ */
const MAX_MINUTES = 401;
const minutesAt = p => Math.min(MAX_MINUTES, Math.max(1, Math.floor(1 + (MAX_MINUTES - 1) * p * p + 1e-6)));
const posForMinutes = m => Math.sqrt(Math.max(0, m - 1) / (MAX_MINUTES - 1));
const lengthLabel = m => m < 60 ? `${m} 分钟` : m % 60 === 0 ? `${m / 60} 小时` : `${Math.floor(m / 60)} 小时 ${m % 60} 分`;
const SLEEP_PRESETS = [[15, "15 分"], [30, "30 分"], [60, "1 小时"], [120, "2 小时"]];
const EGG_SPARKS = [
  { x: "14%", d: "0ms", s: "14px", ch: "❤️" },
  { x: "32%", d: "90ms", s: "11px", ch: "✨" },
  { x: "52%", d: "40ms", s: "17px", ch: "❤️" },
  { x: "70%", d: "130ms", s: "12px", ch: "✨" },
  { x: "86%", d: "60ms", s: "15px", ch: "❤️" },
];

export function SleepDemo() {
  const hostRef = useRef(null);
  const [position, setPosition] = useState(() => posForMinutes(30));
  const [finish, setFinish] = useState(false);
  const minutes = minutesAt(position);
  const easterEgg = minutes >= MAX_MINUTES;
  const end = new Date(Date.now() + minutes * 60000);

  // Restore to default 30 min once the user scrolls away from the easter egg.
  useEffect(() => {
    if (!easterEgg) return;
    const node = hostRef.current;
    if (!node) return;
    const observer = new IntersectionObserver(([entry]) => {
      if (!entry.isIntersecting) setPosition(posForMinutes(30));
    }, { threshold: 0 });
    observer.observe(node);
    return () => observer.disconnect();
  }, [easterEgg]);

  return <div ref={hostRef} className={`sleep-demo${easterEgg ? " egg-on" : ""}`}>
    {easterEgg && <div className="egg-burst" aria-hidden="true">
      {EGG_SPARKS.map((sp, i) => <span key={i} style={{ "--x": sp.x, "--d": sp.d, "--s": sp.s }}>{sp.ch}</span>)}
    </div>}
    <div className="sleep-head">
      <span>定时停止</span>
      <b className={easterEgg ? "egg-time" : ""}>
        {easterEgg ? <><span className="egg-letters">LSY</span><span className="egg-heart">❤️</span></> : lengthLabel(minutes)}
      </b>
    </div>
    <div className="sleep-presets" role="group" aria-label="快捷时长">
      {SLEEP_PRESETS.map(([m, label]) => <button key={m} type="button" className="preset-pill" aria-pressed={minutes === m} onClick={() => setPosition(posForMinutes(m))}>{label}</button>)}
    </div>
    <div className="scrub-track" style={{ "--fill": `${(position * 100).toFixed(2)}%` }}>
      <span className="scrub-fill" aria-hidden="true" />
      <span className="scrub-knob" aria-hidden="true" />
      <input type="range" min="0" max="1" step="0.001" value={position} onChange={event => setPosition(Number(event.target.value))} aria-label="睡眠定时长度" />
    </div>
    <div className="sleep-scale"><small>1 分钟</small><small>6 小时 41 分</small></div>
    <button type="button" className="action-pill full" aria-pressed={finish} onClick={() => setFinish(v => !v)}>
      <MusicNotes size={15} weight={finish ? "fill" : "regular"} />
      <span>播完本首再停止</span>
      <em>{finish ? "已开启" : "到点即停"}</em>
    </button>
    <p className="fine">{finish ? "到点后播完当前这首再停" : `约 ${end.getHours()}:${String(end.getMinutes()).padStart(2, "0")} 停止`}，结束前音量渐弱。</p>
  </div>;
}

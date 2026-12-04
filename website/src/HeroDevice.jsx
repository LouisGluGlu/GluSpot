import { useEffect, useLayoutEffect, useRef, useState } from "react";
import {
  DotsThree, Heart, House, MagnifyingGlass, Minus, Pause, Playlist, Queue,
  SkipBack, SkipForward, Square, SquaresFour, Translate, UserCircle, X,
} from "@phosphor-icons/react";
import { ASSET, SONGS, coverAlt } from "./data.js";
import { Backdrop, Cover, LINE_SECONDS, Lyrics, PlayerScreen, chorusOn } from "./Phone.jsx";

/*
 * Four-platform morphing hero device (Windows / macOS / iOS / Android).
 * One continuous hardware chassis smoothly morphs its proportions, corner radius,
 * bezel, top cutout (Dynamic Island / punch-hole / Mac notch / flat bezel) and
 * bottom hardware accent (laptop lip / monitor stand) while keeping the same song
 * playing across all four platform redraws.
 */

export const HERO_PLATFORMS = [
  { id: "ios", label: "iOS", caption: "iOS · 逐字歌词与海平面" },
  { id: "android", label: "Android", caption: "Android · 卡片首页与悬浮播放条" },
  { id: "macos", label: "macOS", caption: "macOS · 刘海顶部音乐岛" },
  { id: "windows", label: "Windows", caption: "Windows · 桌面海平面与任务栏沉浸岛" },
];

export const MORPH_INTERVAL_MS = 4600;

function AndroidView({ song }) {
  const others = [song, ...SONGS.filter(s => s !== song)];
  return <div className="screen android-screen" style={{ "--tint": song.glow }}>
    <div className="and-status" aria-hidden="true">
      <b>21:30</b>
      <span className="and-icons"><span>5G</span><i className="sig" /><i className="bat" /></span>
    </div>
    <div className="and-body">
      <header className="and-head">
        <h4>晚上好</h4>
        <span className="glass round"><SquaresFour size={19} /></span>
      </header>
      <div className="and-grid">
        <article className="and-card wide" style={{ "--c1": "#ff5c7a", "--c2": "#b0306e" }}>
          <b>每日推荐</b>
          <small>每天 6:00 更新</small>
          <span className="and-covers">{others.slice(0, 2).map(s => <Cover key={s.tone} song={s} />)}</span>
        </article>
        <article className="and-card" style={{ "--c1": "#3a7bd5", "--c2": "#1b2a6b" }}>
          <b>漫游</b>
          <small>猜你喜欢</small>
          <span className="and-covers"><Cover song={others[1]} /></span>
        </article>
        <article className="and-card" style={{ "--c1": "#ff7a45", "--c2": "#c2185b" }}>
          <b>排行榜</b>
          <small>综合排名</small>
          <span className="and-covers"><Cover song={others[2]} /></span>
        </article>
        <article className="and-card wide pinned">
          <img className="and-blur" src={`${ASSET}${song.cover}`} alt="" />
          <Cover song={song} className="and-pin-cover" />
          <span className="and-pin-meta"><small>置顶歌单</small><b>深夜循环</b></span>
        </article>
      </div>
    </div>
    <div className="and-dock">
      <div className="and-playbar" style={{ "--bar": song.sea[0] }}>
        <Cover song={song} />
        <span className="and-pb-meta"><b>{song.title}</b><small>{song.artist}</small></span>
        <Pause size={20} weight="fill" />
        <SkipForward size={20} weight="fill" />
      </div>
      <div className="and-tabs glass">
        <span className="on"><House size={20} weight="fill" /><small>推荐</small></span>
        <span><Playlist size={20} weight="fill" /><small>歌单</small></span>
        <span><MagnifyingGlass size={20} weight="fill" /><small>搜索</small></span>
        <span><UserCircle size={20} weight="fill" /><small>我的</small></span>
      </div>
    </div>
    <span className="and-gesture" aria-hidden="true" />
  </div>;
}

function DesktopPlayerWindow({ song, seconds, os }) {
  const elapsed = (42 + Math.floor(seconds)) % 184;
  return <div className={`hd-window is-${os}`}>
    <Backdrop song={song} mode="sea" seconds={seconds} />
    <div className="hd-titlebar" aria-hidden="true">
      {os === "macos"
        ? <><span className="hm-dots"><i /><i /><i /></span><span className="hd-brand">GluSpot</span><span className="hd-spacer" /></>
        : <><span className="hd-brand">GluSpot</span><span className="hw-wc"><Minus size={11} /><Square size={9} /><X size={11} /></span></>}
    </div>
    <div className="hd-content">
      <div className="hd-left">
        <Cover song={song} className="hd-cover" alt={coverAlt(song)} />
        <div className="hd-song">
          <b>{song.title}</b>
          <small>{song.artist}</small>
        </div>
      </div>
      <div className="hd-right">
        <Lyrics song={song} seconds={seconds} translated className="hd-lyrics" look={{ weight: 700, scale: 1, blur: true }} />
        <div className="hd-bar glass">
          <span className="hd-keys">
            <SkipBack size={13} weight="fill" />
            <Pause size={16} weight="fill" />
            <SkipForward size={13} weight="fill" />
          </span>
          <span className="hd-seek"><i style={{ "--at": `${(elapsed / 184) * 100}%` }} /></span>
          <span className="hd-extra"><Heart size={13} weight="fill" /><Translate size={13} /><Queue size={13} /><DotsThree size={14} weight="bold" /></span>
        </div>
      </div>
    </div>
  </div>;
}

function MacView({ song, seconds }) {
  const solid = chorusOn(seconds) ? song.sea[1] : song.sea[0];
  return <div className="screen hero-mac-screen">
    <img className="hero-wall" src={`${ASSET}hero-wallpaper.jpg`} alt="" />
    <div className="hm-menubar">
      <span><b>GluSpot</b><i>文件</i><i>播放</i><i>窗口</i></span>
      <span><Cover song={song} className="hm-tray" /><i>21:30</i></span>
    </div>
    <div className="hm-notch-island" style={{ "--solid": solid }} aria-hidden="true">
      <Cover song={song} />
      <span className="hm-ni-gap" />
      <span className="hw-eq"><i /><i /><i /><i /></span>
    </div>
    <DesktopPlayerWindow song={song} seconds={seconds} os="macos" />
  </div>;
}

function WindowsView({ song, seconds }) {
  const lines = song.lyrics;
  const at = Math.floor(seconds / LINE_SECONDS) % lines.length;
  const currentLine = lines[at]?.[0] ?? song.title;
  return <div className="screen hero-win-screen">
    <img className="hero-wall" src={`${ASSET}hero-wallpaper.jpg`} alt="" />
    <DesktopPlayerWindow song={song} seconds={seconds} os="windows" />
    <div className="hw-taskbar" aria-hidden="true">
      <span className="hw-tb-pill">
        <Cover song={song} />
        <span>{currentLine}</span>
        <span className="hw-eq"><i /><i /><i /><i /></span>
      </span>
      <span className="hw-tb-icons">
        <i className="win-start" />
        <i className="tb-app" />
        <i className="tb-app on" />
        <i className="tb-app" />
      </span>
      <span className="hw-tb-clock">21:30</span>
    </div>
  </div>;
}

export function HeroDevice({ platform, seconds, onHoverChange }) {
  const stageRef = useRef(null);
  const [scale, setScale] = useState(1);
  const song = SONGS[0];
  const info = HERO_PLATFORMS.find(p => p.id === platform) ?? HERO_PLATFORMS[0];

  useLayoutEffect(() => {
    const node = stageRef.current;
    if (!node) return;
    const observer = new ResizeObserver(([entry]) => {
      const w = entry.contentRect.width;
      setScale(Math.min(1, w / 532));
    });
    observer.observe(node);
    return () => observer.disconnect();
  }, []);

  return <div className="hero-morph-wrap" ref={stageRef}
    onMouseEnter={() => onHoverChange?.(true)}
    onMouseLeave={() => onHoverChange?.(false)}>
    <div className="hero-morph-viewport" style={{ height: `${Math.round(608 * scale)}px` }}>
      <div className="hero-morph-stage" style={{ transform: `scale(${scale})` }}
        role="img" aria-label={`GluSpot ${info.caption}（网页示意）`}>
        <div className={`morph-rig at-${platform}`}>
          <div className="morph-device">
            <span className="morph-cutout" aria-hidden="true" />
            <div className="morph-screen">
              <div className={`morph-face face-ios${platform === "ios" ? " on" : ""}`}>
                <div className="face-phone-scale">
                  <PlayerScreen song={song} lyricMode background="sea" seconds={seconds} />
                </div>
              </div>
              <div className={`morph-face face-android${platform === "android" ? " on" : ""}`}>
                <div className="face-phone-scale">
                  <AndroidView song={song} />
                </div>
              </div>
              <div className={`morph-face face-macos${platform === "macos" ? " on" : ""}`}>
                <MacView song={song} seconds={seconds} />
              </div>
              <div className={`morph-face face-windows${platform === "windows" ? " on" : ""}`}>
                <WindowsView song={song} seconds={seconds} />
              </div>
            </div>
          </div>
          <div className="morph-base" aria-hidden="true">
            <span className="mac-lip" />
            <span className="win-stand"><i className="neck" /><i className="foot" /></span>
          </div>
          <div className="hero-morph-caption" aria-live="polite">
            <span className="caption-dot" />
            <span>{info.caption}</span>
            <small>· 网页示意</small>
          </div>
        </div>
      </div>
    </div>
  </div>;
}

import { useLayoutEffect, useRef, useState } from "react";
import {
  DotsThree, Heart, House, MagnifyingGlass, Pause, Playlist, Queue,
  SkipBack, SkipForward, SquaresFour, Translate, UserCircle,
} from "@phosphor-icons/react";
import { ASSET, SONGS, coverAlt } from "./data.js";
import { Backdrop, Cover, HomeScreen, Lyrics, PlayerScreen } from "./Phone.jsx";

/*
 * Synchronized Tablet (landscape) + Phone (portrait) side-by-side stage for #tour.
 * Both devices stay locked to the same step, song, playback clock, and background mode,
 * illustrating how GluSpot's unified new interface adapts across screen sizes.
 */

function TabletHomeScreen({ song, folded }) {
  const others = [song, ...SONGS.filter(s => s !== song)];
  return <div className={`screen tab-home-screen${folded ? " is-folded" : ""}`} style={{ "--tint": song.glow }}>
    <div className="tab-status" aria-hidden="true">
      <b>9:41</b>
      <span className="tab-status-r"><i className="wifi" /><i className="bat" /></span>
    </div>
    <div className="tab-scroll">
      <header className="tab-head">
        <h4>晚上好</h4>
        <span className="glass round"><SquaresFour size={16} /></span>
      </header>
      <div className="tab-grid">
        <article className="tab-card c2" style={{ "--c1": "#ff5c7a", "--c2": "#b0306e" }}>
          <b>每日推荐</b><small>每天 6:00 更新</small>
          <span className="tab-covers">{others.slice(0, 2).map(s => <Cover key={s.tone} song={s} />)}</span>
        </article>
        <article className="tab-card" style={{ "--c1": "#3a7bd5", "--c2": "#1b2a6b" }}>
          <b>漫游</b><small>猜你喜欢</small>
          <span className="tab-covers"><Cover song={others[1]} /></span>
        </article>
        <article className="tab-card r2" style={{ "--c1": "#ff7a45", "--c2": "#c2185b" }}>
          <b>歌曲排行榜</b><small>多平台综合排名</small>
          <span className="tab-covers"><Cover song={others[0]} /><Cover song={others[2]} /></span>
        </article>
        <article className="tab-card c2 pinned">
          <img className="tab-blur" src={`${ASSET}${song.cover}`} alt="" />
          <Cover song={song} className="tab-pin-cover" />
          <span className="tab-pin-txt"><small>置顶歌单</small><b>深夜循环</b></span>
        </article>
        <article className="tab-card" style={{ "--c1": "#7b4bff", "--c2": "#2b1f7a" }}>
          <b>歌手榜</b><small>综合排名</small>
        </article>
      </div>
      <h5>推荐歌单</h5>
      <div className="tab-row">
        {others.map(item => <span key={item.tone}><Cover song={item} /><small>{item.album}</small></span>)}
      </div>
    </div>
    <div className={`tab-dock${folded ? " folded" : ""}`}>
      <div className="tab-nav glass">
        <span className="on"><House size={15} weight="fill" /><small>推荐</small></span>
        <span><Playlist size={15} weight="fill" /><small>歌单</small></span>
        <span><MagnifyingGlass size={15} weight="fill" /><small>搜索</small></span>
        <span><UserCircle size={15} weight="fill" /><small>我的</small></span>
      </div>
      <div className="tab-playbar glass">
        <Cover song={song} />
        <span className="tab-pb-meta"><b>{song.title}</b><small>{song.artist}</small></span>
        <Pause size={15} weight="fill" />
        <SkipForward size={15} weight="fill" />
      </div>
    </div>
    <span className="tab-home-bar" aria-hidden="true" />
  </div>;
}

function TabletPlayerScreen({ song, lyricFocus, background, seconds }) {
  const elapsed = (42 + Math.floor(seconds)) % 184;
  return <div className={`screen tab-player-screen${lyricFocus ? " lyric-focus" : ""}`}>
    <Backdrop song={song} mode={background} seconds={seconds} />
    <div className="tab-status" aria-hidden="true">
      <b>9:41</b>
      <span className="tab-status-r"><i className="wifi" /><i className="bat" /></span>
    </div>
    <div className="tab-player-body">
      <div className="tab-player-left">
        <Cover song={song} className="tab-p-cover" alt={coverAlt(song)} />
        <div className="tab-p-meta">
          <b>{song.title}</b>
          <small>{song.artist}</small>
        </div>
      </div>
      <div className="tab-player-right">
        <Lyrics song={song} seconds={seconds} translated className="tab-p-lyrics" look={{ weight: 700, scale: 1, blur: true }} />
        <div className="tab-p-bar glass">
          <span className="tab-p-keys">
            <SkipBack size={15} weight="fill" />
            <Pause size={18} weight="fill" />
            <SkipForward size={15} weight="fill" />
          </span>
          <span className="tab-p-seek"><i style={{ "--at": `${(elapsed / 184) * 100}%` }} /></span>
          <span className="tab-p-extra">
            <Heart size={14} weight="fill" />
            <Translate size={14} />
            <Queue size={14} />
            <DotsThree size={16} weight="bold" />
          </span>
        </div>
      </div>
    </div>
    <span className="tab-home-bar" aria-hidden="true" />
  </div>;
}

export function TourDuo({ song, step, stepTitle, background, seconds }) {
  const hostRef = useRef(null);
  const [boxWidth, setBoxWidth] = useState(756);
  const onPlayer = step >= 2;
  const folded = step === 1;
  const lyricMode = step >= 3;
  const activeBg = step >= 4 ? background : "solid";

  useLayoutEffect(() => {
    const node = hostRef.current;
    if (!node) return;
    const observer = new ResizeObserver(([entry]) => {
      setBoxWidth(entry.contentRect.width);
    });
    observer.observe(node);
    return () => observer.disconnect();
  }, []);

  const phoneOnly = boxWidth < 420;
  const stageW = phoneOnly ? 228 : 756;
  const stageH = 448;
  const scale = phoneOnly ? Math.min(0.84, boxWidth / 270) : Math.min(1, boxWidth / stageW);

  return <div className={`tour-duo-wrap${phoneOnly ? " phone-only" : ""}`} ref={hostRef}>
    <div className="tour-duo-viewport" style={{ height: `${Math.round(stageH * scale)}px` }}>
      <div className="tour-duo-stage" style={{ width: `${stageW}px`, marginLeft: `${-stageW / 2}px`, transform: `scale(${scale})` }}
        role="img" aria-label={`GluSpot 新版界面${phoneOnly ? "" : "平板与手机同步"}展示：${stepTitle}（网页示意）`}>
        {!phoneOnly && <div className="tour-tablet">
          <div className="tour-tablet-glass">
            <div className={`duo-layer${onPlayer ? "" : " on"}`}>
              <TabletHomeScreen song={song} folded={folded} />
            </div>
            <div className={`duo-layer${onPlayer ? " on" : ""}`}>
              <TabletPlayerScreen song={song} lyricFocus={lyricMode} background={activeBg} seconds={seconds} />
            </div>
          </div>
        </div>}
        <div className="tour-mini-phone">
          <div className="tour-mini-phone-glass">
            <div className="tour-mini-phone-scale">
              <div className={`duo-layer${onPlayer ? "" : " on"}`}>
                <HomeScreen song={song} folded={folded} />
              </div>
              <div className={`duo-layer${onPlayer ? " on" : ""}`}>
                <PlayerScreen song={song} lyricMode={lyricMode} background={activeBg} seconds={seconds} />
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
  </div>;
}

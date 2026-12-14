import { useState } from "react";
import { Pause, Play, SkipBack, SkipForward } from "@phosphor-icons/react";
import { SONGS, coverAlt } from "./data.js";
import { Cover } from "./Phone.jsx";
import { useInView, useRecordSwipe } from "./lib/motion.js";

export function FirstRecord({ motion, songIndex, setSongIndex }) {
  const [host, visible] = useInView();
  const [playing, setPlaying] = useState(true);
  const song = SONGS[songIndex];
  const move = delta => setSongIndex(i => (i + delta + SONGS.length) % SONGS.length);
  const swipe = useRecordSwipe(move);
  const number = String(songIndex + 1).padStart(2, "0");
  return <figure className="first-record" ref={host} data-spin={playing && motion && visible}>
    <div className="record-object" key={song.tone} role="group" aria-label="左右滑动切换封面" {...swipe}>
      <div className="record-rim" aria-hidden="true">
        <div className="record-sticker"><b>GluSpot</b><i>STEREO</i><small>A {number}</small></div>
      </div>
      <div className="record-paper"><Cover song={song} alt={coverAlt(song)} /></div>
    </div>
    <figcaption>
      <div className="record-meta" aria-live="polite">
        <span className="record-eq" aria-hidden="true"><i/><i/><i/><i/><i/></span>
        <span><strong>{song.title}</strong><small>{song.artist}</small></span>
      </div>
      <div className="record-keys">
        <button type="button" aria-label="上一首" onClick={() => move(-1)}><SkipBack weight="fill" /></button>
        {motion && <button type="button" className="spin-switch" aria-label={playing ? "暂停转动" : "继续转动"}
          onClick={() => setPlaying(!playing)}>{playing ? <Pause weight="fill" /> : <Play weight="fill" />}</button>}
        <button type="button" aria-label="下一首" onClick={() => move(1)}><SkipForward weight="fill" /></button>
      </div>
      <span className="record-index">{number} <i/> 03</span>
    </figcaption>
  </figure>;
}

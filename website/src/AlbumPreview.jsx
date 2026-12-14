import { useRef } from "react";
import { ArrowRight, X } from "@phosphor-icons/react";
import { coverAlt } from "./data.js";
import { Cover } from "./Phone.jsx";

/** One supplied track per album. Do not fill in missing tracks or lyrics. */
export function AlbumPreview({ song, onSelect }) {
  const dialog = useRef(null);
  const excerpt = song.lyrics[0];
  return <>
    <button type="button" className="album-open" aria-haspopup="dialog" onClick={() => dialog.current.showModal()}>
      <span>查看专辑</span> <b>{song.album}</b> <ArrowRight size={16} />
    </button>
    <dialog className="album-preview" ref={dialog} aria-label={song.album}
      style={{ "--album-shade": song.sea[0], "--album-glow": song.glow }}
      onClick={event => { if (event.target === event.currentTarget) dialog.current.close(); }}>
      <div className="album-sheet">
        <button type="button" className="album-close" aria-label="关闭专辑" onClick={() => dialog.current.close()}><X /></button>
        <Cover song={song} alt={coverAlt(song)} />
        <div className="album-about">
          <span>专辑 · {song.artist}</span>
          <h3>{song.album}</h3>
          {excerpt && <p><i>{excerpt[0]}</i><small>{excerpt[1]}</small></p>}
          <a href="#records" onClick={() => { dialog.current.close(); onSelect?.(); }}>
            <strong>{song.title}</strong> 看唱片 <ArrowRight />
          </a>
          <small>网页示意 · 仅展示一首歌，静音</small>
        </div>
      </div>
    </dialog>
  </>;
}

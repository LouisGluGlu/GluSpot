export const ASSET = "/assets/";

// The loading mark's colours, as the app paints them (apple/GluSpot/UI/CatArt.swift).
export const CAT = { orange: "#ee8730", stripe: "#d06a1c", cream: "#ffecc7", pupil: "#572e01" };

// `sea` pairs are sampled from each cover for the website's background illustrations.
// Lyric excerpts and translations are the user-supplied rows recorded in the earlier
// lyric provenance; Airport Bar has none, and the site never invents any.
export const SONGS = [
  { title: "The Rain Song", artist: "Chace", album: "Belated Suffocation", cover: "chace-belated-suffocation.jpg", tone: "chace",
    sea: ["#4b3421", "#8f6c45"], glow: "#c79a63",
    lyrics: [
      ["It’s been the same old thing", "一成不变"],
      ["Since it ended", "自结束时"],
      ["Since you left me", "自你离我而去"],
      ["Since I moved on", "自我继续前行"],
    ] },
  { title: "Ibuprofen", artist: "Alicks", album: "Unwritten", cover: "alicks-unwritten.jpg", tone: "alicks",
    sea: ["#2b302f", "#7c8483"], glow: "#b9c4c2",
    lyrics: [
      ["I get high and I get low", "我的意识在天空中翱翔"],
      ["It only matters which way we go", "我只关心往哪里走,不曾停留"],
      ["If I sigh or if I float", "我曾因世态炎凉而叹息,也曾漂浮于梦境"],
    ] },
  { title: "Airport Bar", artist: "goodboy noah", album: "Airport Bar", cover: "goodboy-noah-airport-bar.jpg", tone: "noah",
    sea: ["#a25a30", "#cf9a62"], glow: "#f0a468", lyrics: [] },
];

export const coverAlt = song => `${song.artist}《${song.album}》专辑封面`;

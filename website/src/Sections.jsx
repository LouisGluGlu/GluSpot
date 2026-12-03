import { useEffect, useRef, useState } from "react";
import {
  AndroidLogo, AppleLogo, ArrowDown, ArrowUpRight, Broadcast, ChartBar, CloudArrowUp, Columns, DeviceMobile,
  Island, Microphone, MoonStars, MusicNotes, SquaresFour, UserFocus, Waves, WindowsLogo,
} from "@phosphor-icons/react";
import { SONGS } from "./data.js";
import { AppIcon, CatLoader } from "./Cat.jsx";
import { Cover, HomeScreen, Phone, PlayerScreen } from "./Phone.jsx";
import { HomeGrid } from "./HomeGrid.jsx";
import { MacIsland } from "./MacIsland.jsx";
import { PlayerDemo, SleepDemo, SourcesDemo } from "./Demos.jsx";
import { onFrame, useClock, useMagnetic } from "./lib/motion.js";

export const PLATFORM_INFO = {
  windows: { name: "Windows", Icon: WindowsLogo, req: "Windows 10 1809+ / 11 · x64", kind: "安装版与便携版",
    note: "桌面版界面：可自由悬浮、贴顶或嵌进任务栏的岛。未签名测试版，首次运行可能需要在 SmartScreen 中选择「仍要运行」。" },
  macos: { name: "macOS", Icon: AppleLogo, req: "macOS 26+ · Apple 芯片", kind: "DMG 安装包",
    note: "新版界面与顶部岛。未公证，首次打开请在「访达」里右键 → 打开。" },
  ios: { name: "iOS", Icon: DeviceMobile, req: "iOS 26+", kind: "未签名 IPA",
    note: "新版界面。需要自己用侧载工具签名后安装。" },
  android: { name: "Android", Icon: AndroidLogo, req: "Android 8.0+ · 64 位 ARM", kind: "APK 安装包",
    note: "新版界面与桌面小组件。与此前正式版同一签名，可直接覆盖安装。" },
};

/* ---------- Hero: what GluSpot is, with the player running beside it ---------- */
export function Hero({ releases, ready, motion }) {
  const inner = useRef(null);
  const primary = useMagnetic(), ghost = useMagnetic(0.18);
  const [clockHost, seconds] = useClock(motion && ready);
  useEffect(() => {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    return onFrame(() => {
      const node = inner.current;
      if (!node) return false;
      const p = Math.min(1, window.scrollY / Math.max(1, window.innerHeight * 0.9));
      node.style.opacity = (1 - p * 1.1).toFixed(3);
      node.style.transform = `translate3d(0,${(-p * 60).toFixed(1)}px,0)`;
      return false;
    });
  }, []);
  const latest = releases.macos.version ? releases.macos : releases.windows;
  return <section className={`hero${ready ? " ready" : ""}`} aria-labelledby="hero-title">
    <div className="aurora" aria-hidden="true"><i /><i /><i /><b /></div>
    <div ref={inner} className="hero-inner">
      <div className="hero-copy">
        <a className="badge" href={latest.url} target="_blank" rel="noreferrer">
          <b>{latest.version ? `v${latest.version}` : "最新版"}</b><span>新版界面已登陆 macOS · iOS · Android</span>
        </a>
        <h1 id="hero-title"><span className="line"><span>音乐，</span></span><span className="line"><span>随心而动。</span></span></h1>
        <p className="hero-sub">GluSpot 是一个开源的音乐播放器：一次搜索查多个在线音乐平台，放不了的歌自己找补全音源；播放页的颜色取自封面，歌词逐字亮起；在 Mac 上，它是屏幕顶端的一座岛。</p>
        <div className="hero-actions">
          <a ref={primary} className="btn primary" href="#download">免费下载<ArrowDown size={17} /></a>
          <a ref={ghost} className="btn ghost" href="#what">它能做什么<ArrowDown size={17} /></a>
        </div>
        <ul className="hero-platforms" aria-label="支持的平台">
          {Object.entries(PLATFORM_INFO).map(([id, { name, Icon }]) => <li key={id}><Icon size={16} weight="fill" />{name}</li>)}
        </ul>
      </div>
      <div className="hero-device" ref={clockHost}>
        <Phone label="GluSpot 播放页，歌词模式，随副歌变色背景（网页示意）"><PlayerScreen song={SONGS[0]} lyricMode background="sea" seconds={seconds} /></Phone>
      </div>
    </div>
  </section>;
}

/* ---------- Overview: the product in five parts (README: 岛 · 海 · 源 · 声 · DJ) ---------- */
const PILLARS = [
  { id: "sources", icon: MusicNotes, name: "源", title: "一处搜索，多处来源", text: "同时查多个在线音乐平台，同一首歌合并成一行；不登录也能搜。放不了或只有试听时，自动找同一首的补全音源。" },
  { id: "player", icon: Waves, name: "海", title: "颜色与歌词铺满一页", text: "背景取封面的颜色，副歌来时整页换色（海平面）；歌词逐字亮起，译文在下，字重、字号、对齐都能调。" },
  { id: "home", icon: SquaresFour, name: "库", title: "首页由你来排", text: "每日推荐、漫游、排行榜、置顶歌单都是卡片，可以拖动、缩放、删除，删错了还能撤回。" },
  { id: "mac", icon: Island, name: "岛", title: "桌面上的一座岛", text: "Mac 上贴着屏幕顶端，有刘海就挨着刘海；Windows 上可以自由悬浮、贴顶，或嵌进任务栏的空隙。" },
  { id: "more", icon: Broadcast, name: "声", title: "响在你想要的地方", text: "AirPlay 2 与 DLNA 投放；私人 DJ 在歌与歌之间轻声播报；睡眠定时结束前慢慢渐弱。" },
];

export function Overview() {
  return <section className="section overview" id="what" aria-labelledby="what-title">
    <div className="shell">
      <div className="head" data-rv>
        <span className="eyebrow">GluSpot 是什么</span>
        <h2 id="what-title">把在线音乐，<br />放进一个好看的播放器。</h2>
        <p>GluSpot 不卖歌，也不存歌：它连接你已经在用的在线音乐平台，把搜索、播放、歌词和歌单收在一处，用同一套界面跑在手机和电脑上。开源，MIT 许可。</p>
      </div>
      <ol className="pillars">
        {PILLARS.map((item, i) => <li key={item.id} className="card spot" data-rv style={{ "--d": `${i * 60}ms` }}>
          <span className="pillar-top"><span className="point-icon"><item.icon size={20} /></span><em>{item.name}</em></span>
          <h3>{item.title}</h3><p>{item.text}</p>
          <a className="text-link" href={`#${item.id}`}>看演示</a>
        </li>)}
      </ol>
    </div>
  </section>;
}

/* ---------- Tour: the new interface on a phone, step by step ---------- */
const BACKGROUNDS = [["sea", "纯色 · 随副歌变色"], ["solid", "纯色"], ["flow", "灵动"]];
const STEPS = [
  { id: "home", eyebrow: "推荐", title: "首页是一组卡片", text: "打开就是每日推荐、漫游、两个排行榜和推荐歌单。长按进入编辑：拖动排序、调大小，4 / 3 / 2 列随你选。" },
  { id: "bars", eyebrow: "标签栏", title: "滚动时，标签栏让路", text: "四个标签（推荐、歌单、搜索、我的）浮在内容上。往下滚，它们收成一枚小圆钮，播放条变细挪到旁边；往回滚又展开。" },
  { id: "player", eyebrow: "播放页", title: "点开播放条，就是播放页", text: "封面、歌名、进度和控制。整页底色取自封面；控制 5 秒不动自动收起，只留下歌词和一条细细的进度光。" },
  { id: "lyrics", eyebrow: "歌词", title: "点歌名，切到歌词", text: "封面缩进歌名旁，歌词铺满整页：当前这句逐字亮起，译文在下，远处的句子渐渐模糊。前奏和间奏有等待圆点。" },
  { id: "sea", eyebrow: "背景", title: "纯色、灵动，或随副歌变色", text: "纯色用封面的主色；打开「随副歌变色」，副歌到来时整页换成第二种颜色——这就是海平面。灵动是缓缓流动的封面光。", backgrounds: true },
];

export function Tour({ motion, songIndex, setSongIndex }) {
  const [step, setStep] = useState(0);
  const [background, setBackground] = useState("sea");
  const [clockHost, seconds] = useClock(motion && step >= 2);
  const song = SONGS[songIndex];
  useEffect(() => {
    const observer = new IntersectionObserver(entries => entries.forEach(entry => {
      if (entry.isIntersecting) setStep(Number(entry.target.dataset.step));
    }), { rootMargin: window.matchMedia("(max-width: 1023px)").matches ? "-72% 0px -26% 0px" : "-48% 0px -48% 0px" });
    document.querySelectorAll(".tour-step").forEach(node => observer.observe(node));
    return () => observer.disconnect();
  }, []);
  const id = STEPS[step].id, onPlayer = step >= 2;
  return <section className="section tour" id="tour" aria-labelledby="tour-title">
    <div className="shell">
      <div className="head" data-rv>
        <span className="eyebrow">新版界面 · iOS · Android · macOS</span>
        <h2 id="tour-title">五步，看懂新版界面。</h2>
        <p>6.52 起，三个平台换成了同一套界面；Mac 版在此之上多了顶部的岛、菜单栏和键盘操作。往下滚动，旁边的手机跟着讲解切换。</p>
      </div>
      <div className="tour-body">
        <div className="tour-steps">
          {STEPS.map((item, i) => <article key={item.id} className={`tour-step${i === step ? " on" : ""}`} data-step={i}>
            <span className="step-index">{String(i + 1).padStart(2, "0")}<small>{item.eyebrow}</small></span>
            <h3>{item.title}</h3>
            <p>{item.text}</p>
            {item.backgrounds && <div className="seg small" role="group" aria-label="播放页背景">
              {BACKGROUNDS.map(([value, label]) => <button key={value} type="button" aria-pressed={background === value} onClick={() => setBackground(value)}>{label}</button>)}
            </div>}
          </article>)}
        </div>
        <div className="tour-stage" ref={clockHost}>
          <Phone className={`tour-phone at-${id}`} label={`GluSpot 新版界面：${STEPS[step].title}（网页示意）`}>
            <div className={`layer${onPlayer ? "" : " on"}`}><HomeScreen song={song} folded={id === "bars"} /></div>
            <div className={`layer${onPlayer ? " on" : ""}`}>
              <PlayerScreen song={song} lyricMode={step >= 3} background={step >= 4 ? background : "solid"} seconds={seconds} />
            </div>
          </Phone>
          <div className="tour-progress" aria-hidden="true">{STEPS.map((item, i) => <i key={item.id} className={i === step ? "on" : ""} />)}</div>
          <div className="tour-picks">
            <div className="song-picks" role="group" aria-label="切换演示歌曲">
              {SONGS.map((item, i) => <button key={item.tone} type="button" aria-pressed={i === songIndex} aria-label={`${item.artist} · ${item.title}`} onClick={() => setSongIndex(i)}><Cover song={item} /></button>)}
            </div>
            <small>网页示意 · 静音演示</small>
          </div>
        </div>
      </div>
    </div>
  </section>;
}

/* ---------- Feature sections around their demos ---------- */
function Feature({ id, eyebrow, title, text, points, children }) {
  return <section className={`section feature-section ${id}-section`} id={id} aria-labelledby={`${id}-title`}>
    <div className="shell">
      <div className="feature-head" data-rv>
        <div className="head">
          <span className="eyebrow">{eyebrow}</span>
          <h2 id={`${id}-title`}>{title}</h2>
          <p>{text}</p>
        </div>
        {points && <ul className="points">{points.map(point => <li key={point}>{point}</li>)}</ul>}
      </div>
      <div data-rv>{children}</div>
    </div>
  </section>;
}

export function SourcesSection() {
  return <Feature id="sources" eyebrow="源 · 搜索与播放" title={<>一次搜索，<br />多个平台一起查。</>}
    text="搜索同时查多个在线音乐平台（其中一个香港区曲库会自动转成简体），同一首歌合并成一行。点开播放时，GluSpot 按固定的顺序决定从哪里放。"
    points={["不登录也能搜；登录后可以播放、收藏和同步平台歌单", "补全音源只放歌手对得上的同一首，拿不准就不放", "实际音质与来源写在播放页上，可随时切换"]}>
    <SourcesDemo />
  </Feature>;
}

export function PlayerSection({ motion, songIndex, setSongIndex }) {
  return <Feature id="player" eyebrow="海 · 播放页" title={<>颜色取自封面，<br />歌词逐字亮起。</>}
    text="下面是横屏与平板上的播放页：左边整块封面，右边歌词，控制收成歌词下沿的一条玻璃。下方的设置对应应用里「歌词字体」等选项，改动立刻生效。"
    points={["背景：纯色 / 灵动；纯色可开「随副歌变色」", "歌词：字重、字号、左对齐或居中、远处模糊", "译文可开关，字号单独调"]}>
    <PlayerDemo motion={motion} songIndex={songIndex} setSongIndex={setSongIndex} />
  </Feature>;
}

export function HomeSection() {
  return <Feature id="home" eyebrow="库 · 首页卡片（6.53）" title={<>卡片想多大，<br />就拉多大。</>}
    text="首页和歌单页都能像控制中心一样编辑。点下面的「编辑首页」试试：换列数、换卡片大小、移除再撤回。"
    points={["卡片宽度可拉满所有列，高度最高 4 格；只占一列的卡片最高 2 格", "加、删、改大小、换列数时，其余卡片滑到空位", "撤回删除时，封面一张张从垃圾桶飞回原位（可关）"]}>
    <HomeGrid />
  </Feature>;
}

export function MacSection({ motion }) {
  return <Feature id="mac" eyebrow="岛 · macOS" title={<>Mac 的顶上，<br />有一座岛。</>}
    text="岛贴在屏幕顶端，收起时只露出封面和一行歌词；点一下展开成卡片：歌名、两颗玻璃方键和上下三行歌词。Windows 版的岛则可以自由悬浮、贴顶，或嵌进任务栏。"
    points={["外观：玻璃或纯色；纯色跟着副歌变色，文字颜色随底色深浅变", "每次启动识别这台 Mac 有没有刘海，也可以手动改", "切歌时从封面扩散涟漪光，按播放键有按压光环"]}>
    <MacIsland motion={motion} />
  </Feature>;
}

/* ---------- More ---------- */
const MORE = [
  { icon: UserFocus, title: "歌手主页", text: "多个平台的歌合并展示，可加载全部歌曲；专辑、简介与 MV，配色取自歌手头像。" },
  { icon: ChartBar, title: "排行榜", text: "歌曲榜与歌手榜由多个平台合并排名，每行标出在各平台的名次，也能放到首页做卡片。" },
  { icon: Microphone, title: "私人 DJ", text: "漫游时，歌与歌之间有人轻声播报；音色可以在播放页选择并试听。" },
  { icon: Broadcast, title: "投放", text: "AirPlay 2（HomePod、Apple TV、Mac）与 DLNA。" },
  { icon: CloudArrowUp, title: "GluSpot 自己的歌单", text: "跨平台收藏，可用 WebDAV（如坚果云）在设备之间同步。" },
  { icon: Columns, title: "横屏与平板两栏", text: "左边是来时的页面，右边是点开的内容；标签栏与播放条并排。" },
];

export function More() {
  return <section className="section more" id="more" aria-labelledby="more-title">
    <div className="shell">
      <div className="head" data-rv>
        <span className="eyebrow">声 · 还有这些</span>
        <h2 id="more-title">听歌之外的小事，也想好了。</h2>
      </div>
      <div className="more-grid">
        <article className="card sleep-card spot" data-rv>
          <span className="point-icon"><MoonStars size={20} /></span>
          <h3>睡眠定时</h3>
          <p>和应用里同一根滑条：1 分钟到 6 小时 41 分，越往右走得越快。可暂停、取消，或播完本首再停。</p>
          <SleepDemo />
        </article>
        {MORE.map((item, i) => <article key={item.title} className="card spot" data-rv style={{ "--d": `${(i % 3) * 60}ms` }}>
          <span className="point-icon"><item.icon size={20} /></span><h3>{item.title}</h3><p>{item.text}</p>
        </article>)}
      </div>
      <p className="fine more-note">以上为 iOS、Android 与 macOS 新版界面的功能，个别功能因平台而异（例如桌面小组件、入睡检测仅安卓），以各版本发行说明为准。</p>
    </div>
  </section>;
}

/* ---------- Download ---------- */
function bytes(size) {
  return size ? `${(size / 1048576).toFixed(size > 10485760 ? 0 : 1)} MB` : "";
}

export function Download({ releases, loading, motion }) {
  return <section className="section download" id="download" aria-labelledby="download-title">
    <div className="shell">
      <div className="head center" data-rv>
        <AppIcon size={88} className="download-icon" />
        <span className="eyebrow">下载</span>
        <h2 id="download-title">选择你的平台。</h2>
        <p>四个平台共用同一个图标。每个平台跟随各自最新公开的发行版（包含测试版），文件直接来自 GitHub Release。</p>
      </div>
      <div className="platforms">
        {Object.entries(PLATFORM_INFO).map(([id, info], i) => {
          const release = releases[id];
          return <article key={id} className="platform card spot" data-rv style={{ "--d": `${i * 70}ms` }}>
            <header><AppIcon size={52} /><span><b>{info.name}</b><small>{info.req}</small></span><info.Icon size={22} weight="fill" className="os" /></header>
            <div className="version">
              {loading
                ? <><CatLoader running={motion} label="正在获取最新版本" /><span>正在获取最新版本…</span></>
                : release.version ? <><b>{release.version}</b><span>{info.kind}{release.file?.size ? ` · ${bytes(release.file.size)}` : ""}</span></>
                  : <span>暂时无法读取版本，请前往发行列表</span>}
            </div>
            <p className="fine">{info.note}</p>
            <div className="platform-actions">
              <a className="btn small" href={release.file?.url ?? release.url} target="_blank" rel="noreferrer" aria-label={`下载 ${info.name} 版 GluSpot${release.version ? ` ${release.version}` : ""}`}>
                下载{release.version ? ` ${release.version}` : ""}<ArrowUpRight size={15} />
              </a>
              <a className="text-link" href={release.url} target="_blank" rel="noreferrer">发行说明</a>
            </div>
          </article>;
        })}
      </div>
    </div>
  </section>;
}

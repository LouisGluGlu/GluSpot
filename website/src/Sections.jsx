import { useEffect, useRef, useState } from "react";
import {
  AndroidLogo, AppleLogo, ArrowDown, ArrowUpRight, Broadcast, ChartBar, Check, CloudArrowUp, Columns, Copy, DeviceMobile,
  Island, Microphone, MoonStars, MusicNotes, SquaresFour, UserFocus, Waves, WindowsLogo,
} from "@phosphor-icons/react";
import { SONGS } from "./data.js";
import { AppIcon, CatLoader } from "./Cat.jsx";
import { Cover } from "./Phone.jsx";
import { HomeGrid } from "./HomeGrid.jsx";
import { MacIsland } from "./MacIsland.jsx";
import { PlayerDemo, SleepDemo, SourcesDemo } from "./Demos.jsx";
import { HERO_PLATFORMS, HeroDevice, MORPH_INTERVAL_MS } from "./HeroDevice.jsx";
import { TourDuo } from "./TourDuo.jsx";
import { onFrame, useClock, useMagnetic } from "./lib/motion.js";
import { EVERGREEN_URLS, REPO, RECORDS_VERSION, allPlatformsAt, compareVersions, pickNewestRelease } from "./releases.js";

export const PLATFORM_INFO = {
  windows: { name: "Windows", Icon: WindowsLogo, req: "Windows 10 1809+ / 11 · x64", kind: "安装版与便携版",
    note: "安装版支持原地升级。便携版请完整解压后运行 GluSpot.exe。两个版本均未签名。" },
  macos: { name: "macOS", Icon: AppleLogo, req: "macOS 26+ · Apple 芯片", kind: "DMG 安装包",
    note: "打开 DMG，把 GluSpot 拖进「应用程序」。支持顶部音乐岛。当前安装包未经 Apple 公证。" },
  ios: { name: "iOS", Icon: DeviceMobile, req: "iOS 26+", kind: "未签名 IPA",
    note: "适用于 iPhone 和 iPad。下载 IPA 后，请使用自己的签名或侧载工具完成安装。" },
  android: { name: "Android", Icon: AndroidLogo, req: "Android 8.0+ · 64 位 ARM", kind: "APK 安装包",
    note: "支持桌面小组件与无线投放。请在搭载 64 位 ARM 处理器的设备上安装 APK。" },
};

/* ---------- Hero: what GluSpot is, with the 4-platform morphing device beside it ---------- */
const MORPH_ORDER = HERO_PLATFORMS.map(p => p.id);

export function Hero({ releases, ready, motion }) {
  const inner = useRef(null);
  const primary = useMagnetic(), ghost = useMagnetic(0.18);
  const [clockHost, seconds] = useClock(motion && ready);
  const [platform, setPlatform] = useState("ios");
  const [paused, setPaused] = useState(false);
  const [cycleKey, setCycleKey] = useState(0);

  useEffect(() => {
    if (!motion || !ready || paused) return;
    const timer = window.setTimeout(() => {
      setPlatform(prev => MORPH_ORDER[(MORPH_ORDER.indexOf(prev) + 1) % MORPH_ORDER.length]);
    }, MORPH_INTERVAL_MS);
    return () => clearTimeout(timer);
  }, [platform, motion, ready, paused, cycleKey]);

  const pickPlatform = id => {
    setPlatform(id);
    setCycleKey(k => k + 1);
  };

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
  const latest = pickNewestRelease(releases);
  const autoRunning = motion && ready && !paused;
  return <section className={`hero${ready ? " ready" : ""}`} aria-labelledby="hero-title">
    <div className="aurora" aria-hidden="true"><i /><i /><i /><b /></div>
    <div ref={inner} className="hero-inner">
      <div className="hero-copy">
        <a className="badge" href={latest.version ? latest.url : `${REPO}/releases/latest`} target="_blank" rel="noreferrer">
          <b>{latest.version ? `v${latest.version}` : "最新版"}</b><span>公开版 · Windows / macOS / iOS / Android</span>
        </a>
        <h1 id="hero-title"><span className="line"><span>从一首歌，</span></span><span className="line"><span>听到整张。</span></span></h1>
        <p className="hero-sub">GluSpot 是一款开源音乐播放器。一次搜索，找遍多个在线曲库。展开播放页，看歌词逐字亮起，或把歌收进桌面顶端的音乐岛。</p>
        <div className="hero-actions">
          <a ref={primary} className="btn primary" href="#download">下载公开版<ArrowDown size={17} /></a>
          <a ref={ghost} className="btn ghost" href="#records">{allPlatformsAt(releases, RECORDS_VERSION) ? "试试唱片" : `${RECORDS_VERSION} 预览`}<ArrowDown size={17} /></a>
        </div>
        <div className="hero-platforms" role="group" aria-label="切换预览平台">
          {Object.entries(PLATFORM_INFO).map(([id, { name, Icon }]) => {
            const active = platform === id;
            return <button key={id} type="button" className={`plat-pill${active ? " on" : ""}`}
              aria-pressed={active} onClick={() => pickPlatform(id)}>
              <Icon size={16} weight="fill" />
              <span>{name}</span>
              {active && autoRunning && <i key={`${id}-${cycleKey}`} className="pill-bar" style={{ "--ms": `${MORPH_INTERVAL_MS}ms` }} aria-hidden="true" />}
            </button>;
          })}
        </div>
      </div>
      <div className="hero-device" ref={clockHost}>
        <HeroDevice platform={platform} seconds={seconds} onHoverChange={setPaused} />
      </div>
    </div>
  </section>;
}

/* ---------- Overview: the product in five parts (README: 岛 · 海 · 源 · 声 · DJ) ---------- */
const PILLARS = [
  { id: "sources", icon: MusicNotes, name: "源", title: "一次搜索，多源汇流", text: "免登录搜索，重复歌曲合为一行。遇到只有试听的歌曲，可以用自己添加的音源查找完整版。" },
  { id: "player", icon: Waves, name: "海", title: "色随封面，词逐字亮", text: "底色采自专辑封面，副歌到来时整页平滑换色——这就是海平面。逐字歌词、译文、字重与模糊，全按你的眼睛来调。" },
  { id: "home", icon: SquaresFour, name: "库", title: "首页，交给你自己排", text: "每日推荐、漫游、榜单和置顶歌单都是卡片。拖位置、拉大小、换列数；删错了，封面会从垃圾桶里一张张飞回来。" },
  { id: "mac", icon: Island, name: "岛", title: "屏幕顶上的一座小岛", text: "Mac 上开机即认出有无刘海，底沿溶出清透液态玻璃；Windows 上同源呈现顶部灵动岛，全屏时安静收进任务栏。" },
  { id: "more", icon: Broadcast, name: "声", title: "听歌之外，一样顺手", text: "AirPlay 2 与 DLNA 随手投放；私人 DJ 在曲间轻声说话；睡眠定时拉到顺手的时长，临近结束温柔渐弱。" },
];

export function Overview() {
  return <section className="section overview" id="what" aria-labelledby="what-title">
    <div className="shell">
      <div className="head" data-rv>
        <span className="eyebrow">关于 GluSpot</span>
        <h2 id="what-title">从找歌到播放，<br />一路听下去。</h2>
        <p>在手机上整理歌单，回到桌前用音乐岛看歌词。下面的演示可以直接操作，试试搜索、切换背景，或重新排列首页。</p>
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

/* ---------- Tour: the new interface on Tablet + Phone, step by step ---------- */
const BACKGROUNDS = [["sea", "纯色 · 随副歌变色"], ["solid", "纯色"], ["flow", "灵动"]];
const STEPS = [
  { id: "home", eyebrow: "推荐", title: "首页是一组活卡片", text: "每日推荐、漫游、榜单与置顶歌单错落排开。长按即可拖动、缩放，4 / 3 / 2 列随屏幕变化。" },
  { id: "bars", eyebrow: "标签栏", title: "往下翻，底栏自觉让路", text: "浏览时，四个标签收拢成一枚小圆钮，播放条顺势退到一旁；回滑一瞬即刻复原。" },
  { id: "player", eyebrow: "播放页", title: "一点，步入整片海", text: "底色采自当前封面；五秒不动后按键静静退场，只留封面、歌词与一线进度微光。" },
  { id: "lyrics", eyebrow: "歌词", title: "轻点歌名，词铺满屏", text: "封面退至一侧，当前句逐字点亮，译文轻衬其下，远句自然虚化，间奏还有律动圆点。" },
  { id: "sea", eyebrow: "背景", title: "纯色、灵动，与海平面", text: "纯色沉静耐看；打开「随副歌变色」，副歌响起时整页漫过第二主题色；灵动则让封面光影缓缓流动。", backgrounds: true },
];

export function Tour({ motion, songIndex, setSongIndex }) {
  const [step, setStep] = useState(0);
  const [background, setBackground] = useState("sea");
  const [clockHost, seconds] = useClock(motion && step >= 2);
  const stepsRef = useRef(null);
  const railFillRef = useRef(null);
  const song = SONGS[songIndex];

  // Smooth 60fps scroll-linked step tracking anchored to the visual center of the viewport.
  useEffect(() => {
    const compute = () => {
      const container = stepsRef.current;
      if (!container) return false;
      const nodes = Array.from(container.querySelectorAll(".tour-step"));
      if (!nodes.length) return false;
      const narrow = window.matchMedia("(max-width: 780px)").matches;
      const anchorY = narrow ? window.innerHeight * 0.68 : window.innerHeight * 0.52;
      let best = 0;
      let bestDist = Infinity;
      const centers = nodes.map(node => {
        const r = node.getBoundingClientRect();
        return r.top + r.height * 0.5;
      });
      centers.forEach((cy, i) => {
        const d = Math.abs(cy - anchorY);
        if (d < bestDist) { bestDist = d; best = i; }
      });
      setStep(prev => (prev === best ? prev : best));
      if (railFillRef.current && centers.length > 1) {
        const span = centers[centers.length - 1] - centers[0];
        const p = span > 0 ? Math.min(1, Math.max(0, (anchorY - centers[0]) / span)) : 0;
        railFillRef.current.style.transform = `scaleY(${p.toFixed(4)})`;
      }
      return false;
    };
    compute();
    return onFrame(compute);
  }, []);

  const jumpToStep = i => {
    setStep(i);
    const node = stepsRef.current?.querySelectorAll(".tour-step")?.[i];
    if (node) node.scrollIntoView({ behavior: "smooth", block: "center" });
  };

  return <section className="section tour" id="tour" aria-labelledby="tour-title">
    <div className="shell">
      <div className="head" data-rv>
        <span className="eyebrow">新版界面 · iOS · Android · macOS</span>
        <h2 id="tour-title">五步，看清新版界面。</h2>
        <p>macOS 与 iOS 用纯 SwiftUI 写就，Android 用 Compose 同源呈现。向下滚动，平板与手机在右侧同步演示每一处巧思。</p>
      </div>
      <div className="tour-body">
        <div className="tour-steps" ref={stepsRef}>
          <span className="tour-rail" aria-hidden="true"><i ref={railFillRef} /></span>
          {STEPS.map((item, i) => <article key={item.id} className={`tour-step${i === step ? " on" : ""}`} data-step={i} onClick={() => jumpToStep(i)}>
            <span className="step-index">{String(i + 1).padStart(2, "0")}<small>{item.eyebrow}</small></span>
            <h3>{item.title}</h3>
            <p>{item.text}</p>
            {item.backgrounds && <div className="seg small" role="group" aria-label="播放页背景">
              {BACKGROUNDS.map(([value, label]) => <button key={value} type="button" aria-pressed={background === value} onClick={event => { event.stopPropagation(); jumpToStep(i); setBackground(value); }}>{label}</button>)}
            </div>}
          </article>)}
        </div>
        <div className="tour-stage" ref={clockHost}>
          <TourDuo song={song} step={step} stepTitle={STEPS[step].title} background={background} seconds={seconds} />
          <div className="tour-controls">
            <div className="tour-progress" role="group" aria-label="切换步骤">
              {STEPS.map((item, i) => <button key={item.id} type="button" className={i === step ? "on" : ""} aria-label={`第 ${i + 1} 步：${item.title}`} aria-pressed={i === step} onClick={() => jumpToStep(i)} />)}
            </div>
            <div className="song-picks" role="group" aria-label="切换演示歌曲">
              {SONGS.map((item, i) => <button key={item.tone} type="button" aria-pressed={i === songIndex} aria-label={`${item.artist} · ${item.title}`} onClick={() => setSongIndex(i)}><Cover song={item} /></button>)}
            </div>
            <small>平板与手机同步示意 · 静音演示</small>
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
  return <Feature id="sources" eyebrow="源 · 搜索与播放" title={<>一次搜索，<br />多源同查。</>}
    text="同时查遍多个在线曲库（香港区曲库自动转简体），同一首歌合为一行。点下播放，GluSpot 按清晰顺位替你挑出最合适的那一条。"
    points={["无需登录即可搜索，登录后按账号权限播放、收藏和同步歌单", "可以添加自己有权使用的音源。开启智能匹配后，GluSpot 会核对歌手和曲名", "实际音质与来源明明白白写在播放页，随时切换"]}>
    <SourcesDemo />
  </Feature>;
}

export function PlayerSection({ motion, songIndex, setSongIndex }) {
  return <Feature id="player" eyebrow="海 · 播放页" title={<>色采封面，<br />词逐字亮。</>}
    text="横屏与大屏上，封面与逐字歌词左右分庭，播放条收成歌词下沿的一道玻璃。下面的选项与客户端同步，点一下立刻看见变化。"
    points={["纯色与灵动双背景；纯色可开「随副歌变色」", "字重、字号、对齐、远处景深模糊都能细调", "译文随点随开，字号单独控制"]}>
    <PlayerDemo motion={motion} songIndex={songIndex} setSongIndex={setSongIndex} />
  </Feature>;
}

export function HomeSection() {
  return <Feature id="home" eyebrow="库 · 首页卡片" title={<>卡片想多大，<br />便拉多大。</>}
    text="像整理控制中心一样打理你的音乐首页。点开「编辑首页」，换列数、拉大小、删掉再撤回——看封面怎么从桶里飞回来。"
    points={["宽度可拉满全列，高度最高 4 格；单列最高 2 格", "增删、缩放或换列数时，其余卡片顺势滑入空位", "撤回删除时，封面一张张从垃圾桶飞回原位（可关）"]}>
    <HomeGrid />
  </Feature>;
}

export function MacSection({ motion }) {
  return <Feature id="mac" eyebrow="岛 · macOS" title={<>顶缘之上，<br />栖着一座岛。</>}
    text="贴着屏幕顶缘安静收起，点一下顺势向下展开。玻璃外观在底沿溶出清透液态玻璃，纯色外观则随副歌整块变色；有刘海时，歌词还能停在岛左、岛下或岛右。"
    points={["玻璃：主体实色向底沿渐变溶出玻璃边；纯色：无玻璃边，顶沿细黑线过渡至全实色", "开机自动识别这台 Mac 有无刘海，手动偏好同样记住", "切歌从封面泛起涟漪光，按下播放自带按压光环"]}>
    <MacIsland motion={motion} />
  </Feature>;
}

/* ---------- More ---------- */
const MORE = [
  { icon: UserFocus, title: "歌手主页", text: "跨平台归并同一歌手的作品，可加载完整曲目；专辑、简介与 MV 一应俱全，配色取自歌手头像。" },
  { icon: ChartBar, title: "综合排行榜", text: "歌曲榜与歌手榜合并多源排名，每行标出各平台名次，也能直接钉在首页做卡片。" },
  { icon: Microphone, title: "私人 DJ", text: "漫游时，歌与歌之间有人轻声串场；多种音色在播放页随时试听切换。" },
  { icon: Broadcast, title: "无线投放", text: "支持 AirPlay 2（HomePod、Apple TV、Mac）与 DLNA，把声音交给房间里顺手的音箱。" },
  { icon: CloudArrowUp, title: "自有歌单与同步", text: "跨平台收拢喜欢的歌，通过 WebDAV（如坚果云）在你的设备之间保持一致。" },
  { icon: Columns, title: "横屏与平板两栏", text: "左侧留住来路，右侧展开内容；标签栏与播放条自然并排，不浪费一寸大屏。" },
];

export function More() {
  return <section className="section more" id="more" aria-labelledby="more-title">
    <div className="shell">
      <div className="head" data-rv>
        <span className="eyebrow">声 · 细节之处</span>
        <h2 id="more-title">细节，藏在每天听歌里。</h2>
      </div>
      <div className="more-grid">
        <article className="card sleep-card spot" data-rv>
          <span className="point-icon"><MoonStars size={20} /></span>
          <h3>睡眠定时</h3>
          <p>与应用同款非线性曲线：1 分钟到 6 小时 41 分，短时精准、长时顺手。选个预设，或者顺着滑轨往右拉到底试试。</p>
          <SleepDemo />
        </article>
        {MORE.map((item, i) => <article key={item.title} className="card spot" data-rv style={{ "--d": `${(i % 3) * 60}ms` }}>
          <span className="point-icon"><item.icon size={20} /></span><h3>{item.title}</h3><p>{item.text}</p>
        </article>)}
      </div>
      <p className="fine more-note">以上为 Windows、macOS、iOS 与 Android 四端原生界面的主要能力，部分特性依系统而异（桌面小组件与入睡检测见 Android；Fluent 风格、桌面播放器跟随与多设备合唱见 Windows），详见各版本发行说明。</p>
    </div>
  </section>;
}

/* ---------- Download ---------- */
function bytes(size) {
  return size ? `${(size / 1048576).toFixed(size > 10485760 ? 0 : 1)} MB` : "";
}

export function Download({ releases, loading, motion }) {
  const [copiedId, setCopiedId] = useState(null);
  const copyTimer = useRef(null);

  useEffect(() => () => clearTimeout(copyTimer.current), []);

  const copySha = (id, sha256) => {
    if (!sha256 || !navigator.clipboard?.writeText) return;
    navigator.clipboard.writeText(sha256).then(() => {
      setCopiedId(id);
      clearTimeout(copyTimer.current);
      copyTimer.current = window.setTimeout(() => setCopiedId(prev => (prev === id ? null : prev)), 1800);
    }).catch(() => {});
  };

  return <section className="section download" id="download" aria-labelledby="download-title">
    <div className="shell">
      <div className="head center" data-rv>
        <AppIcon size={88} className="download-icon" />
        <span className="eyebrow">公开发行版</span>
        <h2 id="download-title">下载 GluSpot。</h2>
        <p>选择你的设备，查看对应的公开版本。下载优先使用加速镜像，也可前往 GitHub 查看发行说明与文件校验值。</p>
      </div>
      <div className="platforms">
        {Object.entries(PLATFORM_INFO).map(([id, info], i) => {
          const release = releases[id];
          const primaryHref = release.file?.url ?? EVERGREEN_URLS[id] ?? release.url;
          const portableZip = id === "windows" ? (release.files?.[1]?.url ?? EVERGREEN_URLS.windowsZip) : null;
          const githubBackup = release.file?.githubUrl && release.file.githubUrl !== release.file.url ? release.file.githubUrl : null;
          const notesHref = release.version ? release.url : `${REPO}/releases/latest`;
          const sha256 = release.file?.sha256;
          return <article key={id} className="platform card spot" data-rv style={{ "--d": `${i * 70}ms` }}>
            <header><AppIcon size={52} /><span><b>{info.name}</b><small>{id === "ios" && release.version && compareVersions(release.version, RECORDS_VERSION) >= 0 ? "iOS 17+" : info.req}</small></span><info.Icon size={22} weight="fill" className="os" /></header>
            <div className="version">
              {loading
                ? <><CatLoader running={motion} label="正在获取最新版本" /><span>正在获取最新版本…</span></>
                : release.version ? <><b>{release.version}</b><span>{info.kind}{release.file?.size ? ` · ${bytes(release.file.size)}` : ""}</span></>
                  : <span>实时直连最新发行版</span>}
            </div>
            <p className="fine">{info.note}</p>
            <div className="platform-footer">
              <div className="platform-actions">
                <a className="btn small" href={primaryHref} target="_blank" rel="noreferrer" aria-label={`下载 ${info.name} 版 GluSpot${release.version ? ` ${release.version}` : " 最新版"}`}>
                  下载{release.version ? ` ${release.version}` : "最新版"}<ArrowUpRight size={15} />
                </a>
                <div className="platform-links">
                  {portableZip && <a className="text-link" href={portableZip} target="_blank" rel="noreferrer">便携版 ZIP</a>}
                  {githubBackup && <a className="text-link" href={githubBackup} target="_blank" rel="noreferrer">GitHub 备用</a>}
                  <a className="text-link" href={notesHref} target="_blank" rel="noreferrer">发行说明</a>
                </div>
              </div>
              {sha256 && <button type="button" className={`sha-line${copiedId === id ? " copied" : ""}`}
                onClick={() => copySha(id, sha256)} title={`点击复制完整 SHA-256：${sha256}`}
                aria-label={`复制 ${info.name} 安装包 SHA-256 校验值`}>
                <span>SHA-256</span>
                <code>{copiedId === id ? "已复制完整校验值" : `${sha256.slice(0, 10)}…${sha256.slice(-8)}`}</code>
                {copiedId === id ? <Check size={12} weight="bold" /> : <Copy size={12} />}
              </button>}
            </div>
          </article>;
        })}
      </div>
    </div>
  </section>;
}

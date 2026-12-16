import { useEffect, useRef, useState } from "react";
import {
  AndroidLogo, AppleLogo, ArrowDown, Broadcast, VinylRecord, ChartBar, Check, CloudArrowUp, Columns, Copy, DeviceMobile,
  ClockCounterClockwise, FolderOpen, Island, Microphone, MoonStars, PictureInPicture, MusicNotes, SquaresFour, UserFocus, Waves, WindowsLogo,
} from "@phosphor-icons/react";
import { FirstRecord } from "./FirstRecord.jsx";
import { SONGS } from "./data.js";
import { AppIcon, CatLoader } from "./Cat.jsx";
import { Cover } from "./Phone.jsx";
import { HomeGrid } from "./HomeGrid.jsx";
import { MacIsland } from "./MacIsland.jsx";
import { PlayerDemo, SleepDemo, SourcesDemo } from "./Demos.jsx";
import { HERO_PLATFORMS, HeroDevice, MORPH_INTERVAL_MS } from "./HeroDevice.jsx";
import { TourDuo } from "./TourDuo.jsx";
import { onFrame, useClock, useInView, useMagnetic } from "./lib/motion.js";
import { EVERGREEN_URLS, REPO, RECORDS_VERSION, allPlatformsAt, iosRequirement, pickNewestRelease } from "./releases.js";

export const PLATFORM_INFO = {
  windows: { name: "Windows", Icon: WindowsLogo, req: "Windows 10 1809+ / 11 · x64", kind: "安装版 EXE",
    note: "安装版可覆盖升级。便携版请完整解压，再运行 GluSpot.exe。两版均未签名。" },
  macos: { name: "macOS", Icon: AppleLogo, req: "macOS 26+ · Apple 芯片", kind: "DMG",
    note: "打开 DMG，将 GluSpot 拖入「应用程序」。该版本未经 Apple 公证。" },
  ios: { name: "iOS", Icon: DeviceMobile, kind: "IPA",
    note: "iPhone 和 iPad 共用一个未签名 IPA。安装前，请使用自签或侧载工具完成签名。" },
  android: { name: "Android", Icon: AndroidLogo, req: "Android 8.0+ · 64 位 ARM", kind: "APK",
    note: "打开 APK 按提示安装。在「我的 → 播放与启动」设置游戏同播或指定应用播放规则。" },
};

/* ---------- Cover, record and platform gallery ---------- */
const MORPH_ORDER = HERO_PLATFORMS.map(p => p.id);

export function Hero({ releases, ready, motion, songIndex, setSongIndex }) {
  const primary = useMagnetic(), ghost = useMagnetic(0.18);
  const song = SONGS[songIndex];
  const latest = pickNewestRelease(releases);
  const released = allPlatformsAt(releases, RECORDS_VERSION);
  return <section className={`hero${ready ? " ready" : ""}`} aria-labelledby="hero-title"
    style={{ "--press-light": song.glow, "--press-dark": song.sea[0] }}>
    <div className="hero-inner">
      <div className="hero-copy">
        <a className="issue" href={latest.version ? latest.url : `${REPO}/releases/latest`} target="_blank" rel="noreferrer">
          <span>GluSpot {latest.version || ""}</span><i/>开源音乐播放器
        </a>
        <h1 id="hero-title"><span className="line"><span>喜欢这一首，</span></span><span className="line"><span>就听一整张。</span></span></h1>
        <p className="hero-sub">导入本地音乐，或一次搜索多个曲库。<br/>翻开专辑，黑胶转起来，歌词写上封面。</p>
        <div className="hero-actions">
          <a ref={primary} className="btn primary" href="#download"><ArrowDown size={19} weight="bold" />下载 GluSpot</a>
          <a ref={ghost} className="btn ghost" href="#records"><VinylRecord size={20} />{released ? "试试唱片" : `${RECORDS_VERSION} 预览`}</a>
        </div>
        <a href="#what" className="hero-systems">Windows <i/> macOS <i/> iOS <i/> Android</a>
      </div>
      <FirstRecord motion={motion && ready} songIndex={songIndex} setSongIndex={setSongIndex} />
    </div>
    <div className="hero-edge shell"><a href="#records"><ArrowDown size={14}/>向下探索</a><span>网页示意 · 无声演示</span></div>
  </section>;
}

function DeviceGallery({ motion, songIndex }) {
  const [stage, visible] = useInView();
  const [clockHost, seconds] = useClock(motion);
  const [platform, setPlatform] = useState("ios");
  const [paused, setPaused] = useState(false);
  const [manual, setManual] = useState(false);

  useEffect(() => {
    if (!motion || !visible || paused || manual) return;
    const timer = window.setTimeout(() => {
      setPlatform(prev => MORPH_ORDER[(MORPH_ORDER.indexOf(prev) + 1) % MORPH_ORDER.length]);
    }, MORPH_INTERVAL_MS);
    return () => clearTimeout(timer);
  }, [platform, motion, visible, paused, manual]);

  const pickPlatform = id => {
    setPlatform(id);
    setManual(true);
  };

  const autoRunning = motion && visible && !paused && !manual;
  return <div className="device-gallery" ref={stage}>
      <div className="head" data-rv>
        <span className="eyebrow">设备</span>
        <h2 id="what-title">小到一座岛。<br/>大到一整屏。</h2>
        <p>手机上，轻点播放条，封面铺开。电脑上，收起播放器，留一句歌词在眼前。</p>
        <div className="hero-platforms" role="group" aria-label="切换预览平台">
          {Object.entries(PLATFORM_INFO).map(([id, { name, Icon }]) => {
            const active = platform === id;
            return <button key={id} type="button" className={`plat-pill${active ? " on" : ""}`}
              aria-pressed={active} onClick={() => pickPlatform(id)}>
              <Icon size={16} weight="fill" />
              <span>{name}</span>
              {active && autoRunning && <i key={id} className="pill-bar" style={{ "--ms": `${MORPH_INTERVAL_MS}ms` }} aria-hidden="true" />}
            </button>;
          })}
        </div>
      </div>
      <div className="hero-device" ref={clockHost}>
        <HeroDevice song={SONGS[songIndex]} platform={platform} seconds={seconds} onHoverChange={setPaused} />
      </div>
  </div>;
}

/* ---------- Overview: the product in five parts (README: 岛 · 海 · 源 · 声 · DJ) ---------- */
const PILLARS = [
  { id: "sources", icon: MusicNotes, name: "源", title: "搜索", text: "记得几个字，也能找歌。" },
  { id: "player", icon: Waves, name: "海", title: "歌词", text: "一句唱起，一行亮起。" },
  { id: "home", icon: SquaresFour, name: "库", title: "首页", text: "把常听的，放在手边。" },
  { id: "mac", icon: Island, name: "岛", title: "音乐岛", text: "不用切窗口，就能切歌。" },
  { id: "more", icon: Broadcast, name: "声", title: "睡眠定时", text: "听完这首，再说晚安。" },
];

export function Overview({ motion, songIndex }) {
  return <section className="section overview" id="what" aria-labelledby="what-title">
    <div className="shell">
      <DeviceGallery motion={motion} songIndex={songIndex} />
      <ol className="pillars">
        {PILLARS.map(item => <li key={item.id}>
          <a href={`#${item.id}`}><item.icon size={21} /><em>{item.name}</em><b>{item.title}</b><span>{item.text}</span></a>
        </li>)}
      </ol>
    </div>
  </section>;
}

/* ---------- Tour: the new interface on Tablet + Phone, step by step ---------- */
const BACKGROUNDS = [["sea", "纯色 · 随副歌变色"], ["solid", "纯色"], ["flow", "灵动"]];
const STEPS = [
  { id: "home", eyebrow: "推荐", title: "打开就有想听的。", text: "今天的推荐、昨天的单曲循环，还有你置顶的歌单，都在首页。" },
  { id: "bars", eyebrow: "标签栏", title: "往下翻，底栏让一让。", text: "标签收成一个小圆点，给歌单多留一行。往回滑，它又回来了。" },
  { id: "player", eyebrow: "播放页", title: "封面，从指尖展开。", text: "点一下播放条，小小的圆形封面展开成方形，背景也染上它的颜色。" },
  { id: "lyrics", eyebrow: "歌词", title: "唱到哪，亮到哪。", text: "当前这句清晰，远处的渐渐虚化。想看译文，就让它跟在原文下面。" },
  { id: "sea", eyebrow: "海平面", title: "副歌来了，换个颜色。", text: "从封面取两种颜色，让主歌和副歌各有一片天。也可以选一个安静的纯色背景。", backgrounds: true },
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
    if (node) node.scrollIntoView({ behavior: motion ? "smooth" : "instant", block: "center" });
  };

  return <section className="section tour" id="tour" aria-labelledby="tour-title">
    <div className="shell">
      <div className="head" data-rv>
        <span className="eyebrow">手机与平板</span>
        <h2 id="tour-title">从播放条，到播放页。</h2>
        <p>往下滑，看同一首歌在两块屏幕上展开。</p>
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
            <small>网页示意 · 静音</small>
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

export function SourcesSection({ setSongIndex }) {
  return <Feature id="sources" eyebrow="搜索" title={<>歌名记一半，<br />也能搜。</>}
    text="输入几个字，多个在线曲库一起找。同一首歌，只出现一次。"
    points={["免登录搜索歌曲、歌手和专辑", "播放和收藏依账号权限而定", "添加已获授权的自定义音源后，可开启智能匹配"]}>
    <SourcesDemo setSongIndex={setSongIndex} />
  </Feature>;
}

export function PlayerSection({ motion, songIndex, setSongIndex }) {
  return <Feature id="player" eyebrow="歌词与海平面" title={<>把这一句，<br />再看一遍。</>}
    text="点一句歌词，回到唱起它的那一秒。横过来，封面和歌词各占一边。"
    points={["跟着副歌，换一种封面里的颜色", "把字放大一点，或让远处的歌词模糊一点", "有译文或注音的歌，可以在原文下方对照着看"]}>
    <PlayerDemo motion={motion} songIndex={songIndex} setSongIndex={setSongIndex} />
  </Feature>;
}

export function HomeSection() {
  return <Feature id="home" eyebrow="首页" title={<>常听的，<br />放在手边。</>}
    text="给喜欢的歌单多留一格。让每天都要看的榜单，排到前面。"
    points={["按屏幕大小选两列、三列或四列", "点「编辑首页」，试着换一张卡片的大小", "删错了，点「撤回」就能找回来"]}>
    <HomeGrid />
  </Feature>;
}

export function MacSection({ motion }) {
  return <Feature id="mac" eyebrow="桌面音乐岛" title={<>抬眼看词。<br />顺手切歌。</>}
    text="在 Mac 和 Windows 上，把音乐留在屏幕边缘。点开小岛，切一首歌，手头的事不用停。"
    points={["在 Mac 上，可把歌词放在刘海左边、右边或下方", "在 Windows 上，也能把小岛放进任务栏", "试试玻璃和纯色两种外观"]}>
    <MacIsland motion={motion} />
  </Feature>;
}

/* ---------- More ---------- */
const MORE = [
  { icon: FolderOpen, title: "导入本地音乐", text: "打开「歌单 → 管理」，选好音乐文件。封面和同名 LRC 歌词会一起读进来。" },
  { icon: ClockCounterClockwise, title: "从上次停下的地方听", text: "开启进度记忆，重新打开时，播放队列和进度都在。点播放，接着听。" },
  { icon: PictureInPicture, title: "切出应用，也能看词", text: "Android 桌面歌词可直接调样式、拖动和固定。iPhone 在播放器「更多」里试用画中画歌词。" },
  { icon: AndroidLogo, title: "谁能打断音乐", text: "在 Android 上，给常用游戏选「混合」，给视频应用选「打断」。需要允许使用情况访问。" },
  { icon: UserFocus, title: "歌手主页", text: "从新作一路往回翻，找找你最早听过的那张专辑。" },
  { icon: ChartBar, title: "综合排行榜", text: "歌曲和歌手都有榜。把常看的那张榜放在首页。" },
  { icon: Microphone, title: "私人 DJ", text: "漫游时，歌与歌之间也有人说说话。声音由你来选。" },
  { icon: Broadcast, title: "无线投放", text: "回到家，把声音交给音箱。Android 支持 AirPlay 和 DLNA。" },
  { icon: CloudArrowUp, title: "歌单同步", text: "把散在各处的歌收进一张歌单。在支持的设备上，用 WebDAV 同步歌单。" },
  { icon: Columns, title: "横屏与平板两栏", text: "一边翻歌单，一边看专辑。选下一张，不用退回去。" },
];

export function More() {
  return <section className="section more" id="more" aria-labelledby="more-title">
    <div className="shell">
      <div className="head" data-rv>
        <span className="eyebrow">更多</span>
        <h2 id="more-title">睡前，听完这一首。</h2>
      </div>
      <div className="more-grid">
        <article className="card sleep-card spot" data-rv>
          <span className="point-icon"><MoonStars size={20} /></span>
          <h3>睡眠定时</h3>
          <p>拉一拉，定好时间。舍不得停在副歌，就选「播完本首再停止」。</p>
          <SleepDemo />
        </article>
        {MORE.map((item, i) => <article key={item.title} className="card spot" data-rv style={{ "--d": `${(i % 3) * 60}ms` }}>
          <span className="point-icon"><item.icon size={20} /></span><h3>{item.title}</h3><p>{item.text}</p>
        </article>)}
      </div>
      <p className="fine more-note">睡眠定时为手机端网页示意。投放、同步和私人 DJ 等功能依设备与账号而异。</p>
    </div>
  </section>;
}

/* ---------- Download ---------- */
function fileSize(file) {
  return file?.size ? ` · ${(file.size / 1e6).toFixed(file.size > 1e7 ? 0 : 1)} MB` : "";
}

export function Download({ releases, loading, motion }) {
  const [copyResult, setCopyResult] = useState(null);
  const copyTimer = useRef(null);

  useEffect(() => () => clearTimeout(copyTimer.current), []);

  const copySha = async (id, sha256) => {
    let copied = false;
    try {
      await navigator.clipboard.writeText(sha256);
      copied = true;
    } catch {
      // Keep the entire digest selectable if clipboard access isn't available.
    }
    setCopyResult({ id, copied });
    clearTimeout(copyTimer.current);
    if (copied) copyTimer.current = window.setTimeout(() => setCopyResult(null), 1800);
  };

  return <section className="section download" id="download" aria-labelledby="download-title">
    <div className="shell">
      <div className="head center" data-rv>
        <AppIcon size={88} className="download-icon" />
        <span className="eyebrow">公开发行版</span>
        <h2 id="download-title">下载 GluSpot</h2>
        <p>一款开源播放器，四个平台。</p>
      </div>
      <div className="platforms">
        {Object.entries(PLATFORM_INFO).map(([id, info], i) => {
          const release = releases[id];
          const primaryHref = release.file?.url ?? EVERGREEN_URLS[id] ?? release.url;
          const portableZip = id === "windows" ? (release.files?.[1]?.url ?? EVERGREEN_URLS.windowsZip) : null;
          const githubBackup = release.file?.githubUrl && release.file.githubUrl !== release.file.url ? release.file.githubUrl : null;
          const notesHref = release.version ? release.url : `${REPO}/releases/latest`;
          const files = release.files ?? [release.file];
          const requirement = id === "ios" ? iosRequirement(release.version) : info.req;
          return <article key={id} className="platform card spot" data-rv style={{ "--d": `${i * 70}ms` }}>
            <header><info.Icon size={29} weight="fill" /><h3>{info.name}</h3></header>
            <p className="requirement">{requirement}</p>
            <div className="version">
              {loading
                ? <><CatLoader running={motion} label="正在获取最新版本" />正在获取版本…</>
                : release.version ? <b>{release.version}</b> : "最新发行版"}
            </div>
            <p className="fine">{info.note}</p>
            <div className="platform-footer">
              <a className="btn small" href={primaryHref} target="_blank" rel="noreferrer"
                aria-label={`下载 ${info.name} 版 GluSpot ${release.version || "最新版"} ${info.kind}`}>
                <ArrowDown size={16} weight="bold" />下载 {info.kind}{fileSize(release.file)}
              </a>
              <div className="platform-links">
                {portableZip && <a className="text-link" href={portableZip} target="_blank" rel="noreferrer">便携版 ZIP{fileSize(files[1])}</a>}
                {githubBackup && <a className="text-link" href={githubBackup} target="_blank" rel="noreferrer">GitHub 备用</a>}
                <a className="text-link" href={notesHref} target="_blank" rel="noreferrer">发行说明</a>
              </div>
              <div className="digests">
                {files.map((file, index) => {
                  if (!file?.sha256) return null;
                  const key = file.name;
                  const kind = index ? "ZIP" : info.kind;
                  const copied = copyResult?.id === key && copyResult.copied;
                  return <div key={key}>
                    <button type="button" className={`sha-line${copied ? " copied" : ""}`}
                      onClick={() => copySha(key, file.sha256)} title={file.sha256}
                      aria-label={`复制 ${info.name} ${kind} SHA-256 校验值`}>
                      <span>{files.length > 1 ? (index ? "ZIP" : "EXE") : "SHA-256"}</span>
                      <code aria-live="polite">{copied ? "已复制 SHA-256" : `${file.sha256.slice(0, 9)}…${file.sha256.slice(-7)}`}</code>
                      {copied ? <Check size={14} weight="bold" /> : <Copy size={14} />}
                    </button>
                    {copyResult?.id === key && !copied && <code className="manual-sha">{file.sha256}</code>}
                  </div>;
                })}
              </div>
            </div>
          </article>;
        })}
      </div>
    </div>
  </section>;
}

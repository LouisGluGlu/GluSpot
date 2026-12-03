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
    note: "经典桌面岛体验：可自由悬浮、贴顶或嵌入任务栏，支持系统媒体跟随与多设备合唱。未签名测试版，首次运行可能需在 SmartScreen 中选择「仍要运行」。" },
  macos: { name: "macOS", Icon: AppleLogo, req: "macOS 26+ · Apple 芯片", kind: "DMG 安装包",
    note: "SwiftUI 原生新版界面，自带可自动识别刘海的桌面顶部岛与完整应用图标。未公证，首次打开请在「访达」中右键 → 打开。" },
  ios: { name: "iOS", Icon: DeviceMobile, req: "iOS 26+", kind: "未签名 IPA",
    note: "SwiftUI 原生新版界面，轻盈贴合系统交互与原生播放控制。提供未签名 IPA，使用自签或侧载工具签名后即可安装。" },
  android: { name: "Android", Icon: AndroidLogo, req: "Android 8.0+ · 64 位 ARM", kind: "APK 安装包",
    note: "原生新版界面，附带桌面小组件与无线投放。与此前正式版同一签名，可直接覆盖升级。" },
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
          <b>{latest.version ? `v${latest.version}` : "最新版"}</b><span>原生新版界面已登陆 macOS · iOS · Android</span>
        </a>
        <h1 id="hero-title"><span className="line"><span>音乐，</span></span><span className="line"><span>随心而动。</span></span></h1>
        <p className="hero-sub">一款开源的跨平台音乐播放器。一次搜索贯通多个在线曲库，缺源自动补全；整页色彩随封面与副歌起伏，歌词逐字流淌；在桌面端，它收拢成屏幕顶端的一座小岛，听歌从不打扰专注。</p>
        <div className="hero-actions">
          <a ref={primary} className="btn primary" href="#download">免费下载<ArrowDown size={17} /></a>
          <a ref={ghost} className="btn ghost" href="#what">看看它能做什么<ArrowDown size={17} /></a>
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
  { id: "sources", icon: MusicNotes, name: "源", title: "一处搜索，多源汇流", text: "同时检索多个在线音乐曲库，同一首歌自动归并；免登录即可搜索。遇到无版权或仅限试听的曲目，自动匹配并补全可用音源。" },
  { id: "player", icon: Waves, name: "海", title: "色随封面，词逐字亮", text: "整页底色取自专辑封面，副歌到来时如潮水般平滑换色（海平面）；歌词逐字亮起、译文在下，字重、字号、对齐与模糊皆可微调。" },
  { id: "home", icon: SquaresFour, name: "库", title: "首页卡片，任你排布", text: "每日推荐、私人漫游、综合榜单与置顶歌单皆化作可编辑卡片——自由拖拽、多级缩放、随心列数，误删也能优雅撤回。" },
  { id: "mac", icon: Island, name: "岛", title: "屏幕之上的音乐岛", text: "在 macOS 上自动识别刘海、轻贴屏幕顶端，支持玻璃与纯色质感；在 Windows 上可自由悬浮、贴顶，或静静嵌进任务栏空隙。" },
  { id: "more", icon: Broadcast, name: "声", title: "响在你想要的地方", text: "支持 AirPlay 2 与 DLNA 无线投放；私人 DJ 在曲间轻声串场；睡眠定时临近结束时温柔渐弱。" },
];

export function Overview() {
  return <section className="section overview" id="what" aria-labelledby="what-title">
    <div className="shell">
      <div className="head" data-rv>
        <span className="eyebrow">关于 GluSpot</span>
        <h2 id="what-title">把散落的在线音乐，<br />安放进同一处安静的播放器。</h2>
        <p>GluSpot 不建曲库，也不囤积音乐文件——它串连你已经在用的在线音乐平台，将聚合搜索、逐字歌词、跨端歌单与桌面音乐岛收进统一而克制的界面里。代码完全开源，采用 MIT 许可。</p>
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
  { id: "home", eyebrow: "推荐", title: "打开即见的卡片首页", text: "每日推荐、漫游、综合榜单与置顶歌单错落排开。长按即可进入编辑：拖拽排序、自由缩放，4 / 3 / 2 列随屏幕与习惯切换。" },
  { id: "bars", eyebrow: "标签栏", title: "滚动时，导航自觉让路", text: "四个标签（推荐、歌单、搜索、我的）轻浮在内容之上。向下浏览时，它们收拢成一枚小圆钮，播放条顺势变细靠边；回滑即刻复原。" },
  { id: "player", eyebrow: "播放页", title: "点开播放条，进入整片海", text: "封面、歌名、进度与控制一气呵成。整页底色采自专辑封面；五秒无操作后控件静静隐去，只留歌词与一条微弱的进度光。" },
  { id: "lyrics", eyebrow: "歌词", title: "轻点歌名，切入逐字歌词", text: "封面退至歌名身侧，歌词铺满视线：当下这一句逐字点亮，译文轻衬其下，远行之句自然虚化；前奏与间奏留有律动圆点。" },
  { id: "sea", eyebrow: "背景", title: "纯色、灵动，或随副歌换色", text: "纯色沉淀封面主调；开启「随副歌变色」，副歌响起时整页过渡到第二主题色——这便是海平面。灵动模式则让封面光影缓缓漫流。", backgrounds: true },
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
        <h2 id="tour-title">五步，走进新版界面。</h2>
        <p>从 6.52 起，iOS、Android 与原生 SwiftUI 打造的 macOS 版共享同一套设计语言；Mac 端更融入了桌面顶部岛、菜单栏与键盘操作。向下滚动，旁边的画面随讲解同步切换。</p>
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
  return <Feature id="sources" eyebrow="源 · 搜索与播放" title={<>一次搜索，<br />多源同查。</>}
    text="并行检索多个在线音乐曲库（含自动转简体的香港区曲库），将同一首歌归并为一行。点击播放时，GluSpot 会按清晰、可预期的顺位挑选最合适的音源。"
    points={["不登录即可畅快搜索；登录后解锁个人收藏、完整播放与平台歌单同步", "补全音源严格核对歌手信息，宁缺毋滥、绝不乱配", "当前音质与来源清晰标注在播放页，随时自由切换"]}>
    <SourcesDemo />
  </Feature>;
}

export function PlayerSection({ motion, songIndex, setSongIndex }) {
  return <Feature id="player" eyebrow="海 · 播放页" title={<>色采自封面，<br />词逐字而亮。</>}
    text="横屏与大屏设备上的播放页一目了然：左侧凝视完整封面，右侧专注逐字歌词，播放控制收束为歌词下沿的一道通透玻璃。下方滑块与选项直连应用内设定，所调即所见。"
    points={["纯色与灵动双背景；纯色支持开启「随副歌变色」", "歌词字重、字号、左对齐或居中、远处景深模糊皆可定制", "译文独立开关，字号单独调节"]}>
    <PlayerDemo motion={motion} songIndex={songIndex} setSongIndex={setSongIndex} />
  </Feature>;
}

export function HomeSection() {
  return <Feature id="home" eyebrow="库 · 首页卡片（6.53）" title={<>卡片想多大，<br />便拉多大。</>}
    text="像整理控制中心一样打理你的音乐首页。点开下方的「编辑首页」亲自试一试：切换列数、缩放卡片，或移除后再点撤回。"
    points={["宽度可横跨全部列，高度最高 4 格；单列卡片最高 2 格", "增删、缩放或改变列数时，其余卡片自然滑入空位，告别生硬跳变", "撤回删除时，封面一张张从垃圾桶飞回原位（支持在设置中关闭）"]}>
    <HomeGrid />
  </Feature>;
}

export function MacSection({ motion }) {
  return <Feature id="mac" eyebrow="岛 · macOS" title={<>屏幕之顶，<br />栖着一座音乐岛。</>}
    text="收拢时，它静静依偎在屏幕顶缘，只露出小巧封面与当下歌词；轻点即展开为控制卡片，三行歌词与两颗玻璃方键触手可及。在 Windows 上，这座岛还可以自由悬浮、贴顶，或嵌进任务栏空隙。"
    points={["玻璃与纯色两种质感；纯色随副歌平滑换色，文字自动适配深浅底色", "每次启动自动识别本机有无刘海，并保留你的手动偏好", "切歌时封面泛起涟漪光晕，按下播放键自带轻盈按压光环"]}>
    <MacIsland motion={motion} />
  </Feature>;
}

/* ---------- More ---------- */
const MORE = [
  { icon: UserFocus, title: "歌手主页", text: "跨平台归并同一歌手的作品，支持加载完整曲目；专辑、简介与 MV 一应俱全，页面色调取自歌手头像。" },
  { icon: ChartBar, title: "综合排行榜", text: "歌曲榜与歌手榜聚合多源排行，清晰标出各平台名次，也可直接置顶为首页卡片。" },
  { icon: Microphone, title: "私人 DJ", text: "私人漫游时，曲目交替之间有人轻声串场播报；多种音色可在播放页随心挑选与试听。" },
  { icon: Broadcast, title: "无线投放", text: "支持 AirPlay 2（HomePod、Apple TV、Mac）与 DLNA，把声音交给房间里顺手的音箱。" },
  { icon: CloudArrowUp, title: "自有歌单与同步", text: "跨平台收拢心仪单曲，可通过 WebDAV（如坚果云）在多台设备间保持一致。" },
  { icon: Columns, title: "横屏与平板两栏", text: "左侧保留来路，右侧展开详情；底栏与播放条优雅并排，充分利用宽屏视野。" },
];

export function More() {
  return <section className="section more" id="more" aria-labelledby="more-title">
    <div className="shell">
      <div className="head" data-rv>
        <span className="eyebrow">声 · 细节之处</span>
        <h2 id="more-title">听歌之外的体贴，也替你想好了。</h2>
      </div>
      <div className="more-grid">
        <article className="card sleep-card spot" data-rv>
          <span className="point-icon"><MoonStars size={20} /></span>
          <h3>睡眠定时</h3>
          <p>与应用内完全一致的非线性滑条：1 分钟到 6 小时 41 分，短时精准、长时顺手。支持暂停、取消，或播完本首再安然收尾。</p>
          <SleepDemo />
        </article>
        {MORE.map((item, i) => <article key={item.title} className="card spot" data-rv style={{ "--d": `${(i % 3) * 60}ms` }}>
          <span className="point-icon"><item.icon size={20} /></span><h3>{item.title}</h3><p>{item.text}</p>
        </article>)}
      </div>
      <p className="fine more-note">以上演示对应 iOS、Android 与 macOS 新版界面，个别特性因系统能力有所差异（如桌面小组件与入睡检测仅限 Android，任务栏嵌入与多设备合唱见 Windows 版），具体以各版本发行说明为准。</p>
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
        <h2 id="download-title">选好平台，即刻开听。</h2>
        <p>四个平台统一使用同一枚应用图标。每张卡片实时同步对应平台的最新公开发行版（含测试版），安装包直链 GitHub Release。</p>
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

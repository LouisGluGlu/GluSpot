import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import { ArrowDown, ArrowUpRight, CaretDown, GithubLogo } from "@phosphor-icons/react";
import { Records } from "./Records.jsx";
import { ASSET } from "./data.js";
import { Download, Hero, HomeSection, MacSection, More, Overview, PlayerSection, SourcesSection, Tour } from "./Sections.jsx";
import { onFrame, useReducedMotion, useReveal, useSpotlight } from "./lib/motion.js";
import { REPO, RELEASES_FALLBACK, loadLatestReleases } from "./releases.js";

const NAV = [["records", "唱片"], ["what", "设备"], ["tour", "导览"], ["sources", "搜索"], ["player", "歌词"], ["home", "首页"], ["mac", "音乐岛"], ["more", "更多"]];
const INTRO_HOLD_MS = 950;

/** Opening mark: the shared app icon holds briefly (or until the first gesture), then flies into the header. */
function IntroLogo({ onComplete }) {
  const logo = useRef(null), host = useRef(null);
  useLayoutEffect(() => {
    const node = logo.current;
    const target = document.querySelector(".site-header .brand img");
    if (!node || !target) { onComplete(); return; }
    let started = false, touchY = null, animation = null;
    const previousOverflow = document.documentElement.style.overflow;
    window.scrollTo({ top: 0, behavior: "instant" });
    document.documentElement.style.overflow = "hidden";
    host.current?.focus({ preventScroll: true });
    const begin = () => {
      if (started) return;
      started = true;
      const from = node.getBoundingClientRect(), to = target.getBoundingClientRect();
      host.current?.classList.add("leaving");
      animation = node.animate([
        { transform: "translate(0,0) scale(1)" },
        { transform: `translate(${to.left - from.left}px,${to.top - from.top}px) scale(${to.width / from.width})` },
      ], { duration: 900, easing: "cubic-bezier(.65,0,.22,1)", fill: "forwards" });
      animation.onfinish = onComplete;
    };
    const timer = window.setTimeout(begin, INTRO_HOLD_MS);
    const wheel = event => { if (event.deltaY > 0) begin(); };
    const touchStart = event => { touchY = event.touches[0]?.clientY ?? null; };
    const touchMove = event => { if (touchY !== null && event.touches[0]?.clientY < touchY - 4) begin(); };
    const key = event => { if (["ArrowDown", "PageDown", " ", "Enter", "Escape", "Tab"].includes(event.key)) { event.preventDefault(); begin(); } };
    document.addEventListener("wheel", wheel, { passive: true });
    document.addEventListener("touchstart", touchStart, { passive: true });
    document.addEventListener("touchmove", touchMove, { passive: true });
    document.addEventListener("keydown", key);
    document.addEventListener("pointerdown", begin);
    return () => {
      clearTimeout(timer);
      animation?.cancel();
      document.documentElement.style.overflow = previousOverflow;
      document.removeEventListener("wheel", wheel);
      document.removeEventListener("touchstart", touchStart);
      document.removeEventListener("touchmove", touchMove);
      document.removeEventListener("keydown", key);
      document.removeEventListener("pointerdown", begin);
    };
  }, [onComplete]);
  return <div ref={host} className="intro" role="dialog" aria-modal="true" tabIndex="-1" aria-label="GluSpot 欢迎画面，稍后自动进入，也可按回车继续">
    <div className="intro-veil" />
    <img ref={logo} className="app-icon" src={`${ASSET}icon.png`} alt="GluSpot" />
    <div className="intro-word"><strong>GluSpot</strong><span>喜欢这一首，就听一整张</span></div>
  </div>;
}

export function App() {
  const [releases, setReleases] = useState(RELEASES_FALLBACK);
  const [loading, setLoading] = useState(true);
  useEffect(() => {
    const controller = new AbortController();
    const timer = window.setTimeout(() => controller.abort(), 5000);
    loadLatestReleases({ signal: controller.signal }).then(latest => {
      clearTimeout(timer);
      setReleases(latest);
      setLoading(false);
    });
    return () => { clearTimeout(timer); controller.abort(); };
  }, []);

  const [introDone, setIntroDone] = useState(() => window.matchMedia("(prefers-reduced-motion: reduce)").matches || !["", "#top"].includes(window.location.hash));
  const finishIntro = useCallback(() => setIntroDone(true), []);
  const [songIndex, setSongIndex] = useState(0);
  const motionPref = !useReducedMotion();
  const [pageVisible, setPageVisible] = useState(!document.hidden);
  const [current, setCurrent] = useState("");
  const [scrolled, setScrolled] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);
  const menuButton = useRef(null);
  const meter = useRef(null);
  const motion = motionPref && pageVisible;
  useEffect(() => { if (!motionPref) finishIntro(); }, [motionPref, finishIntro]);

  useReveal();
  useSpotlight();
  useEffect(() => {
    const hash = window.location.hash;
    if (!hash || hash === "#top") return;
    const frame = requestAnimationFrame(() => document.getElementById(hash.slice(1))?.scrollIntoView({ behavior: "instant", block: "start" }));
    return () => cancelAnimationFrame(frame);
  }, []);
  useEffect(() => {
    const visibility = () => setPageVisible(!document.hidden);
    document.addEventListener("visibilitychange", visibility);
    return () => document.removeEventListener("visibilitychange", visibility);
  }, []);
  // Reading progress hairline and header state.
  useEffect(() => onFrame(() => {
    const max = document.documentElement.scrollHeight - window.innerHeight;
    if (meter.current) meter.current.style.transform = `scaleX(${max > 0 ? Math.min(1, window.scrollY / max).toFixed(4) : 0})`;
    setScrolled(window.scrollY > 24);
    return false;
  }), []);
  // Also clear the previous chapter at either end of the page.
  useEffect(() => {
    const chapters = NAV.map(([id]) => document.getElementById(id));
    return onFrame(() => {
      const middle = window.innerHeight / 2;
      const active = chapters.find(node => {
        const rect = node.getBoundingClientRect();
        return rect.top <= middle && rect.bottom > middle;
      });
      setCurrent(active?.id ?? "");
    });
  }, []);
  useEffect(() => {
    if (!menuOpen) return;
    const close = event => {
      if (!event.target.closest(".site-header")) setMenuOpen(false);
    };
    document.addEventListener("pointerdown", close);
    document.addEventListener("focusin", close);
    return () => {
      document.removeEventListener("pointerdown", close);
      document.removeEventListener("focusin", close);
    };
  }, [menuOpen]);

  return <div id="top" className={`site ${motionPref ? "motion-on" : "motion-off"} ${introDone ? "intro-done" : "intro-playing"}`}>
    {!introDone && <IntroLogo onComplete={finishIntro} />}
    <a className="skip-link" href="#what" inert={!introDone}>跳到产品介绍</a>
    <header className={`site-header${scrolled || menuOpen ? " scrolled" : ""}`} inert={!introDone}
      onClick={event => { if (event.target.closest("a")) setMenuOpen(false); }}
      onKeyDown={event => {
        if (event.key === "Escape" && menuOpen) { setMenuOpen(false); menuButton.current?.focus(); }
      }}>
      <a className="brand" href="#top" aria-label="GluSpot 首页"><img className="app-icon" src={`${ASSET}icon.png`} alt="" width="34" height="34" /><span>GluSpot</span></a>
      <button type="button" ref={menuButton} className="menu-toggle" aria-controls="chapters" aria-label="页面导航"
        aria-expanded={menuOpen} onClick={() => setMenuOpen(v => !v)}><CaretDown size={18} /></button>
      <nav id="chapters" className={menuOpen ? "is-open" : ""} aria-label="主导航">
        {NAV.map(([id, label]) => <a key={id} href={`#${id}`} aria-current={current === id ? "true" : undefined}>{label}</a>)}
      </nav>
      <div className="header-actions">
        <a className="github" href={REPO} target="_blank" rel="noreferrer" aria-label="GitHub 开源项目"><GithubLogo size={20} weight="fill" /><span>GitHub</span></a>
        <a className="header-download" href="#download"><ArrowDown size={15} weight="bold" />下载</a>
      </div>
      <span ref={meter} className="read-meter" aria-hidden="true" />
    </header>
    <main inert={!introDone}>
      <Hero releases={releases} ready={introDone} motion={motion} songIndex={songIndex} setSongIndex={setSongIndex} />
      <Records motion={motion} releases={releases} songIndex={songIndex} setSongIndex={setSongIndex} />
      <Overview motion={motion} songIndex={songIndex} />
      <Tour motion={motion} songIndex={songIndex} setSongIndex={setSongIndex} />
      <SourcesSection setSongIndex={setSongIndex} />
      <PlayerSection motion={motion} songIndex={songIndex} setSongIndex={setSongIndex} />
      <HomeSection />
      <MacSection motion={motion} />
      <More />
      <Download releases={releases} loading={loading} motion={motion} />
    </main>
    <footer className="site-footer" inert={!introDone}>
      <div className="shell">
        <div className="footer-main">
          <a className="brand" href="#top"><img className="app-icon" src={`${ASSET}icon.png`} width="30" height="30" alt="" /><span>GluSpot</span></a>
          <span>喜欢这一首，就听一整张。</span>
          <a href={REPO} target="_blank" rel="noreferrer">GitHub <ArrowUpRight size={13} /></a>
          <a href={`${REPO}/releases`} target="_blank" rel="noreferrer">发行记录 <ArrowUpRight size={13} /></a>
          <a href={`${REPO}/blob/main/LICENSE`} target="_blank" rel="noreferrer">MIT 开源</a>
        </div>
        <div className="credits">
          <p><strong>官方与法律声明</strong>：GluSpot 为基于 <a href={`${REPO}/blob/main/LICENSE`} target="_blank" rel="noreferrer">MIT 协议</a> 发布的自由开源客户端项目，仅提供本地播放界面与交互能力，不自建、存储、托管、分发或转码任何音频、歌词及视听内容，亦不提供任何付费内容破解或权限绕过服务。所有在线曲库与媒体资源均由用户依自身合法账号权限直接访问并受对应服务条款约束；用户使用本软件所产生的全部行为及合规责任均由用户自行承担。本软件按「现状（AS IS）」提供，开发者不对第三方接口变更、服务可用性及任何直接或间接损失承担担保或连带责任。</p>
          <p><strong>版权与展示声明</strong>：本页演示所用曲目（
            <a href="https://chace.lnk.to/BelatedSuffocation" target="_blank" rel="noreferrer">Chace · The Rain Song</a> /{" "}
            <a href="https://alicks14.bandcamp.com/track/ibuprofen" target="_blank" rel="noreferrer">Alicks · Ibuprofen</a> /{" "}
            <a href="https://soundcloud.com/goodboynoah/airport-bar-prod-by-evil-needle" target="_blank" rel="noreferrer">goodboy noah · Airport Bar</a>
            ）之封面与歌词节选仅作静默界面功能示意，不提供音频流播放或下载，相关著作权归原权利人所有。若涉及版权主张或安全问题，请通过 <a href={`${REPO}/issues`} target="_blank" rel="noreferrer">GitHub Issues</a> 或 <a href={`${REPO}/blob/main/SECURITY.md`} target="_blank" rel="noreferrer">SECURITY.md</a> 联系，我们将在核实后及时处理。</p>
        </div>
      </div>
    </footer>
  </div>;
}

#!/usr/bin/env bash
set -e
grep -q "/\* motion \*/" src/app/globals.css || { echo "Pehle design.sh aur animation.sh chalayen"; exit 1; }

cat > src/components/Icon.tsx <<'EOF'
"use client";
import { useEffect, useRef, useState } from "react";

const icons = {
  home: ["House", "house", "🏠"], pos: ["Shopping cart", "shopping_cart", "🛒"], pill: ["Pill", "pill", "💊"], sales: ["Receipt", "receipt", "🧾"],
  batch: ["Package", "package", "📦"], truck: ["Delivery truck", "delivery_truck", "🚚"], purchase: ["Inbox tray", "inbox_tray", "📥"],
  people: ["Busts in silhouette", "busts_in_silhouette", "👥"], back: ["Right arrow curving left", "right_arrow_curving_left", "↩️"],
  scale: ["Balance scale", "balance_scale", "⚖️"], warning: ["Warning", "warning", "⚠️"], time: ["Hourglass not done", "hourglass_not_done", "⏳"],
  chart: ["Bar chart", "bar_chart", "📊"], save: ["Floppy disk", "floppy_disk", "💾"], gear: ["Gear", "gear", "⚙️"],
  moon: ["Crescent moon", "crescent_moon", "🌙"], sun: ["Sun", "sun", "☀️"],
} as const;
export type IconName = keyof typeof icons;

export default function Icon({ name, size = 28 }: { name: IconName; size?: number }) {
  const [folder, file, fallback] = icons[name];
  const [failed, setFailed] = useState("");
  const ref = useRef<HTMLImageElement>(null);
  useEffect(() => {
    const img = ref.current;
    if (img?.complete && !img.naturalWidth) setFailed(name);
  }, [name]);
  if (failed === name) return <span style={{ fontSize: size * 0.8 }}>{fallback}</span>;
  return <img ref={ref} className="icon3d" width={size} height={size} alt="" onError={() => setFailed(name)}
    src={`https://cdn.jsdelivr.net/gh/microsoft/fluentui-emoji@main/assets/${encodeURIComponent(folder)}/3D/${file}_3d.png`} />;
}
EOF

cat > src/components/Sidebar.tsx <<'EOF'
"use client";
import { useEffect, useState } from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { signOut } from "next-auth/react";
import Icon, { IconName } from "./Icon";

const links: [string, string, IconName][] = [["", "Home", "home"], ["pos", "POS", "pos"], ["medicines", "Medicines", "pill"], ["sales", "Sales", "sales"], ["batches", "Batches", "batch"], ["suppliers", "Suppliers", "truck"], ["purchases", "Purchases", "purchase"], ["customers", "Customers", "people"], ["returns", "Returns", "back"], ["stock-adjustments", "Stock adjust", "scale"], ["low-stock", "Low stock", "warning"], ["expiry", "Expiry", "time"], ["reports", "Reports", "chart"], ["backup", "Backup", "save"], ["settings", "Settings", "gear"]];

export default function Sidebar({ name, role }: { name: string; role: string }) {
  const path = usePathname();
  const [open, setOpen] = useState(false);
  const [dark, setDark] = useState(false);

  useEffect(() => {
    setDark(document.documentElement.classList.contains("dark"));
    let last: HTMLElement | null = null;
    const reset = () => { last?.style.removeProperty("transform"); last = null; };
    const tilt = (e: PointerEvent) => {
      const card = (e.target as Element).closest<HTMLElement>(".tile");
      if (card !== last) reset();
      if (!card) return;
      const r = card.getBoundingClientRect();
      const x = (e.clientX - r.left) / r.width - 0.5;
      const y = (e.clientY - r.top) / r.height - 0.5;
      card.style.transform = `perspective(500px) rotateX(${-y * 22}deg) rotateY(${x * 22}deg) scale(.97)`;
      last = card;
    };
    const events = ["pointerup", "pointercancel"];
    document.addEventListener("pointermove", tilt);
    document.addEventListener("pointerdown", tilt);
    events.forEach((n) => document.addEventListener(n, reset));
    return () => {
      document.removeEventListener("pointermove", tilt);
      document.removeEventListener("pointerdown", tilt);
      events.forEach((n) => document.removeEventListener(n, reset));
    };
  }, []);

  function toggle() {
    document.documentElement.classList.toggle("dark", !dark);
    try { localStorage.setItem("theme", dark ? "light" : "dark"); } catch {}
    setDark(!dark);
  }

  return (
    <>
      <button onClick={toggle} aria-label="Dark mode" className="no-print fixed left-3 top-3 z-30 rounded-full bg-white p-2 shadow-lg md:left-[16rem]"><Icon name={dark ? "sun" : "moon"} /></button>
      <aside className={`${open ? "block" : "hidden"} fixed inset-0 z-40 overflow-y-auto bg-[#0b2149] p-4 pb-36 text-white md:sticky md:top-0 md:block md:h-screen md:w-60 md:shrink-0 md:pb-4`}>
        <p className="text-xl font-bold tracking-wide text-[#c9a24b]">ISHAQ PHARMACY</p>
        <p className="mb-4 text-sm text-slate-300">{name}</p>
        <div className="grid grid-cols-3 gap-2 md:block">
          {links.filter(([h]) => role === "admin" || !["backup", "settings"].includes(h)).map(([h, label, icon]) => (
            <Link key={h} href={`/${h}`} onClick={() => setOpen(false)} className={`flex flex-col items-center gap-1 rounded-2xl px-2 py-3 text-center text-xs md:mb-1 md:flex-row md:gap-3 md:text-sm ${path === `/${h}` ? "bg-white/20 font-bold" : "bg-white/5"}`}><Icon name={icon} />{label}</Link>
          ))}
        </div>
        <button className="mt-4 px-3 py-2 text-red-300" onClick={async () => { await signOut({ redirect: false }); window.location.href = "/login"; }}>Log out</button>
      </aside>
      <nav className="dock md:hidden">
        {links.slice(0, 4).map(([h, label, icon]) => (
          <Link key={h} href={`/${h}`} onClick={() => setOpen(false)} className={!open && path === `/${h}` ? "on" : ""}><Icon name={icon} />{label}</Link>
        ))}
        <button onClick={() => setOpen(!open)}><span className="flex h-7 items-center text-xl">{open ? "✕" : "☰"}</span>{open ? "Close" : "More"}</button>
      </nav>
    </>
  );
}
EOF

cat > src/components/QuickActions.tsx <<'EOF'
import Link from "next/link";
import Icon, { IconName } from "./Icon";

const actions: [string, string, IconName][] = [["pos", "New sale", "pos"], ["medicines", "Add medicine", "pill"], ["purchases", "Purchase", "purchase"], ["reports", "Reports", "chart"]];

export default function QuickActions() {
  return (
    <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
      {actions.map(([href, label, icon]) => (
        <Link key={href} href={`/${href}`} className="tile"><Icon name={icon} size={56} /><span>{label}</span></Link>
      ))}
    </div>
  );
}
EOF
p="src/app/(dashboard)/page.tsx"
if ! grep -q QuickActions "$p"; then
  sed -i '1i import QuickActions from "@/components/QuickActions";' "$p"
  sed -i '/{s.pharmacyName}<\/h1>/a \      <QuickActions />' "$p"
fi

cat > src/app/layout.tsx <<'EOF'
import "./globals.css";
export const metadata = { title: "Ishaq Pharmacy" };
export const viewport = { width: "device-width", initialScale: 1, viewportFit: "cover" };
const theme = `try{if(localStorage.getItem("theme")==="dark")document.documentElement.classList.add("dark")}catch(e){}`;
export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en" suppressHydrationWarning>
      <head><script dangerouslySetInnerHTML={{ __html: theme }} /></head>
      <body>{children}</body>
    </html>
  );
}
EOF

grep -q "/\* ultra \*/" src/app/globals.css || cat >> src/app/globals.css <<'EOF'
/* ultra */
body { min-height: 100vh; background: radial-gradient(900px 500px at 100% -10%, #dbe7ff, transparent), var(--paper); transition: background-color .4s, color .4s; }
.dock { position: fixed; left: 12px; right: 12px; bottom: calc(22px + env(safe-area-inset-bottom)); z-index: 50; display: flex; justify-content: space-around; padding: 8px 4px; border-radius: 26px; background: rgba(255,255,255,.88); backdrop-filter: blur(16px); box-shadow: 0 5px 0 #cbd5e1, 0 18px 34px -10px rgba(11,33,73,.5); }
@media (min-width: 768px) { .dock { display: none; } }
.dock a, .dock button { display: flex; width: 64px; flex-direction: column; align-items: center; border-radius: 18px; padding: 4px 0; font-size: 11px; color: #64748b; }
.dock a.on { background: #dbe7ff; color: #0b2149; font-weight: 700; transform: translateY(-8px); box-shadow: 0 10px 18px -8px rgba(29,78,216,.7); }
.icon3d { filter: drop-shadow(0 5px 4px rgba(0,0,0,.28)); transition: transform .3s var(--ease); }
a:active .icon3d, .tile:hover .icon3d { transform: translateY(-5px) scale(1.15) rotate(-6deg); }
.tile { display: flex; flex-direction: column; align-items: center; gap: 8px; padding: 18px 8px; border-radius: 24px; font-weight: 700; touch-action: pan-y; background: linear-gradient(145deg, #fff, #e8efff); box-shadow: 0 6px 0 #c3d0ea, 0 20px 30px -16px rgba(11,33,73,.55); transition: transform .25s var(--ease); animation: flip .7s var(--ease) backwards; }
.tile:nth-child(2) { animation-delay: .07s; }
.tile:nth-child(3) { animation-delay: .14s; }
.tile:nth-child(4) { animation-delay: .21s; }
.dark body { background: radial-gradient(900px 500px at 100% -10%, #15306b, transparent), #070d1c; color: #e2e8f0; }
.dark h1, .dark h2 { color: #f1d58a; }
.dark .bg-white, .dark .input, .dark .table-card tr { background: #111b33; color: #e2e8f0; }
.dark .input, .dark .table-card, .dark .table-card tr, .dark .table-card td, .dark .border { border-color: #24345c; }
.dark .text-slate-500, .dark .table-card td::before { color: #94a3b8; }
.dark .text-blue-600 { color: #7fb0ff; }
.dark .recharts-text { fill: #cbd5e1; }
.dark .tile { background: linear-gradient(145deg, #172548, #0e1730); box-shadow: 0 6px 0 #050a16, 0 20px 30px -16px #000; }
.dark .kpi { box-shadow: 0 5px 0 #050a16, 0 18px 30px -14px #000; }
.dark .kpi:last-child { background: linear-gradient(135deg, #1d4ed8, #0b2149); }
.dark .dock { background: rgba(17,27,51,.9); box-shadow: 0 5px 0 #050a16, 0 18px 34px -10px #000; }
.dark .dock a.on { background: #1d3a7a; color: #fff; }
.app-main > div:first-child { padding-left: 3rem; min-height: 2.75rem; align-items: center; }
@media (max-width: 767px) { .app-main { padding-bottom: 9rem; } }
EOF
echo "Ultra design tayyar. Chalayen: pnpm dev"

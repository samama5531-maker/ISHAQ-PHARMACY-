#!/usr/bin/env bash
set -e
grep -q "/\* ultra \*/" src/app/globals.css || { echo "Pehle design.sh, animation.sh aur ultra.sh chalayen"; exit 1; }

grep -q 'bell:' src/components/Icon.tsx || sed -i 's/^  moon: \["Crescent moon"/  bell: ["Bell", "bell", "🔔"], money: ["Money bag", "money_bag", "💰"],\n&/' src/components/Icon.tsx

L="src/app/(dashboard)/layout.tsx"
if ! grep -q 'components/Icon' "$L"; then
  sed -i '1i import Icon from "@/components/Icon";' "$L"
  sed -i 's|<Link href="/notifications">🔔 {low + expiry}</Link>|<Link href="/notifications" className="bell"><Icon name="bell" />{low + expiry}</Link>|' "$L"
fi

cat > src/components/KpiCard.tsx <<'EOF'
import Icon, { IconName } from "./Icon";

const icons: Record<string, IconName> = { "Medicines": "pill", "Units in stock": "batch", "Total sales": "sales", "Today's revenue": "money" };

export default function KpiCard({ label, value }: { label: string; value: string | number }) {
  return (
    <div className="kpi rounded-3xl p-4">
      <div className="bob"><Icon name={icons[label] ?? "chart"} size={52} /></div>
      <p className="mt-2 text-sm opacity-70">{label}</p>
      <p className="break-words text-2xl font-bold">{value}</p>
    </div>
  );
}
EOF

grep -q "/\* glass \*/" src/app/globals.css || cat >> src/app/globals.css <<'EOF'
/* glass */
:root { --glass: rgba(255,255,255,.5); --edge: rgba(255,255,255,.85); }
.dark { --glass: rgba(22,34,68,.48); --edge: rgba(255,255,255,.14); }
body, .dark body { background: #e6edfb; position: relative; isolation: isolate; }
.dark body { background: #060b19; }
body::before { content: ""; position: fixed; inset: -20%; z-index: -1; pointer-events: none;
  background: radial-gradient(circle at 25% 25%, rgba(59,130,246,.55), transparent 28%), radial-gradient(circle at 78% 35%, rgba(201,162,75,.5), transparent 26%), radial-gradient(circle at 40% 78%, rgba(139,92,246,.45), transparent 30%), radial-gradient(circle at 80% 85%, rgba(20,184,166,.4), transparent 25%);
  animation: aurora 16s ease-in-out infinite alternate; }
@keyframes aurora { to { transform: translate(7%, -6%) rotate(12deg) scale(1.1); } }
@keyframes shine { 0%, 60% { transform: translateX(-130%) skewX(-20deg); } 100% { transform: translateX(260%) skewX(-20deg); } }
@keyframes bob { 50% { transform: translateY(-6px) rotate(5deg); } }

.kpi, .tile, .table-card tr, .dock, .bell, main.min-h-screen form, .fixed.inset-0.z-50 > div, .dark .kpi, .dark .tile, .dark .table-card tr, .dark .dock, .dark .bg-white {
  background: linear-gradient(140deg, var(--edge), var(--glass) 35%); border: 1px solid var(--edge);
  -webkit-backdrop-filter: blur(20px) saturate(170%); backdrop-filter: blur(20px) saturate(170%); }
.kpi, .tile, .dark .kpi, .dark .tile { position: relative; overflow: hidden; box-shadow: inset 0 1px 0 var(--edge), 0 22px 40px -18px rgba(11,33,73,.55); }
.kpi::after, .tile::after, .btn::after { content: ""; position: absolute; top: 0; bottom: 0; left: 0; width: 45%; pointer-events: none; background: linear-gradient(90deg, transparent, rgba(255,255,255,.45), transparent); animation: shine 4.5s ease-in-out infinite; }
.btn { position: relative; overflow: hidden; border-radius: 18px; }
.kpi:last-child, .dark .kpi:last-child { color: #fff; background: linear-gradient(135deg, rgba(29,78,216,.9), rgba(11,33,73,.85)); }
.bg-white, .input { background: var(--glass); }
.input { -webkit-backdrop-filter: blur(12px); backdrop-filter: blur(12px); }
select option { background: #fff; color: #0f172a; }
.fixed.inset-0.z-50 { background: rgba(6,11,25,.45); -webkit-backdrop-filter: blur(6px); backdrop-filter: blur(6px); }
.bell { display: flex; align-items: center; gap: 6px; padding: 4px 12px; border-radius: 999px; font-weight: 700; }
.bob, .dock a.on .icon3d { animation: bob 3s ease-in-out infinite; width: fit-content; }
.tile .icon3d { animation: bob 3.2s ease-in-out infinite; }
.icon3d { filter: drop-shadow(0 8px 6px rgba(0,0,0,.3)); }
@media (prefers-reduced-motion: reduce) { *, *::before, *::after { animation: none !important; } .kpi::after, .tile::after, .btn::after { display: none; } }
EOF
echo "Glass design tayyar. Chalayen: pnpm dev"

#!/usr/bin/env bash
set -e
[ -f src/components/Sidebar.tsx ] || { echo "Project folder me chalayen"; exit 1; }

cat > src/app/globals.css <<'EOF'
@import url("https://fonts.googleapis.com/css2?family=Manrope:wght@400;500;700&family=Sora:wght@600;700&display=swap");
@tailwind base;
@tailwind components;
@tailwind utilities;
:root { --navy: #0b2149; --blue: #1d4ed8; --gold: #c9a24b; --paper: #f3f6fb; }
body { background: var(--paper); color: #0f172a; font-family: Manrope, system-ui, sans-serif; }
h1, h2 { font-family: Sora, system-ui, sans-serif; color: var(--navy); letter-spacing: -0.01em; }
.input { @apply w-full rounded-xl border border-slate-200 bg-white px-4 py-3 outline-none focus:border-blue-600 focus:ring-4 focus:ring-blue-100; }
.btn { @apply rounded-xl px-5 py-3 font-bold text-white transition active:scale-95 disabled:opacity-50; background: linear-gradient(135deg, var(--blue), var(--navy)); box-shadow: 0 8px 18px -8px rgba(29,78,216,.7); }
.table-card { @apply overflow-x-auto rounded-2xl border border-slate-200 bg-white; }
.table-card th { @apply px-4 py-3 font-bold text-white; background: var(--navy); }
.table-card td { @apply border-t border-slate-100 px-4 py-3; }
@media (max-width: 767px) {
  .app-main { padding-bottom: 6rem; }
  .table-card { border: 0; background: transparent; }
  .table-card table, .table-card tbody, .table-card tr, .table-card td { display: block; width: 100%; }
  .table-card thead { display: none; }
  .table-card tr { @apply mb-3 rounded-2xl border border-slate-200 bg-white py-2; border-left: 4px solid var(--gold); }
  .table-card td { display: flex; justify-content: space-between; gap: 1rem; border: 0; padding: .35rem 1rem; text-align: right; }
  .table-card td::before { content: attr(data-label); color: #64748b; text-align: left; }
}
@media print { aside, nav, header, .no-print { display: none !important; } }
EOF

cat > src/components/DataTable.tsx <<'EOF'
type Column<T> = { header: string; cell: (row: T) => React.ReactNode };
export default function DataTable<T extends { id: number }>({ columns, rows }: { columns: Column<T>[]; rows: T[] }) {
  if (!rows.length) return <p className="rounded-2xl border border-dashed border-slate-300 bg-white p-6 text-center text-slate-500">Nothing to show yet</p>;
  return (
    <div className="table-card">
      <table className="w-full text-left text-sm">
        <thead><tr>{columns.map((c) => <th key={c.header}>{c.header}</th>)}</tr></thead>
        <tbody>
          {rows.map((r) => <tr key={r.id}>{columns.map((c) => <td key={c.header} data-label={c.header}>{c.cell(r)}</td>)}</tr>)}
        </tbody>
      </table>
    </div>
  );
}
EOF

cat > src/components/KpiCard.tsx <<'EOF'
export default function KpiCard({ label, value }: { label: string; value: string | number }) {
  return (
    <div className="rounded-2xl border border-slate-200 bg-white p-4 shadow-sm last:border-transparent last:bg-[#0b2149] last:text-white">
      <p className="mb-2 h-1 w-8 rounded-full bg-[#c9a24b]" />
      <p className="text-sm opacity-70">{label}</p>
      <p className="break-words text-2xl font-bold">{value}</p>
    </div>
  );
}
EOF

cat > src/components/Sidebar.tsx <<'EOF'
"use client";
import { useState } from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { signOut } from "next-auth/react";

const links = [["", "Dashboard", "🏠"], ["pos", "POS", "🛒"], ["medicines", "Medicines", "💊"], ["sales", "Sales", "🧾"], ["batches", "Batches", "📦"], ["suppliers", "Suppliers", "🚚"], ["purchases", "Purchases", "📥"], ["customers", "Customers", "👥"], ["returns", "Returns", "↩️"], ["stock-adjustments", "Stock adjustments", "⚖️"], ["low-stock", "Low stock", "⚠️"], ["expiry", "Expiry alerts", "⏳"], ["reports", "Reports", "📊"], ["users", "Users", "🔐"], ["audit", "Audit log", "📋"], ["backup", "Backup", "💾"], ["settings", "Settings", "⚙️"]];
const adminOnly = ["users", "audit", "backup", "settings"];

export default function Sidebar({ name, role }: { name: string; role: string }) {
  const path = usePathname();
  const [open, setOpen] = useState(false);
  return (
    <>
      <aside className={`${open ? "block" : "hidden"} fixed inset-0 z-40 overflow-y-auto bg-[#0b2149] p-4 pb-28 text-white md:sticky md:top-0 md:block md:h-screen md:w-60 md:shrink-0 md:pb-4`}>
        <p className="text-xl font-bold tracking-wide text-[#c9a24b]">ISHAQ PHARMACY</p>
        <p className="mb-4 text-sm text-slate-300">{name}, {role}</p>
        {links.filter(([h]) => role === "admin" || !adminOnly.includes(h)).map(([h, label, icon]) => (
          <Link key={h} href={`/${h}`} onClick={() => setOpen(false)} className={`mb-1 flex gap-3 rounded-xl px-3 py-2.5 ${path === `/${h}` ? "bg-white/15 font-bold" : "text-slate-200 hover:bg-white/10"}`}><span>{icon}</span>{label}</Link>
        ))}
        <button className="mt-3 px-3 py-2 text-red-300" onClick={async () => { await signOut({ redirect: false }); window.location.href = "/login"; }}>Log out</button>
      </aside>
      <nav className="fixed inset-x-0 bottom-0 z-50 flex justify-around border-t border-slate-200 bg-white px-1 pt-2 text-xs md:hidden" style={{ paddingBottom: "calc(.5rem + env(safe-area-inset-bottom))" }}>
        {links.slice(0, 4).map(([h, label, icon]) => (
          <Link key={h} href={`/${h}`} onClick={() => setOpen(false)} className={`flex w-16 flex-col items-center rounded-xl py-1 ${!open && path === `/${h}` ? "bg-blue-50 font-bold text-blue-700" : "text-slate-500"}`}><span className="text-lg">{icon}</span>{label}</Link>
        ))}
        <button className="flex w-16 flex-col items-center py-1 text-slate-500" onClick={() => setOpen(!open)}><span className="text-lg">{open ? "✕" : "☰"}</span>{open ? "Close" : "More"}</button>
      </nav>
    </>
  );
}
EOF
sed -i 's/className="min-w-0 flex-1 p-4"/className="app-main min-w-0 flex-1 p-4 md:p-8 space-y-3"/' "src/app/(dashboard)/layout.tsx"

f=src/app/login/page.tsx
sed -i 's/className="flex min-h-screen items-center justify-center p-4"/className="flex min-h-screen items-center justify-center bg-gradient-to-br from-[#0b2149] to-[#1d4ed8] p-5"/' $f
sed -i 's/className="w-full max-w-sm space-y-3 rounded-lg bg-white p-6 shadow"/className="w-full max-w-sm space-y-4 rounded-3xl border-t-4 border-[#c9a24b] bg-white p-7 shadow-2xl"/' $f
sed -i 's/>Pharmacy login</>Ishaq Pharmacy</' $f
echo "Naya design tayyar. Chalayen: pnpm dev"

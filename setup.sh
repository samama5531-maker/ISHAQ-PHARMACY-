#!/usr/bin/env bash
set -e
B="_old_$(date +%s)"
mkdir -p "$B"
for f in app pages src prisma package.json pnpm-lock.yaml tsconfig.json next.config.* postcss.config.* tailwind.config.* .eslintrc.json eslint.config.mjs .env; do
  [ -e "$f" ] && mv "$f" "$B/"
done
rm -rf .next node_modules
mkdir -p prisma src/lib src/components "src/app/login" "src/app/api/auth/[...nextauth]" src/app/api/settings "src/app/(dashboard)/settings"
[ -f "$B/prisma/dev.db" ] && cp "$B/prisma/dev.db" prisma/

cat > package.json <<'EOF'
{"name":"pharmacy","private":true,
"scripts":{"dev":"next dev -p 3000","build":"next build","start":"next start"},
"dependencies":{"next":"14.2.35","react":"18.3.1","react-dom":"18.3.1","@prisma/client":"5.22.0","next-auth":"5.0.0-beta.25","bcryptjs":"2.4.3","zod":"3.23.8","recharts":"2.13.3","html5-qrcode":"2.3.8"},
"devDependencies":{"prisma":"5.22.0","typescript":"5.6.3","tsx":"4.19.2","tailwindcss":"3.4.17","postcss":"8.4.49","autoprefixer":"10.4.20","@types/node":"20.17.9","@types/react":"18.3.12","@types/react-dom":"18.3.1","@types/bcryptjs":"2.4.6"}}
EOF
cat > tsconfig.json <<'EOF'
{"compilerOptions":{"target":"ES2017","lib":["dom","dom.iterable","esnext"],"skipLibCheck":true,"strict":true,"noEmit":true,"esModuleInterop":true,"module":"esnext","moduleResolution":"bundler","resolveJsonModule":true,"isolatedModules":true,"jsx":"preserve","incremental":true,"plugins":[{"name":"next"}],"paths":{"@/*":["./src/*"]}},
"include":["next-env.d.ts","src/**/*.ts","src/**/*.tsx",".next/types/**/*.ts"],"exclude":["node_modules"]}
EOF
echo 'module.exports={plugins:{tailwindcss:{},autoprefixer:{}}}' > postcss.config.js
echo 'module.exports={content:["./src/**/*.{ts,tsx}"],theme:{extend:{}},plugins:[]}' > tailwind.config.js
cat > .env <<EOF
DATABASE_URL="file:./dev.db"
AUTH_SECRET="$(openssl rand -base64 32)"
AUTH_TRUST_HOST=true
EOF
printf 'node_modules\n.next\n.env\n*.db\n_old_*\n' >> .gitignore

cat > prisma/schema.prisma <<'EOF'
generator client {
  provider = "prisma-client-js"
}
datasource db {
  provider = "sqlite"
  url      = env("DATABASE_URL")
}
model User {
  id        Int      @id @default(autoincrement())
  name      String
  email     String   @unique
  password  String
  role      String   @default("staff")
  active    Boolean  @default(true)
  createdAt DateTime @default(now())
}
model Medicine {
  id            Int            @id @default(autoincrement())
  name          String
  genericName   String?
  category      String?
  unit          String         @default("tablet")
  price         Float
  stock         Int            @default(0)
  reorderLevel  Int            @default(10)
  barcode       String?        @unique
  createdAt     DateTime       @default(now())
  batches       Batch[]
  saleItems     SaleItem[]
  purchaseItems PurchaseItem[]
}
model Batch {
  id         Int      @id @default(autoincrement())
  medicineId Int
  medicine   Medicine @relation(fields: [medicineId], references: [id], onDelete: Cascade)
  batchNo    String
  expiry     DateTime
  quantity   Int
  costPrice  Float    @default(0)
  createdAt  DateTime @default(now())
}
model Supplier {
  id             Int             @id @default(autoincrement())
  name           String
  phone          String?
  email          String?
  address        String?
  purchaseOrders PurchaseOrder[]
}
model PurchaseOrder {
  id         Int            @id @default(autoincrement())
  supplierId Int
  supplier   Supplier       @relation(fields: [supplierId], references: [id])
  total      Float
  status     String         @default("pending")
  createdAt  DateTime       @default(now())
  items      PurchaseItem[]
}
model PurchaseItem {
  id         Int           @id @default(autoincrement())
  orderId    Int
  order      PurchaseOrder @relation(fields: [orderId], references: [id], onDelete: Cascade)
  medicineId Int
  medicine   Medicine      @relation(fields: [medicineId], references: [id])
  quantity   Int
  costPrice  Float
}
model Customer {
  id    Int     @id @default(autoincrement())
  name  String
  phone String? @unique
  sales Sale[]
}
model Sale {
  id           Int        @id @default(autoincrement())
  customerId   Int?
  customer     Customer?  @relation(fields: [customerId], references: [id])
  total        Float
  discount     Float      @default(0)
  tax          Float      @default(0)
  paymentMode  String     @default("cash")
  prescription String?
  returned     Boolean    @default(false)
  createdAt    DateTime   @default(now())
  items        SaleItem[]
}
model SaleItem {
  id         Int      @id @default(autoincrement())
  saleId     Int
  sale       Sale     @relation(fields: [saleId], references: [id], onDelete: Cascade)
  medicineId Int
  medicine   Medicine @relation(fields: [medicineId], references: [id])
  quantity   Int
  price      Float
}
model StockAdjustment {
  id         Int      @id @default(autoincrement())
  medicineId Int
  delta      Int
  reason     String
  createdAt  DateTime @default(now())
}
model AuditLog {
  id        Int      @id @default(autoincrement())
  userId    Int?
  action    String
  entity    String
  entityId  Int?
  detail    String?
  createdAt DateTime @default(now())
}
model Setting {
  id    Int    @id @default(autoincrement())
  key   String @unique
  value String
}
EOF

cat > prisma/seed.ts <<'EOF'
import { PrismaClient } from "@prisma/client";
import bcrypt from "bcryptjs";
const db = new PrismaClient();

async function main() {
  await db.user.upsert({ where: { email: "admin@pharmacy.com" }, update: {},
    create: { name: "Admin", email: "admin@pharmacy.com", password: await bcrypt.hash("admin123", 10), role: "admin" } });
  const meds: [string, string, string, number, number][] = [
    ["Panadol 500mg", "Paracetamol", "Analgesic", 3, 200],
    ["Brufen 400mg", "Ibuprofen", "Analgesic", 5, 120],
    ["Augmentin 625mg", "Co-amoxiclav", "Antibiotic", 35, 40],
    ["Risek 20mg", "Omeprazole", "Gastric", 20, 90],
    ["Flagyl 400mg", "Metronidazole", "Antibiotic", 4, 8],
    ["Softin 10mg", "Loratadine", "Antiallergy", 12, 60],
    ["Glucophage 500mg", "Metformin", "Diabetes", 5, 5],
  ];
  for (const [i, [name, genericName, category, price, stock]] of meds.entries()) {
    const barcode = `100000000000${i}`;
    await db.medicine.upsert({ where: { barcode }, update: {}, create: { name, genericName, category, price, stock, barcode } });
  }
  if (!(await db.supplier.count())) await db.supplier.create({ data: { name: "Sample Distributor", phone: "0300-0000000" } });
  for (const [key, value] of Object.entries({ pharmacyName: "My Pharmacy", address: "", phone: "", tax: "0", currency: "PKR" }))
    await db.setting.upsert({ where: { key }, update: {}, create: { key, value } });
}
main().finally(() => db.$disconnect());
EOF

cat > src/lib/prisma.ts <<'EOF'
import { PrismaClient } from "@prisma/client";
const g = globalThis as unknown as { prisma?: PrismaClient };
export const prisma = g.prisma ?? new PrismaClient();
if (process.env.NODE_ENV !== "production") g.prisma = prisma;
EOF
cat > src/lib/auth.ts <<'EOF'
import NextAuth from "next-auth";
import Credentials from "next-auth/providers/credentials";
import bcrypt from "bcryptjs";
import { prisma } from "./prisma";

export const { handlers, auth } = NextAuth({
  session: { strategy: "jwt" },
  pages: { signIn: "/login" },
  providers: [Credentials({
    credentials: { email: {}, password: {} },
    async authorize(c) {
      const user = await prisma.user.findUnique({ where: { email: String(c.email ?? "") } });
      if (!user?.active || !(await bcrypt.compare(String(c.password ?? ""), user.password))) return null;
      return { id: String(user.id), name: user.name, email: user.email, role: user.role };
    },
  })],
  callbacks: {
    jwt({ token, user }) {
      if (user) { token.role = (user as { role?: string }).role; token.uid = user.id; }
      return token;
    },
    session({ session, token }) {
      Object.assign(session.user, { role: token.role, id: token.uid });
      return session;
    },
  },
});

export async function currentUser() {
  const s = await auth();
  return s?.user ? (s.user as { id: string; name: string; role: string }) : null;
}
EOF
cat > src/lib/audit.ts <<'EOF'
import { prisma } from "./prisma";
export function audit(userId: number | null, action: "CREATE" | "UPDATE" | "DELETE", entity: string, entityId?: number, detail?: string) {
  return prisma.auditLog.create({ data: { userId, action, entity, entityId, detail } });
}
EOF
cat > src/lib/settings.ts <<'EOF'
import { prisma } from "./prisma";
const defaults = { pharmacyName: "My Pharmacy", address: "", phone: "", tax: "0", currency: "PKR" };
export type Settings = typeof defaults;

export async function getSettings(): Promise<Settings> {
  const rows = await prisma.setting.findMany();
  return { ...defaults, ...Object.fromEntries(rows.map((r) => [r.key, r.value])) };
}
export async function setSettings(data: Settings) {
  await prisma.$transaction(Object.entries(data).map(([key, value]) =>
    prisma.setting.upsert({ where: { key }, update: { value }, create: { key, value } })));
}
EOF

cat > "src/app/api/auth/[...nextauth]/route.ts" <<'EOF'
import { handlers } from "@/lib/auth";
export const { GET, POST } = handlers;
EOF
cat > src/app/api/settings/route.ts <<'EOF'
import { NextResponse } from "next/server";
import { z } from "zod";
import { currentUser } from "@/lib/auth";
import { getSettings, setSettings } from "@/lib/settings";
import { audit } from "@/lib/audit";

const schema = z.object({
  pharmacyName: z.string().min(1), address: z.string(), phone: z.string(),
  tax: z.string().refine((v) => v !== "" && Number(v) >= 0 && Number(v) <= 100), currency: z.string().min(1),
});

export async function GET() {
  if (!(await currentUser())) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  return NextResponse.json(await getSettings());
}
export async function PATCH(req: Request) {
  const user = await currentUser();
  if (user?.role !== "admin") return NextResponse.json({ error: "Forbidden" }, { status: 403 });
  try {
    const body = schema.safeParse(await req.json());
    if (!body.success) return NextResponse.json({ error: "Invalid input" }, { status: 400 });
    await setSettings(body.data);
    await audit(Number(user.id), "UPDATE", "Setting");
    return NextResponse.json(body.data);
  } catch {
    return NextResponse.json({ error: "Save failed" }, { status: 500 });
  }
}
EOF

cat > src/app/globals.css <<'EOF'
@tailwind base;
@tailwind components;
@tailwind utilities;
body { @apply bg-slate-50 text-slate-900; }
.input { @apply w-full rounded border border-slate-300 bg-white px-3 py-2; }
.btn { @apply rounded bg-blue-600 px-4 py-2 font-medium text-white disabled:opacity-50; }
EOF
cat > src/app/layout.tsx <<'EOF'
import "./globals.css";
export const metadata = { title: "Pharmacy Management" };
export default function RootLayout({ children }: { children: React.ReactNode }) {
  return <html lang="en"><body>{children}</body></html>;
}
EOF
cat > src/app/login/page.tsx <<'EOF'
"use client";
import { useState } from "react";
import { signIn } from "next-auth/react";

export default function Login() {
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  async function submit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    setBusy(true);
    const f = new FormData(e.currentTarget);
    const r = await signIn("credentials", { email: f.get("email"), password: f.get("password"), redirect: false });
    if (r?.error) { setError("Wrong email or password"); setBusy(false); }
    else window.location.href = "/";
  }
  return (
    <main className="flex min-h-screen items-center justify-center p-4">
      <form onSubmit={submit} className="w-full max-w-sm space-y-3 rounded-lg bg-white p-6 shadow">
        <h1 className="text-xl font-bold">Pharmacy login</h1>
        <input className="input" name="email" type="email" placeholder="Email" required />
        <input className="input" name="password" type="password" placeholder="Password" required />
        {error && <p className="text-red-600">{error}</p>}
        <button className="btn w-full" disabled={busy}>Log in</button>
      </form>
    </main>
  );
}
EOF

cat > src/components/Sidebar.tsx <<'EOF'
"use client";
import { useState } from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { signOut } from "next-auth/react";

const links = [["", "Dashboard"], ["medicines", "Medicines"], ["batches", "Batches"], ["suppliers", "Suppliers"], ["purchases", "Purchases"], ["customers", "Customers"], ["pos", "POS"], ["sales", "Sales"], ["returns", "Returns"], ["stock-adjustments", "Stock adjustments"], ["low-stock", "Low stock"], ["expiry", "Expiry alerts"], ["reports", "Reports"], ["users", "Users"], ["audit", "Audit log"], ["settings", "Settings"]];
const adminOnly = ["users", "audit", "settings"];

export default function Sidebar({ name, role }: { name: string; role: string }) {
  const path = usePathname();
  const [open, setOpen] = useState(false);
  return (
    <aside className="bg-slate-900 p-3 text-slate-100 md:min-h-screen md:w-56">
      <button className="md:hidden" onClick={() => setOpen(!open)}>☰ Menu</button>
      <nav className={`${open ? "block" : "hidden"} md:block`}>
        <p className="py-2 text-sm text-slate-400">{name} ({role})</p>
        {links.filter(([h]) => role === "admin" || !adminOnly.includes(h)).map(([h, label]) => (
          <Link key={h} href={`/${h}`} onClick={() => setOpen(false)} className={`block rounded px-3 py-2 ${path === `/${h}` ? "bg-blue-600" : ""}`}>{label}</Link>
        ))}
        <button className="mt-3 px-3 py-2 text-red-300" onClick={async () => { await signOut({ redirect: false }); window.location.href = "/login"; }}>Log out</button>
      </nav>
    </aside>
  );
}
EOF
cat > src/components/KpiCard.tsx <<'EOF'
export default function KpiCard({ label, value }: { label: string; value: string | number }) {
  return (
    <div className="rounded-lg border-l-4 border-blue-600 bg-white p-4">
      <p className="text-sm text-slate-500">{label}</p>
      <p className="text-2xl font-bold">{value}</p>
    </div>
  );
}
EOF
cat > src/components/DataTable.tsx <<'EOF'
type Column<T> = { header: string; cell: (row: T) => React.ReactNode };
export default function DataTable<T extends { id: number }>({ columns, rows }: { columns: Column<T>[]; rows: T[] }) {
  return (
    <div className="overflow-x-auto rounded-lg bg-white">
      <table className="w-full text-left text-sm">
        <thead className="bg-slate-200"><tr>{columns.map((c) => <th key={c.header} className="p-2">{c.header}</th>)}</tr></thead>
        <tbody>
          {rows.map((r) => <tr key={r.id} className="even:bg-slate-100">{columns.map((c) => <td key={c.header} className="p-2">{c.cell(r)}</td>)}</tr>)}
          {!rows.length && <tr><td className="p-3 text-slate-500" colSpan={columns.length}>No records</td></tr>}
        </tbody>
      </table>
    </div>
  );
}
EOF
cat > src/components/Modal.tsx <<'EOF'
"use client";
export default function Modal({ open, title, onClose, children }: { open: boolean; title: string; onClose: () => void; children: React.ReactNode }) {
  if (!open) return null;
  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4">
      <div className="max-h-full w-full max-w-md overflow-y-auto rounded-lg bg-white p-4">
        <div className="mb-3 flex justify-between"><h2 className="font-bold">{title}</h2><button onClick={onClose}>✕</button></div>
        {children}
      </div>
    </div>
  );
}
EOF

cat > "src/app/(dashboard)/layout.tsx" <<'EOF'
import { redirect } from "next/navigation";
import { currentUser } from "@/lib/auth";
import Sidebar from "@/components/Sidebar";

export default async function DashboardLayout({ children }: { children: React.ReactNode }) {
  const user = await currentUser();
  if (!user) redirect("/login");
  return (
    <div className="md:flex">
      <Sidebar name={user.name} role={user.role} />
      <main className="min-w-0 flex-1 p-4">{children}</main>
    </div>
  );
}
EOF
cat > "src/app/(dashboard)/page.tsx" <<'EOF'
import { prisma } from "@/lib/prisma";
import { getSettings } from "@/lib/settings";
import KpiCard from "@/components/KpiCard";
import DataTable from "@/components/DataTable";

export default async function Dashboard() {
  const today = new Date(); today.setHours(0, 0, 0, 0);
  const soon = new Date(Date.now() + 30 * 86400000);
  const [s, count, stock, sales, revenue, low, expiring] = await Promise.all([
    getSettings(),
    prisma.medicine.count(),
    prisma.medicine.aggregate({ _sum: { stock: true } }),
    prisma.sale.count({ where: { returned: false } }),
    prisma.sale.aggregate({ _sum: { total: true }, where: { returned: false, createdAt: { gte: today } } }),
    prisma.medicine.findMany({ where: { stock: { lte: prisma.medicine.fields.reorderLevel } } }),
    prisma.batch.findMany({ where: { expiry: { lte: soon }, quantity: { gt: 0 } }, include: { medicine: true }, orderBy: { expiry: "asc" }, take: 5 }),
  ]);
  return (
    <div className="space-y-4">
      <h1 className="text-2xl font-bold">{s.pharmacyName}</h1>
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        <KpiCard label="Medicines" value={count} />
        <KpiCard label="Units in stock" value={stock._sum.stock ?? 0} />
        <KpiCard label="Total sales" value={sales} />
        <KpiCard label="Today's revenue" value={`${s.currency} ${revenue._sum.total ?? 0}`} />
      </div>
      <h2 className="font-bold">Low stock</h2>
      <DataTable rows={low} columns={[{ header: "Medicine", cell: (m) => m.name }, { header: "Stock", cell: (m) => m.stock }, { header: "Reorder at", cell: (m) => m.reorderLevel }]} />
      <h2 className="font-bold">Expiring within 30 days</h2>
      <DataTable rows={expiring} columns={[{ header: "Medicine", cell: (b) => b.medicine.name }, { header: "Batch", cell: (b) => b.batchNo }, { header: "Expiry", cell: (b) => <span className="text-red-600">{b.expiry.toLocaleDateString("en-GB")}</span> }]} />
    </div>
  );
}
EOF
cat > "src/app/(dashboard)/settings/page.tsx" <<'EOF'
import { redirect } from "next/navigation";
import { currentUser } from "@/lib/auth";
import { getSettings } from "@/lib/settings";
import SettingsForm from "./SettingsForm";

export default async function SettingsPage() {
  if ((await currentUser())?.role !== "admin") redirect("/");
  return <SettingsForm initial={await getSettings()} />;
}
EOF
cat > "src/app/(dashboard)/settings/SettingsForm.tsx" <<'EOF'
"use client";
import { useState } from "react";
import type { Settings } from "@/lib/settings";

const fields: [keyof Settings, string][] = [["pharmacyName", "Pharmacy name"], ["address", "Address"], ["phone", "Phone"], ["tax", "Tax %"], ["currency", "Currency"]];

export default function SettingsForm({ initial }: { initial: Settings }) {
  const [data, setData] = useState(initial);
  const [msg, setMsg] = useState("");
  async function save(e: React.FormEvent) {
    e.preventDefault();
    const r = await fetch("/api/settings", { method: "PATCH", headers: { "Content-Type": "application/json" }, body: JSON.stringify(data) });
    setMsg(r.ok ? "Saved" : "Not saved. Check the values.");
  }
  return (
    <form onSubmit={save} className="max-w-md space-y-3">
      <h1 className="text-2xl font-bold">Settings</h1>
      {fields.map(([k, label]) => (
        <label key={k} className="block text-sm">{label}
          <input className="input" value={data[k]} onChange={(e) => setData({ ...data, [k]: e.target.value })} />
        </label>
      ))}
      <button className="btn">Save settings</button>
      <p>{msg}</p>
    </form>
  );
}
EOF

npm i -g pnpm@9.15.4
pnpm install
pnpm prisma db push
pnpm tsx prisma/seed.ts
echo "Ready. Run: pnpm dev"
pnpm dev

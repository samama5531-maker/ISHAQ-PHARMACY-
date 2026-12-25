#!/usr/bin/env bash
set -e
[ -f src/app/api/sales/route.ts ] || { echo "Pehle batch4.sh chalayen"; exit 1; }
D="src/app/(dashboard)"
mkdir -p src/app/api/{users,reports,audit,backup} "$D"/{users,reports,audit,backup,notifications}
grep -q '^TZ=' .env || echo 'TZ=Asia/Karachi' >> .env

sed -i '/^export async function currentUser/,$d' src/lib/auth.ts
cat >> src/lib/auth.ts <<'EOF'
export async function currentUser() {
  const s = await auth();
  const id = Number((s?.user as { id?: string } | undefined)?.id);
  if (!id) return null;
  // read from the database so blocked users and role changes apply at once
  const u = await prisma.user.findUnique({ where: { id } });
  return u?.active ? { id: String(u.id), name: u.name, role: u.role } : null;
}
EOF

cat > src/app/api/users/route.ts <<'EOF'
import bcrypt from "bcryptjs";
import { z } from "zod";
import { prisma } from "@/lib/prisma";
import { audit } from "@/lib/audit";
import { currentUser } from "@/lib/auth";
import { fail, handle } from "@/lib/api";

const schema = z.object({
  name: z.string().trim().min(1), email: z.string().trim().email(),
  password: z.string().refine((v) => v === "" || v.length >= 6),
  role: z.enum(["admin", "pharmacist", "staff"]), active: z.enum(["yes", "no"]),
});
const idOf = (req: Request) => Number(new URL(req.url).searchParams.get("id"));
const isAdmin = async () => (await currentUser())?.role === "admin";
const select = { id: true, name: true, email: true, role: true, active: true };

async function parse(req: Request) {
  const { password, active, ...rest } = schema.parse(await req.json());
  return { ...rest, active: active === "yes", ...(password && { password: await bcrypt.hash(password, 10) }) };
}
export async function GET() {
  if (!(await isAdmin())) return fail("Forbidden", 403);
  return handle(false, () => prisma.user.findMany({ select }));
}
export async function POST(req: Request) {
  if (!(await isAdmin())) return fail("Forbidden", 403);
  return handle(true, async (uid) => {
    const data = await parse(req);
    if (!data.password) throw new Error("Password required (6+ characters)");
    const row = await prisma.user.create({ data: { ...data, password: data.password }, select });
    await audit(uid, "CREATE", "User", row.id);
    return row;
  });
}
export async function PATCH(req: Request) {
  if (!(await isAdmin())) return fail("Forbidden", 403);
  return handle(true, async (uid) => {
    const data = await parse(req);
    if (idOf(req) === uid && (data.role !== "admin" || !data.active)) throw new Error("You cannot block or demote yourself");
    const row = await prisma.user.update({ where: { id: idOf(req) }, data, select });
    await audit(uid, "UPDATE", "User", row.id);
    return row;
  });
}
export async function DELETE(req: Request) {
  if (!(await isAdmin())) return fail("Forbidden", 403);
  return handle(true, async (uid) => {
    if (idOf(req) === uid) throw new Error("You cannot delete yourself");
    const row = await prisma.user.delete({ where: { id: idOf(req) }, select });
    await audit(uid, "DELETE", "User", row.id, row.email);
    return row;
  });
}
EOF
sed -i 's/"Barcode or phone already exists"/"Barcode, phone or email already exists"/' src/lib/api.ts

cat > "$D/users/page.tsx" <<'EOF'
import { redirect } from "next/navigation";
import { prisma } from "@/lib/prisma";
import { currentUser } from "@/lib/auth";
import Crud from "@/components/Crud";

export default async function Page() {
  if ((await currentUser())?.role !== "admin") redirect("/");
  const rows = (await prisma.user.findMany()).map((u) => ({ id: u.id, name: u.name, email: u.email, role: u.role, active: u.active ? "yes" : "no" }));
  return <Crud title="Users and staff" rows={rows} endpoint="/api/users" editUrl="query" canWrite
    fields={[
      { key: "name", label: "Name" }, { key: "email", label: "Email", type: "email" },
      { key: "password", label: "Password (leave empty to keep)", type: "password", optional: true },
      { key: "role", label: "Role", options: [["admin", "Admin"], ["pharmacist", "Pharmacist"], ["staff", "Staff"]] },
      { key: "active", label: "Active", options: [["yes", "Yes"], ["no", "No"]] },
    ]}
    columns={[["name", "Name"], ["email", "Email"], ["role", "Role"], ["active", "Active"]]} />;
}
EOF

cat > src/lib/reports.ts <<'EOF'
import { prisma } from "./prisma";

export async function getReports() {
  const sales = await prisma.sale.findMany({ where: { returned: false }, include: { items: { include: { medicine: true } } } });
  const days = Array.from({ length: 7 }, (_, i) => {
    const date = new Date(Date.now() - (6 - i) * 86400000).toLocaleDateString("en-GB");
    const list = sales.filter((s) => s.createdAt.toLocaleDateString("en-GB") === date);
    return { day: date.slice(0, 5), sales: list.length, revenue: list.reduce((t, s) => t + s.total, 0) };
  });
  const sold = new Map<string, number>();
  for (const s of sales) for (const i of s.items) sold.set(i.medicine.name, (sold.get(i.medicine.name) ?? 0) + i.quantity);
  const top = Array.from(sold, ([name, quantity]) => ({ name, quantity })).sort((a, b) => b.quantity - a.quantity).slice(0, 5);
  return { days, top, revenue: sales.reduce((t, s) => t + s.total, 0) };
}
EOF
cat > src/app/api/reports/route.ts <<'EOF'
import { handle } from "@/lib/api";
import { getReports } from "@/lib/reports";
export function GET() {
  return handle(false, getReports);
}
EOF
cat > "$D/reports/page.tsx" <<'EOF'
import { getReports } from "@/lib/reports";
import Charts from "./Charts";
export default async function Page() {
  return <Charts {...await getReports()} />;
}
EOF
cat > "$D/reports/Charts.tsx" <<'EOF'
"use client";
import { Bar, BarChart, Line, LineChart, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";

type Props = { days: { day: string; sales: number; revenue: number }[]; top: { name: string; quantity: number }[]; revenue: number };

export default function Charts({ days, top, revenue }: Props) {
  return (
    <div className="space-y-4">
      <h1 className="text-2xl font-bold">Reports</h1>
      <p>Total revenue: {revenue.toFixed(2)}</p>
      <h2 className="font-bold">Sales, last 7 days</h2>
      <ResponsiveContainer width="100%" height={220}>
        <BarChart data={days}><XAxis dataKey="day" /><YAxis allowDecimals={false} /><Tooltip /><Bar dataKey="sales" fill="#2563eb" /></BarChart>
      </ResponsiveContainer>
      <h2 className="font-bold">Revenue, last 7 days</h2>
      <ResponsiveContainer width="100%" height={220}>
        <LineChart data={days}><XAxis dataKey="day" /><YAxis /><Tooltip /><Line dataKey="revenue" stroke="#16a34a" /></LineChart>
      </ResponsiveContainer>
      <h2 className="font-bold">Top 5 medicines</h2>
      <ResponsiveContainer width="100%" height={220}>
        <BarChart data={top} layout="vertical"><XAxis type="number" /><YAxis type="category" dataKey="name" width={110} /><Tooltip /><Bar dataKey="quantity" fill="#475569" /></BarChart>
      </ResponsiveContainer>
    </div>
  );
}
EOF

cat > src/app/api/audit/route.ts <<'EOF'
import { prisma } from "@/lib/prisma";
import { currentUser } from "@/lib/auth";
import { fail, handle } from "@/lib/api";
export async function GET() {
  if ((await currentUser())?.role !== "admin") return fail("Forbidden", 403);
  return handle(false, () => prisma.auditLog.findMany({ orderBy: { id: "desc" }, take: 200 }));
}
EOF
cat > "$D/audit/page.tsx" <<'EOF'
import { redirect } from "next/navigation";
import { prisma } from "@/lib/prisma";
import { currentUser } from "@/lib/auth";
import DataTable from "@/components/DataTable";

export default async function Page() {
  if ((await currentUser())?.role !== "admin") redirect("/");
  const rows = await prisma.auditLog.findMany({ orderBy: { id: "desc" }, take: 200 });
  const names = new Map((await prisma.user.findMany()).map((u) => [u.id, u.name]));
  return (
    <div className="space-y-3">
      <h1 className="text-2xl font-bold">Audit log</h1>
      <DataTable rows={rows} columns={[
        { header: "Time", cell: (r) => r.createdAt.toLocaleString("en-GB") },
        { header: "User", cell: (r) => names.get(r.userId ?? 0) ?? "Unknown" },
        { header: "Action", cell: (r) => r.action },
        { header: "Record", cell: (r) => `${r.entity} ${r.entityId ?? ""} ${r.detail ?? ""}` },
      ]} />
    </div>
  );
}
EOF

cat > src/app/api/backup/route.ts <<'EOF'
import { copyFile, readFile, writeFile } from "fs/promises";
import path from "path";
import { NextResponse } from "next/server";
import { prisma } from "@/lib/prisma";
import { currentUser } from "@/lib/auth";
import { audit } from "@/lib/audit";
import { fail } from "@/lib/api";

const file = path.join(process.cwd(), "prisma", "dev.db");

export async function GET() {
  if ((await currentUser())?.role !== "admin") return fail("Forbidden", 403);
  return new NextResponse(new Uint8Array(await readFile(file)), { headers: { "Content-Type": "application/octet-stream", "Content-Disposition": 'attachment; filename="pharmacy-backup.db"' } });
}
export async function POST(req: Request) {
  const user = await currentUser();
  if (user?.role !== "admin") return fail("Forbidden", 403);
  try {
    const upload = (await req.formData()).get("file");
    if (!(upload instanceof File)) return fail("Choose a file");
    const data = Buffer.from(await upload.arrayBuffer());
    if (!data.subarray(0, 15).equals(Buffer.from("SQLite format 3"))) return fail("Not a backup file");
    await prisma.$disconnect();
    await copyFile(file, `${file}.bak`);
    await writeFile(file, data);
    await audit(null, "UPDATE", "Backup", undefined, `restored by ${user.name}`);
    return NextResponse.json({ ok: true });
  } catch {
    return fail("Restore failed", 500);
  }
}
EOF
cat > "$D/backup/page.tsx" <<'EOF'
import { redirect } from "next/navigation";
import { currentUser } from "@/lib/auth";
import Restore from "./Restore";

export default async function Page() {
  if ((await currentUser())?.role !== "admin") redirect("/");
  return (
    <div className="max-w-md space-y-4">
      <h1 className="text-2xl font-bold">Backup and restore</h1>
      <a className="btn inline-block" href="/api/backup">Download backup</a>
      <Restore />
    </div>
  );
}
EOF
cat > "$D/backup/Restore.tsx" <<'EOF'
"use client";
import { useState } from "react";
export default function Restore() {
  const [msg, setMsg] = useState("");
  async function restore(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!confirm("This replaces all current data. Continue?")) return;
    const r = await fetch("/api/backup", { method: "POST", body: new FormData(e.currentTarget) });
    setMsg(r.ok ? "Restored. Restart the app." : (await r.json()).error);
  }
  return (
    <form onSubmit={restore} className="space-y-2">
      <input className="input" type="file" name="file" accept=".db" required />
      <button className="btn !bg-red-600">Restore</button>
      <p>{msg}</p>
    </form>
  );
}
EOF

cat > "$D/layout.tsx" <<'EOF'
import Link from "next/link";
import { redirect } from "next/navigation";
import { currentUser } from "@/lib/auth";
import { prisma } from "@/lib/prisma";
import Sidebar from "@/components/Sidebar";

export default async function DashboardLayout({ children }: { children: React.ReactNode }) {
  const user = await currentUser();
  if (!user) redirect("/login");
  const [low, expiry] = await Promise.all([
    prisma.medicine.count({ where: { stock: { lte: prisma.medicine.fields.reorderLevel } } }),
    prisma.batch.count({ where: { quantity: { gt: 0 }, expiry: { lte: new Date(Date.now() + 30 * 86400000) } } }),
  ]);
  return (
    <div className="md:flex">
      <Sidebar name={user.name} role={user.role} />
      <main className="min-w-0 flex-1 p-4">
        <div className="no-print flex justify-end gap-4">
          <Link href="/notifications">🔔 {low + expiry}</Link>
          {user.role === "admin" && <Link className="text-blue-600" href="/backup">Backup</Link>}
        </div>
        {children}
      </main>
    </div>
  );
}
EOF
cat > "$D/notifications/page.tsx" <<'EOF'
import Link from "next/link";
import { prisma } from "@/lib/prisma";

export default async function Page() {
  const low = await prisma.medicine.count({ where: { stock: { lte: prisma.medicine.fields.reorderLevel } } });
  const expiry = await prisma.batch.count({ where: { quantity: { gt: 0 }, expiry: { lte: new Date(Date.now() + 30 * 86400000) } } });
  console.log(`[email stub] low stock: ${low}, expiry alerts: ${expiry}`);
  return (
    <div className="space-y-3">
      <h1 className="text-2xl font-bold">Notifications</h1>
      <Link className="block text-blue-600" href="/low-stock">{low} medicines low in stock</Link>
      <Link className="block text-blue-600" href="/expiry">{expiry} batches expired or expiring soon</Link>
    </div>
  );
}
EOF
echo "Batch 5 tayyar. Chalayen: pnpm dev"

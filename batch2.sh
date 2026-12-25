#!/usr/bin/env bash
set -e
[ -f src/lib/auth.ts ] || { echo "Pehle setup.sh chalayen (project folder me)"; exit 1; }
D="src/app/(dashboard)"
mkdir -p "src/app/api/medicines/[id]" src/app/api/batches src/app/api/stock-adjustments "$D/medicines" "$D/batches" "$D/stock-adjustments" "$D/low-stock" "$D/expiry"

cat > src/lib/api.ts <<'EOF'
import { NextResponse } from "next/server";
import { z } from "zod";
import { currentUser } from "./auth";

export const num = z.string().trim().min(1).pipe(z.coerce.number().finite().min(0));
export const int = z.string().trim().min(1).pipe(z.coerce.number().int().min(0));
export const optional = z.string().trim().transform((v) => v || null);

export const fail = (error: string, status = 400) => NextResponse.json({ error }, { status });

export async function handle(write: boolean, run: (userId: number) => Promise<unknown>) {
  const user = await currentUser();
  if (!user) return fail("Unauthorized", 401);
  if (write && user.role === "staff") return fail("Forbidden", 403);
  try {
    return NextResponse.json(await run(Number(user.id)));
  } catch (e) {
    if (e instanceof z.ZodError) return fail("Invalid input: " + e.issues[0].path.join("."));
    const code = (e as { code?: string }).code;
    if (code === "P2002") return fail("Barcode already exists");
    if (code === "P2003") return fail("Record is in use and cannot be deleted");
    if (code === "P2025") return fail("Record not found", 404);
    return fail(e instanceof Error ? e.message : "Failed", 500);
  }
}
EOF
cat > src/lib/schemas.ts <<'EOF'
import { z } from "zod";
import { int, num, optional } from "./api";

export const medicine = z.object({
  name: z.string().trim().min(1), genericName: optional, category: optional,
  unit: z.string().trim().min(1), price: num, reorderLevel: int, barcode: optional,
});
export const batch = z.object({
  medicineId: int, batchNo: z.string().trim().min(1),
  expiry: z.string().min(1).pipe(z.coerce.date()), quantity: int, costPrice: num,
});
EOF

cat > src/app/api/medicines/route.ts <<'EOF'
import { prisma } from "@/lib/prisma";
import { audit } from "@/lib/audit";
import { handle, int } from "@/lib/api";
import { medicine } from "@/lib/schemas";

export function GET() {
  return handle(false, () => prisma.medicine.findMany({ orderBy: { name: "asc" } }));
}
export function POST(req: Request) {
  return handle(true, async (uid) => {
    const data = medicine.extend({ stock: int }).parse(await req.json());
    const row = await prisma.medicine.create({ data });
    await audit(uid, "CREATE", "Medicine", row.id);
    return row;
  });
}
EOF
cat > "src/app/api/medicines/[id]/route.ts" <<'EOF'
import { prisma } from "@/lib/prisma";
import { audit } from "@/lib/audit";
import { handle } from "@/lib/api";
import { medicine } from "@/lib/schemas";

type Ctx = { params: { id: string } };

export function GET(_: Request, { params }: Ctx) {
  return handle(false, () => prisma.medicine.findUniqueOrThrow({ where: { id: Number(params.id) } }));
}
export function PATCH(req: Request, { params }: Ctx) {
  return handle(true, async (uid) => {
    const data = medicine.parse(await req.json());
    const row = await prisma.medicine.update({ where: { id: Number(params.id) }, data });
    await audit(uid, "UPDATE", "Medicine", row.id);
    return row;
  });
}
export function DELETE(_: Request, { params }: Ctx) {
  return handle(true, async (uid) => {
    const row = await prisma.medicine.delete({ where: { id: Number(params.id) } });
    await audit(uid, "DELETE", "Medicine", row.id, row.name);
    return row;
  });
}
EOF
cat > src/app/api/batches/route.ts <<'EOF'
import { prisma } from "@/lib/prisma";
import { audit } from "@/lib/audit";
import { handle } from "@/lib/api";
import { batch } from "@/lib/schemas";

const idOf = (req: Request) => Number(new URL(req.url).searchParams.get("id"));

export function GET() {
  return handle(false, () => prisma.batch.findMany({ include: { medicine: true }, orderBy: { expiry: "asc" } }));
}
export function POST(req: Request) {
  return handle(true, async (uid) => {
    const row = await prisma.batch.create({ data: batch.parse(await req.json()) });
    await audit(uid, "CREATE", "Batch", row.id);
    return row;
  });
}
export function PATCH(req: Request) {
  return handle(true, async (uid) => {
    const row = await prisma.batch.update({ where: { id: idOf(req) }, data: batch.parse(await req.json()) });
    await audit(uid, "UPDATE", "Batch", row.id);
    return row;
  });
}
export function DELETE(req: Request) {
  return handle(true, async (uid) => {
    const row = await prisma.batch.delete({ where: { id: idOf(req) } });
    await audit(uid, "DELETE", "Batch", row.id);
    return row;
  });
}
EOF
cat > src/app/api/stock-adjustments/route.ts <<'EOF'
import { z } from "zod";
import { prisma } from "@/lib/prisma";
import { audit } from "@/lib/audit";
import { handle, int } from "@/lib/api";

const schema = z.object({
  medicineId: int,
  delta: z.string().trim().min(1).pipe(z.coerce.number().int().refine((n) => n !== 0)),
  reason: z.string().trim().min(1),
});

export function GET() {
  return handle(false, () => prisma.stockAdjustment.findMany({ orderBy: { createdAt: "desc" } }));
}
export function POST(req: Request) {
  return handle(true, async (uid) => {
    const data = schema.parse(await req.json());
    const row = await prisma.$transaction(async (tx) => {
      const changed = await tx.medicine.updateMany({
        where: { id: data.medicineId, stock: { gte: -data.delta } },
        data: { stock: { increment: data.delta } },
      });
      if (!changed.count) throw new Error("Not enough stock");
      return tx.stockAdjustment.create({ data });
    });
    await audit(uid, "CREATE", "StockAdjustment", row.id);
    return row;
  });
}
EOF

cat > src/components/Crud.tsx <<'EOF'
"use client";
import { useState } from "react";
import { useRouter } from "next/navigation";
import DataTable from "./DataTable";
import Modal from "./Modal";

export type Field = { key: string; label: string; type?: string; options?: [string, string][]; createOnly?: boolean; optional?: boolean };
export type Row = { id: number; [key: string]: string | number | null };
type Props = {
  title: string; rows: Row[]; fields: Field[]; columns: [string, string][];
  endpoint: string; canWrite: boolean; editUrl?: "path" | "query"; filterKey?: string;
};

export default function Crud({ title, rows, fields, columns, endpoint, canWrite, editUrl, filterKey }: Props) {
  const router = useRouter();
  const [q, setQ] = useState("");
  const [filter, setFilter] = useState("");
  const [form, setForm] = useState<Record<string, string> | null>(null);
  const [id, setId] = useState<number | null>(null);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  const url = (n: number) => (editUrl === "path" ? `${endpoint}/${n}` : `${endpoint}?id=${n}`);
  const options = filterKey ? Array.from(new Set(rows.map((r) => r[filterKey]).filter(Boolean))) : [];
  const shown = rows.filter((r) =>
    Object.values(r).join(" ").toLowerCase().includes(q.toLowerCase()) && (!filter || r[filterKey!] === filter));

  function open(row?: Row) {
    setError("");
    setId(row?.id ?? null);
    setForm(Object.fromEntries(fields.map((f) => [f.key, String(row?.[f.key] ?? "")])));
  }
  async function send(target: string, method: string, body?: object) {
    setBusy(true);
    try {
      const r = await fetch(target, { method, headers: { "Content-Type": "application/json" }, body: body && JSON.stringify(body) });
      if (!r.ok) throw new Error((await r.json()).error);
      setForm(null);
      router.refresh();
    } catch (e) {
      const message = e instanceof Error ? e.message : "Failed";
      if (method === "DELETE") alert(message); else setError(message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-3">
      <h1 className="text-2xl font-bold">{title}</h1>
      <div className="flex flex-wrap gap-2">
        <input className="input max-w-xs" placeholder="Search" value={q} onChange={(e) => setQ(e.target.value)} />
        {filterKey && (
          <select className="input max-w-[12rem]" value={filter} onChange={(e) => setFilter(e.target.value)}>
            <option value="">All categories</option>
            {options.map((o) => <option key={String(o)}>{o}</option>)}
          </select>
        )}
        {canWrite && <button className="btn" onClick={() => open()}>Add New</button>}
      </div>
      <DataTable rows={shown} columns={[
        ...columns.map(([key, header]) => ({ header, cell: (r: Row) => r[key] })),
        ...(canWrite && editUrl ? [{ header: "Actions", cell: (r: Row) => (
          <span className="flex gap-3">
            <button className="text-blue-600" onClick={() => open(r)}>Edit</button>
            <button className="text-red-600" disabled={busy} onClick={() => confirm("Delete this record?") && send(url(r.id), "DELETE")}>Delete</button>
          </span>
        ) }] : []),
      ]} />
      <Modal open={!!form} title={id ? "Edit" : "Add New"} onClose={() => setForm(null)}>
        <form className="space-y-2" onSubmit={(e) => { e.preventDefault(); send(id ? url(id) : endpoint, id ? "PATCH" : "POST", form!); }}>
          {form && fields.filter((f) => !(id && f.createOnly)).map((f) => (
            <label key={f.key} className="block text-sm">{f.label}
              {f.options ? (
                <select className="input" required value={form[f.key]} onChange={(e) => setForm({ ...form, [f.key]: e.target.value })}>
                  <option value="">Select</option>
                  {f.options.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
                </select>
              ) : (
                <input className="input" type={f.type ?? "text"} step="any" required={!f.optional} value={form[f.key]} onChange={(e) => setForm({ ...form, [f.key]: e.target.value })} />
              )}
            </label>
          ))}
          {error && <p className="text-red-600">{error}</p>}
          <button className="btn" disabled={busy}>Save</button>
        </form>
      </Modal>
    </div>
  );
}
EOF

cat > "$D/medicines/page.tsx" <<'EOF'
import { prisma } from "@/lib/prisma";
import { currentUser } from "@/lib/auth";
import Crud, { Field } from "@/components/Crud";

const fields: Field[] = [
  { key: "name", label: "Name" }, { key: "genericName", label: "Generic name", optional: true },
  { key: "category", label: "Category", optional: true }, { key: "unit", label: "Unit" },
  { key: "price", label: "Price", type: "number" }, { key: "stock", label: "Opening stock", type: "number", createOnly: true },
  { key: "reorderLevel", label: "Reorder level", type: "number" }, { key: "barcode", label: "Barcode", optional: true },
];

export default async function Page() {
  const user = await currentUser();
  const rows = (await prisma.medicine.findMany({ orderBy: { name: "asc" } })).map(({ createdAt, ...m }) => m);
  return <Crud title="Medicines and inventory" rows={rows} fields={fields} endpoint="/api/medicines" editUrl="path" filterKey="category" canWrite={user?.role !== "staff"}
    columns={[["name", "Name"], ["genericName", "Generic"], ["category", "Category"], ["price", "Price"], ["stock", "Stock"], ["unit", "Unit"]]} />;
}
EOF
cat > "$D/batches/page.tsx" <<'EOF'
import { prisma } from "@/lib/prisma";
import { currentUser } from "@/lib/auth";
import Crud from "@/components/Crud";

export default async function Page() {
  const user = await currentUser();
  const meds = await prisma.medicine.findMany({ orderBy: { name: "asc" } });
  const batches = await prisma.batch.findMany({ include: { medicine: true }, orderBy: { expiry: "asc" } });
  const rows = batches.map((b) => ({ id: b.id, medicineId: b.medicineId, medicine: b.medicine.name, batchNo: b.batchNo, expiry: b.expiry.toISOString().slice(0, 10), quantity: b.quantity, costPrice: b.costPrice }));
  return <Crud title="Batches" rows={rows} endpoint="/api/batches" editUrl="query" canWrite={user?.role !== "staff"}
    fields={[
      { key: "medicineId", label: "Medicine", options: meds.map((m) => [String(m.id), m.name]) },
      { key: "batchNo", label: "Batch no" }, { key: "expiry", label: "Expiry", type: "date" },
      { key: "quantity", label: "Quantity", type: "number" }, { key: "costPrice", label: "Cost price", type: "number" },
    ]}
    columns={[["medicine", "Medicine"], ["batchNo", "Batch"], ["expiry", "Expiry"], ["quantity", "Qty"], ["costPrice", "Cost"]]} />;
}
EOF
cat > "$D/stock-adjustments/page.tsx" <<'EOF'
import { prisma } from "@/lib/prisma";
import { currentUser } from "@/lib/auth";
import Crud from "@/components/Crud";

export default async function Page() {
  const user = await currentUser();
  const meds = await prisma.medicine.findMany({ orderBy: { name: "asc" } });
  const names = new Map(meds.map((m) => [m.id, m.name]));
  const list = await prisma.stockAdjustment.findMany({ orderBy: { createdAt: "desc" } });
  const rows = list.map((a) => ({ id: a.id, medicine: names.get(a.medicineId) ?? "Deleted", delta: a.delta, reason: a.reason, date: a.createdAt.toLocaleDateString("en-GB") }));
  return <Crud title="Stock adjustments" rows={rows} endpoint="/api/stock-adjustments" canWrite={user?.role !== "staff"}
    fields={[
      { key: "medicineId", label: "Medicine", options: meds.map((m) => [String(m.id), `${m.name} (${m.stock})`]) },
      { key: "delta", label: "Change (+10 or -5)", type: "number" }, { key: "reason", label: "Reason" },
    ]}
    columns={[["date", "Date"], ["medicine", "Medicine"], ["delta", "Change"], ["reason", "Reason"]]} />;
}
EOF
cat > "$D/low-stock/page.tsx" <<'EOF'
import { prisma } from "@/lib/prisma";
import DataTable from "@/components/DataTable";

export default async function Page() {
  const rows = await prisma.medicine.findMany({ where: { stock: { lte: prisma.medicine.fields.reorderLevel } }, orderBy: { stock: "asc" } });
  return (
    <div className="space-y-3">
      <h1 className="text-2xl font-bold">Low stock</h1>
      <DataTable rows={rows} columns={[{ header: "Medicine", cell: (m) => m.name }, { header: "Stock", cell: (m) => m.stock }, { header: "Reorder at", cell: (m) => m.reorderLevel }]} />
    </div>
  );
}
EOF
cat > "$D/expiry/page.tsx" <<'EOF'
import { prisma } from "@/lib/prisma";
import DataTable from "@/components/DataTable";

export default async function Page() {
  const rows = await prisma.batch.findMany({ where: { expiry: { lte: new Date(Date.now() + 30 * 86400000) }, quantity: { gt: 0 } }, include: { medicine: true }, orderBy: { expiry: "asc" } });
  return (
    <div className="space-y-3">
      <h1 className="text-2xl font-bold">Expired and expiring within 30 days</h1>
      <DataTable rows={rows} columns={[{ header: "Medicine", cell: (b) => b.medicine.name }, { header: "Batch", cell: (b) => b.batchNo }, { header: "Qty", cell: (b) => b.quantity }, { header: "Expiry", cell: (b) => <span className="text-red-600">{b.expiry.toLocaleDateString("en-GB")}</span> }]} />
    </div>
  );
}
EOF
echo "Batch 2 tayyar. Chalayen: pnpm dev"

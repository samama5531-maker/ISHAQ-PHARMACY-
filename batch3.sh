#!/usr/bin/env bash
set -e
[ -f src/lib/api.ts ] || { echo "Pehle batch2.sh chalayen"; exit 1; }
D="src/app/(dashboard)"
mkdir -p src/app/api/suppliers src/app/api/purchases "$D/suppliers" "$D/purchases"

cat > src/app/api/suppliers/route.ts <<'EOF'
import { z } from "zod";
import { prisma } from "@/lib/prisma";
import { audit } from "@/lib/audit";
import { handle, optional } from "@/lib/api";

const schema = z.object({ name: z.string().trim().min(1), phone: optional, email: optional, address: optional });
const idOf = (req: Request) => Number(new URL(req.url).searchParams.get("id"));

export function GET() {
  return handle(false, () => prisma.supplier.findMany({ orderBy: { name: "asc" } }));
}
export function POST(req: Request) {
  return handle(true, async (uid) => {
    const row = await prisma.supplier.create({ data: schema.parse(await req.json()) });
    await audit(uid, "CREATE", "Supplier", row.id);
    return row;
  });
}
export function PATCH(req: Request) {
  return handle(true, async (uid) => {
    const row = await prisma.supplier.update({ where: { id: idOf(req) }, data: schema.parse(await req.json()) });
    await audit(uid, "UPDATE", "Supplier", row.id);
    return row;
  });
}
export function DELETE(req: Request) {
  return handle(true, async (uid) => {
    const row = await prisma.supplier.delete({ where: { id: idOf(req) } });
    await audit(uid, "DELETE", "Supplier", row.id, row.name);
    return row;
  });
}
EOF

cat > src/app/api/purchases/route.ts <<'EOF'
import { z } from "zod";
import { prisma } from "@/lib/prisma";
import { audit } from "@/lib/audit";
import { handle } from "@/lib/api";

const id = z.coerce.number().int().positive();
const create = z.object({
  supplierId: id,
  items: z.array(z.object({ medicineId: id, quantity: id, costPrice: z.coerce.number().min(0) })).min(1),
});
const receive = z.object({
  batches: z.array(z.object({ itemId: id, batchNo: z.string().trim().min(1), expiry: z.string().min(1).pipe(z.coerce.date()) })),
});

export function GET() {
  return handle(false, () => prisma.purchaseOrder.findMany({ include: { supplier: true, items: true }, orderBy: { createdAt: "desc" } }));
}
export function POST(req: Request) {
  return handle(true, async (uid) => {
    const { supplierId, items } = create.parse(await req.json());
    const total = items.reduce((sum, i) => sum + i.quantity * i.costPrice, 0);
    const row = await prisma.purchaseOrder.create({ data: { supplierId, total, items: { create: items } } });
    await audit(uid, "CREATE", "PurchaseOrder", row.id);
    return row;
  });
}
export function PATCH(req: Request) {
  return handle(true, async (uid) => {
    const orderId = id.parse(new URL(req.url).searchParams.get("id"));
    const { batches } = receive.parse(await req.json());
    await prisma.$transaction(async (tx) => {
      const changed = await tx.purchaseOrder.updateMany({ where: { id: orderId, status: "pending" }, data: { status: "received" } });
      if (!changed.count) throw new Error("Order already received");
      const items = await tx.purchaseItem.findMany({ where: { orderId } });
      for (const item of items) {
        const b = batches.find((x) => x.itemId === item.id);
        if (!b) throw new Error("Batch details missing");
        await tx.medicine.update({ where: { id: item.medicineId }, data: { stock: { increment: item.quantity } } });
        await tx.batch.create({ data: { medicineId: item.medicineId, batchNo: b.batchNo, expiry: b.expiry, quantity: item.quantity, costPrice: item.costPrice } });
      }
    });
    await audit(uid, "UPDATE", "PurchaseOrder", orderId, "received");
    return { ok: true };
  });
}
EOF

cat > "$D/suppliers/page.tsx" <<'EOF'
import { prisma } from "@/lib/prisma";
import { currentUser } from "@/lib/auth";
import Crud from "@/components/Crud";

export default async function Page() {
  const user = await currentUser();
  const rows = await prisma.supplier.findMany({ orderBy: { name: "asc" } });
  return <Crud title="Suppliers" rows={rows} endpoint="/api/suppliers" editUrl="query" canWrite={user?.role !== "staff"}
    fields={[{ key: "name", label: "Name" }, { key: "phone", label: "Phone", optional: true }, { key: "email", label: "Email", type: "email", optional: true }, { key: "address", label: "Address", optional: true }]}
    columns={[["name", "Name"], ["phone", "Phone"], ["email", "Email"], ["address", "Address"]]} />;
}
EOF

cat > "$D/purchases/page.tsx" <<'EOF'
import { prisma } from "@/lib/prisma";
import { currentUser } from "@/lib/auth";
import Purchases from "./Purchases";

export default async function Page() {
  const user = await currentUser();
  const [suppliers, medicines, orders] = await Promise.all([
    prisma.supplier.findMany({ orderBy: { name: "asc" } }),
    prisma.medicine.findMany({ orderBy: { name: "asc" } }),
    prisma.purchaseOrder.findMany({ include: { supplier: true, items: { include: { medicine: true } } }, orderBy: { createdAt: "desc" } }),
  ]);
  return <Purchases canWrite={user?.role !== "staff"}
    suppliers={suppliers.map((s) => ({ id: s.id, name: s.name }))}
    medicines={medicines.map((m) => ({ id: m.id, name: m.name }))}
    orders={orders.map((o) => ({ id: o.id, supplier: o.supplier.name, total: o.total, status: o.status, date: o.createdAt.toLocaleDateString("en-GB"),
      items: o.items.map((i) => ({ id: i.id, name: i.medicine.name, quantity: i.quantity })) }))} />;
}
EOF

cat > "$D/purchases/Purchases.tsx" <<'EOF'
"use client";
import { useState } from "react";
import { useRouter } from "next/navigation";
import DataTable from "@/components/DataTable";
import Modal from "@/components/Modal";

type Option = { id: number; name: string };
type Order = { id: number; supplier: string; total: number; status: string; date: string; items: { id: number; name: string; quantity: number }[] };
type Line = { medicineId: string; quantity: string; costPrice: string };
const blank: Line = { medicineId: "", quantity: "", costPrice: "" };

export default function Purchases({ suppliers, medicines, orders, canWrite }: { suppliers: Option[]; medicines: Option[]; orders: Order[]; canWrite: boolean }) {
  const router = useRouter();
  const [q, setQ] = useState("");
  const [adding, setAdding] = useState(false);
  const [supplierId, setSupplierId] = useState("");
  const [lines, setLines] = useState<Line[]>([blank]);
  const [receiving, setReceiving] = useState<Order | null>(null);
  const [batches, setBatches] = useState<Record<number, { batchNo: string; expiry: string }>>({});
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  const setLine = (i: number, patch: Partial<Line>) => setLines(lines.map((l, n) => (n === i ? { ...l, ...patch } : l)));
  const total = lines.reduce((s, l) => s + Number(l.quantity) * Number(l.costPrice), 0);

  async function send(url: string, method: string, body: object) {
    setBusy(true);
    setError("");
    try {
      const r = await fetch(url, { method, headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
      if (!r.ok) throw new Error((await r.json()).error);
      setAdding(false);
      setReceiving(null);
      router.refresh();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Failed");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-3">
      <h1 className="text-2xl font-bold">Purchase orders</h1>
      <div className="flex gap-2">
        <input className="input max-w-xs" placeholder="Search" value={q} onChange={(e) => setQ(e.target.value)} />
        {canWrite && <button className="btn" onClick={() => { setError(""); setSupplierId(""); setLines([blank]); setAdding(true); }}>Add New</button>}
      </div>
      <DataTable rows={orders.filter((o) => `${o.supplier} ${o.status} ${o.date}`.toLowerCase().includes(q.toLowerCase()))} columns={[
        { header: "Date", cell: (o) => o.date },
        { header: "Supplier", cell: (o) => o.supplier },
        { header: "Items", cell: (o) => o.items.map((i) => `${i.name} x ${i.quantity}`).join(", ") },
        { header: "Total", cell: (o) => o.total },
        { header: "Status", cell: (o) => o.status === "pending" && canWrite
          ? <button className="rounded bg-green-600 px-3 py-1 text-white" onClick={() => { setError(""); setBatches({}); setReceiving(o); }}>Receive</button>
          : o.status },
      ]} />

      <Modal open={adding} title="New purchase order" onClose={() => setAdding(false)}>
        <form className="space-y-2" onSubmit={(e) => { e.preventDefault(); send("/api/purchases", "POST", { supplierId, items: lines }); }}>
          <select className="input" required value={supplierId} onChange={(e) => setSupplierId(e.target.value)}>
            <option value="">Select supplier</option>
            {suppliers.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
          </select>
          {lines.map((l, i) => (
            <div key={i} className="space-y-1 rounded border p-2">
              <select className="input" required value={l.medicineId} onChange={(e) => setLine(i, { medicineId: e.target.value })}>
                <option value="">Select medicine</option>
                {medicines.map((m) => <option key={m.id} value={m.id}>{m.name}</option>)}
              </select>
              <div className="flex gap-1">
                <input className="input" type="number" min="1" required placeholder="Qty" value={l.quantity} onChange={(e) => setLine(i, { quantity: e.target.value })} />
                <input className="input" type="number" min="0" step="any" required placeholder="Unit cost" value={l.costPrice} onChange={(e) => setLine(i, { costPrice: e.target.value })} />
              </div>
              {lines.length > 1 && <button type="button" className="text-sm text-red-600" onClick={() => setLines(lines.filter((_, n) => n !== i))}>Remove</button>}
            </div>
          ))}
          <button type="button" className="text-blue-600" onClick={() => setLines([...lines, blank])}>+ Add item</button>
          <p className="font-bold">Total: {total}</p>
          {error && <p className="text-red-600">{error}</p>}
          <button className="btn" disabled={busy}>Save order</button>
        </form>
      </Modal>

      <Modal open={!!receiving} title="Receive order" onClose={() => setReceiving(null)}>
        <form className="space-y-2" onSubmit={(e) => { e.preventDefault(); send(`/api/purchases?id=${receiving!.id}`, "PATCH", { batches: receiving!.items.map((i) => ({ itemId: i.id, ...batches[i.id] })) }); }}>
          {receiving?.items.map((i) => {
            const b = batches[i.id] ?? { batchNo: "", expiry: "" };
            return (
              <div key={i.id} className="space-y-1 rounded border p-2">
                <p className="text-sm">{i.name} x {i.quantity}</p>
                <input className="input" required placeholder="Batch no" value={b.batchNo} onChange={(e) => setBatches({ ...batches, [i.id]: { ...b, batchNo: e.target.value } })} />
                <label className="block text-sm">Expiry<input className="input" type="date" required value={b.expiry} onChange={(e) => setBatches({ ...batches, [i.id]: { ...b, expiry: e.target.value } })} /></label>
              </div>
            );
          })}
          {error && <p className="text-red-600">{error}</p>}
          <button className="btn" disabled={busy}>Receive and add stock</button>
        </form>
      </Modal>
    </div>
  );
}
EOF
echo "Batch 3 tayyar. Chalayen: pnpm dev"

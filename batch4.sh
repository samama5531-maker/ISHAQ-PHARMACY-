#!/usr/bin/env bash
set -e
[ -f src/components/Crud.tsx ] || { echo "Pehle batch2.sh chalayen"; exit 1; }
D="src/app/(dashboard)"
mkdir -p src/app/api/customers src/app/api/sales "src/app/api/sales/[id]/return" "$D/customers" "$D/pos" "$D/sales/[id]" "$D/returns"
grep -q "@media print" src/app/globals.css || echo '@media print { aside, .no-print { display: none !important; } }' >> src/app/globals.css

cat > src/app/api/customers/route.ts <<'EOF'
import { z } from "zod";
import { prisma } from "@/lib/prisma";
import { audit } from "@/lib/audit";
import { handle, optional } from "@/lib/api";

const schema = z.object({ name: z.string().trim().min(1), phone: optional });
const idOf = (req: Request) => Number(new URL(req.url).searchParams.get("id"));

export function GET() {
  return handle(false, () => prisma.customer.findMany({ orderBy: { name: "asc" } }));
}
export function POST(req: Request) {
  return handle(true, async (uid) => {
    const row = await prisma.customer.create({ data: schema.parse(await req.json()) });
    await audit(uid, "CREATE", "Customer", row.id);
    return row;
  });
}
export function PATCH(req: Request) {
  return handle(true, async (uid) => {
    const row = await prisma.customer.update({ where: { id: idOf(req) }, data: schema.parse(await req.json()) });
    await audit(uid, "UPDATE", "Customer", row.id);
    return row;
  });
}
export function DELETE(req: Request) {
  return handle(true, async (uid) => {
    const row = await prisma.customer.delete({ where: { id: idOf(req) } });
    await audit(uid, "DELETE", "Customer", row.id, row.name);
    return row;
  });
}
EOF
sed -i 's/"Barcode already exists"/"Barcode or phone already exists"/' src/lib/api.ts

cat > src/app/api/sales/route.ts <<'EOF'
import { z } from "zod";
import { prisma } from "@/lib/prisma";
import { audit } from "@/lib/audit";
import { handle } from "@/lib/api";
import { getSettings } from "@/lib/settings";

const id = z.coerce.number().int().positive();
const schema = z.object({
  customerId: id.nullable(), discount: z.coerce.number().min(0),
  paymentMode: z.enum(["cash", "card", "wallet"]), prescription: z.string().trim(),
  items: z.array(z.object({ medicineId: id, quantity: id })).min(1),
});

export function GET() {
  return handle(false, () => prisma.sale.findMany({ include: { items: true }, orderBy: { createdAt: "desc" } }));
}
export function POST(req: Request) {
  return handle(false, async (uid) => {
    const data = schema.parse(await req.json());
    const rate = Number((await getSettings()).tax);
    const sale = await prisma.$transaction(async (tx) => {
      const items: { medicineId: number; quantity: number; price: number }[] = [];
      for (const i of data.items) {
        const med = await tx.medicine.findUniqueOrThrow({ where: { id: i.medicineId } });
        const changed = await tx.medicine.updateMany({ where: { id: med.id, stock: { gte: i.quantity } }, data: { stock: { decrement: i.quantity } } });
        if (!changed.count) throw new Error(`Not enough stock: ${med.name}`);
        items.push({ ...i, price: med.price });
      }
      const subtotal = items.reduce((s, i) => s + i.price * i.quantity, 0);
      if (data.discount > subtotal) throw new Error("Discount is more than the bill");
      const tax = Math.round((subtotal - data.discount) * rate) / 100;
      return tx.sale.create({ data: {
        customerId: data.customerId, discount: data.discount, tax, total: subtotal - data.discount + tax,
        paymentMode: data.paymentMode, prescription: data.prescription || null, items: { create: items },
      } });
    });
    await audit(uid, "CREATE", "Sale", sale.id);
    return sale;
  });
}
EOF
cat > "src/app/api/sales/[id]/return/route.ts" <<'EOF'
import { prisma } from "@/lib/prisma";
import { audit } from "@/lib/audit";
import { handle } from "@/lib/api";

export function POST(_: Request, { params }: { params: { id: string } }) {
  return handle(true, async (uid) => {
    const id = Number(params.id);
    await prisma.$transaction(async (tx) => {
      const changed = await tx.sale.updateMany({ where: { id, returned: false }, data: { returned: true } });
      if (!changed.count) throw new Error("Sale already returned");
      for (const i of await tx.saleItem.findMany({ where: { saleId: id } }))
        await tx.medicine.update({ where: { id: i.medicineId }, data: { stock: { increment: i.quantity } } });
    });
    await audit(uid, "UPDATE", "Sale", id, "returned");
    return { ok: true };
  });
}
EOF

cat > "$D/customers/page.tsx" <<'EOF'
import { prisma } from "@/lib/prisma";
import { currentUser } from "@/lib/auth";
import Crud from "@/components/Crud";

export default async function Page() {
  const user = await currentUser();
  const rows = await prisma.customer.findMany({ orderBy: { name: "asc" } });
  return <Crud title="Customers" rows={rows} endpoint="/api/customers" editUrl="query" canWrite={user?.role !== "staff"}
    fields={[{ key: "name", label: "Name" }, { key: "phone", label: "Phone", optional: true }]} columns={[["name", "Name"], ["phone", "Phone"]]} />;
}
EOF
cat > "$D/pos/page.tsx" <<'EOF'
import { prisma } from "@/lib/prisma";
import { getSettings } from "@/lib/settings";
import Pos from "./Pos";

export default async function Page() {
  const [medicines, customers, s] = await Promise.all([
    prisma.medicine.findMany({ orderBy: { name: "asc" }, select: { id: true, name: true, price: true, stock: true, barcode: true } }),
    prisma.customer.findMany({ orderBy: { name: "asc" }, select: { id: true, name: true } }),
    getSettings(),
  ]);
  return <Pos medicines={medicines} customers={customers} rate={Number(s.tax)} currency={s.currency} />;
}
EOF
cat > "$D/pos/Pos.tsx" <<'EOF'
"use client";
import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";

type Med = { id: number; name: string; price: number; stock: number; barcode: string | null };
type Props = { medicines: Med[]; customers: { id: number; name: string }[]; rate: number; currency: string };

export default function Pos({ medicines, customers, rate, currency }: Props) {
  const router = useRouter();
  const [q, setQ] = useState("");
  const [cart, setCart] = useState<Record<number, number>>({});
  const [customerId, setCustomer] = useState("");
  const [discount, setDiscount] = useState("");
  const [paymentMode, setMode] = useState("cash");
  const [prescription, setNote] = useState("");
  const [scan, setScan] = useState(false);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  const add = (m: Med) => setCart((c) => ({ ...c, [m.id]: Math.min((c[m.id] ?? 0) + 1, m.stock) }));

  useEffect(() => {
    if (!scan) return;
    let scanner: { clear: () => Promise<void> } | undefined;
    let closed = false;
    import("html5-qrcode").then(({ Html5QrcodeScanner }) => {
      if (closed) return;
      const s = new Html5QrcodeScanner("reader", { fps: 10, qrbox: 220 }, false);
      scanner = s;
      s.render((code) => {
        const m = medicines.find((x) => x.barcode === code);
        if (m) add(m);
        setError(m ? "" : `No medicine with barcode ${code}`);
        setScan(false);
      }, () => {});
    });
    return () => { closed = true; scanner?.clear().catch(() => {}); };
  }, [scan, medicines]);

  const lines = medicines.filter((m) => cart[m.id]);
  const subtotal = lines.reduce((s, m) => s + m.price * cart[m.id], 0);
  const taxable = Math.max(subtotal - Number(discount), 0);
  const total = taxable + Math.round(taxable * rate) / 100;

  async function checkout() {
    setBusy(true);
    setError("");
    try {
      const r = await fetch("/api/sales", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({
        customerId: customerId || null, discount: discount || 0, paymentMode, prescription,
        items: lines.map((m) => ({ medicineId: m.id, quantity: cart[m.id] })),
      }) });
      const data = await r.json();
      if (!r.ok) throw new Error(data.error);
      router.push(`/sales/${data.id}`);
      router.refresh();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Failed");
      setBusy(false);
    }
  }

  return (
    <div className="max-w-xl space-y-3">
      <h1 className="text-2xl font-bold">POS</h1>
      <div className="flex gap-2">
        <input className="input" placeholder="Search name or barcode" value={q} onChange={(e) => setQ(e.target.value)} />
        <button className="btn" onClick={() => setScan(!scan)}>{scan ? "Close" : "Scan"}</button>
      </div>
      {scan && <div id="reader" className="bg-white" />}
      {q && medicines.filter((m) => `${m.name} ${m.barcode}`.toLowerCase().includes(q.toLowerCase())).slice(0, 8).map((m) => (
        <button key={m.id} disabled={!m.stock} className="block w-full rounded border bg-white p-2 text-left disabled:opacity-40" onClick={() => { add(m); setQ(""); }}>
          {m.name}, {currency} {m.price} (stock {m.stock})
        </button>
      ))}
      {lines.map((m) => (
        <div key={m.id} className="flex items-center gap-2 rounded bg-white p-2">
          <span className="flex-1">{m.name}</span>
          <input className="input !w-20" type="number" min="1" max={m.stock} value={cart[m.id]} onChange={(e) => setCart({ ...cart, [m.id]: Math.min(Math.max(Math.floor(Number(e.target.value)), 1), m.stock) })} />
          <span>{m.price * cart[m.id]}</span>
          <button className="text-red-600" onClick={() => setCart({ ...cart, [m.id]: 0 })}>✕</button>
        </div>
      ))}
      <select className="input" value={customerId} onChange={(e) => setCustomer(e.target.value)}>
        <option value="">Walk-in customer</option>
        {customers.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
      </select>
      <input className="input" type="number" min="0" placeholder="Discount amount" value={discount} onChange={(e) => setDiscount(e.target.value)} />
      <select className="input" value={paymentMode} onChange={(e) => setMode(e.target.value)}>
        <option value="cash">Cash</option><option value="card">Card</option><option value="wallet">Wallet</option>
      </select>
      <textarea className="input" placeholder="Prescription note (optional)" value={prescription} onChange={(e) => setNote(e.target.value)} />
      <p className="text-xl font-bold">Total: {currency} {total.toFixed(2)} (tax {rate}%)</p>
      {error && <p className="text-red-600">{error}</p>}
      <button className="btn w-full !bg-green-600" disabled={busy || !lines.length} onClick={checkout}>Checkout</button>
    </div>
  );
}
EOF
cat > "$D/sales/page.tsx" <<'EOF'
import Link from "next/link";
import { prisma } from "@/lib/prisma";
import DataTable from "@/components/DataTable";

export default async function Page({ searchParams }: { searchParams: { q?: string } }) {
  const all = await prisma.sale.findMany({ include: { customer: true }, orderBy: { createdAt: "desc" } });
  const q = (searchParams.q ?? "").toLowerCase();
  const rows = all.filter((s) => `${s.id} ${s.customer?.name ?? "walk-in"}`.toLowerCase().includes(q));
  return (
    <div className="space-y-3">
      <h1 className="text-2xl font-bold">Sales</h1>
      <form className="flex gap-2"><input className="input max-w-xs" name="q" placeholder="Bill no or customer" defaultValue={q} /><button className="btn">Search</button></form>
      <Link className="btn inline-block" href="/pos">Add New</Link>
      <DataTable rows={rows} columns={[
        { header: "Bill", cell: (s) => <Link className="text-blue-600" href={`/sales/${s.id}`}>#{s.id}</Link> },
        { header: "Date", cell: (s) => s.createdAt.toLocaleDateString("en-GB") },
        { header: "Customer", cell: (s) => s.customer?.name ?? "Walk-in" },
        { header: "Total", cell: (s) => s.total.toFixed(2) },
        { header: "Status", cell: (s) => (s.returned ? "Returned" : "Paid") },
      ]} />
    </div>
  );
}
EOF
cat > "$D/sales/[id]/page.tsx" <<'EOF'
import { notFound } from "next/navigation";
import { prisma } from "@/lib/prisma";
import { currentUser } from "@/lib/auth";
import { getSettings } from "@/lib/settings";
import Actions from "./Actions";

export default async function Receipt({ params }: { params: { id: string } }) {
  const id = Number(params.id);
  if (!Number.isInteger(id)) notFound();
  const sale = await prisma.sale.findUnique({ where: { id }, include: { customer: true, items: { include: { medicine: true } } } });
  if (!sale) notFound();
  const s = await getSettings();
  const user = await currentUser();
  return (
    <div className="max-w-sm space-y-2 bg-white p-4 text-sm">
      <h1 className="text-center text-lg font-bold">{s.pharmacyName}</h1>
      <p className="text-center">{s.address} {s.phone}</p>
      <p>Bill #{sale.id}, {sale.createdAt.toLocaleDateString("en-GB")}</p>
      <p>Customer: {sale.customer?.name ?? "Walk-in"}</p>
      {sale.items.map((i) => (
        <div key={i.id} className="flex justify-between border-b"><span>{i.medicine.name} x {i.quantity}</span><span>{(i.price * i.quantity).toFixed(2)}</span></div>
      ))}
      <p>Discount: {sale.discount}</p>
      <p>Tax: {sale.tax}</p>
      <p className="text-lg font-bold">Total: {s.currency} {sale.total.toFixed(2)}</p>
      <p>Payment: {sale.paymentMode}</p>
      {sale.prescription && <p>Prescription: {sale.prescription}</p>}
      {sale.returned && <p className="font-bold text-red-600">RETURNED</p>}
      <Actions id={sale.id} canReturn={!sale.returned && user?.role !== "staff"} />
    </div>
  );
}
EOF
cat > "$D/sales/[id]/Actions.tsx" <<'EOF'
"use client";
import { useRouter } from "next/navigation";

export default function Actions({ id, canReturn }: { id: number; canReturn: boolean }) {
  const router = useRouter();
  async function giveBack() {
    if (!confirm("Return this sale and restore stock?")) return;
    const r = await fetch(`/api/sales/${id}/return`, { method: "POST" });
    if (!r.ok) alert((await r.json()).error);
    router.refresh();
  }
  return (
    <div className="no-print flex gap-2">
      <button className="btn" onClick={() => window.print()}>Print / PDF</button>
      {canReturn && <button className="btn !bg-red-600" onClick={giveBack}>Return</button>}
    </div>
  );
}
EOF
cat > "$D/returns/page.tsx" <<'EOF'
import Link from "next/link";
import { prisma } from "@/lib/prisma";
import DataTable from "@/components/DataTable";

export default async function Page() {
  const rows = await prisma.sale.findMany({ where: { returned: true }, orderBy: { createdAt: "desc" } });
  return (
    <div className="space-y-3">
      <h1 className="text-2xl font-bold">Returns</h1>
      <p>To return a sale, open its bill in <Link className="text-blue-600" href="/sales">Sales</Link> and press Return.</p>
      <DataTable rows={rows} columns={[{ header: "Bill", cell: (s) => <Link href={`/sales/${s.id}`}>#{s.id}</Link> }, { header: "Amount", cell: (s) => s.total.toFixed(2) }]} />
    </div>
  );
}
EOF
echo "Batch 4 tayyar. Chalayen: pnpm dev"

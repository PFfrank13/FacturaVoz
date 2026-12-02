"use client";
import { useEffect, useMemo, useRef, useState, useTransition } from "react";
import { createPortal } from "react-dom";
import { useRouter } from "next/navigation";
import { registerLoss, type SavedLoss } from "@/app/erp/actions";
import { lossProblem, lossReasons, registrableReasons } from "@/lib/erp/lots";

/**
 * «+ Registrar merma» (v3.10.1), the same form as the mobile app:
 *   1. Producto (search by name or code, with the stock you have) · 2. Cantidad (never more than the stock)
 *   3. Motivo (Vencido, Roto / Dañado, Robo / Extravío, Consumo interno) · 4. Observación / nota (optional).
 * On save the database lowers the stock and records the date and unit cost; «Merma de este mes» and «Últimas mermas»
 * show it at once (an event, before the live refresh that confirms it).
 */
export type RegisterProduct = { id: string; name: string; stock: number; unit: string; unit_cost: number | null; barcode?: string | null };

const EVENT = "fv:loss";
const fmt = (value: number, currency: string) => new Intl.NumberFormat("es-PE", { style: "currency", currency }).format(value);
const qty = (q: number) => (Number.isInteger(q) ? String(q) : q.toFixed(2));
const unitText = (unit: string, q?: number) => unit === "KGM" ? "kg" : q === 1 ? "unidad" : "u.";
const when = (iso: string) => new Intl.DateTimeFormat("es-PE", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit", timeZone: "America/Lima" }).format(new Date(iso));
const reasonIcon: Record<string, string> = { vencido: "⌛", danado: "💥", robo: "🔍", consumo: "☕", canje: "↩", otro: "✎" };

/** The button next to «En vivo», its modal and the confirmation. */
export function RegisterLossButton({ org, products, currency }: { org: string; products: RegisterProduct[]; currency: string }) {
  const [open, setOpen] = useState(false);
  const [done, setDone] = useState<string | null>(null);
  useEffect(() => { if (!done) return; const t = window.setTimeout(() => setDone(null), 6000); return () => window.clearTimeout(t); }, [done]);
  // Mounted at the workspace root: it keeps the theme's colours (dark mode included) and sits above the top bar.
  const root = typeof document === "undefined" ? null : document.querySelector(".fv-workspace");
  return <>
    <button type="button" className="fv-button" onClick={() => setOpen(true)} aria-haspopup="dialog">+ Registrar merma</button>
    {done && <span className="fv-loss-toast" role="status">{done}</span>}
    {open && root && createPortal(<LossModal org={org} products={products} currency={currency}
      onClose={() => setOpen(false)} onSaved={m => { setOpen(false); setDone(m); }} />, root)}
  </>;
}

function LossModal({ org, products, currency, onClose, onSaved }: {
  org: string; products: RegisterProduct[]; currency: string; onClose: () => void; onSaved: (message: string) => void;
}) {
  const router = useRouter();
  const [query, setQuery] = useState("");
  const [product, setProduct] = useState<RegisterProduct | null>(null);
  const [amount, setAmount] = useState("");
  const [reason, setReason] = useState<(typeof registrableReasons)[number]>("vencido");
  const [note, setNote] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [pending, start] = useTransition();
  const requestId = useRef(crypto.randomUUID()); // the same id on retries: the stock never drops twice
  const dialog = useRef<HTMLDivElement>(null);
  const search = useRef<HTMLInputElement>(null);

  useEffect(() => {
    search.current?.focus();
    const onKey = (e: KeyboardEvent) => { if (e.key === "Escape" && !pending) onClose(); };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose, pending]);

  const found = useMemo(() => {
    const q = query.trim().toLocaleLowerCase("es");
    const list = q ? products.filter(p => p.name.toLocaleLowerCase("es").includes(q) || (p.barcode ?? "").includes(q)) : products;
    return list.slice(0, 8);
  }, [query, products]);
  const q = Number(amount.replace(",", "."));
  const typed = amount.trim() !== "";
  const tooMuch = !!product && typed && Number.isFinite(q) && q > product.stock;
  const lost = product?.unit_cost != null && typed && q > 0 && !tooMuch ? q * product.unit_cost : null;

  function save() {
    if (!product) { setError("Elige el producto."); return; }
    const problem = lossProblem(typed && Number.isFinite(q) ? q : null, reason, note, product.stock);
    if (problem) { setError(problem); return; }
    setError(null);
    const form = new FormData();
    form.set("request_id", requestId.current); form.set("product_id", product.id); form.set("quantity", String(q));
    form.set("reason", reason); form.set("note", note.trim()); form.set("lot_id", "");
    start(async () => {
      const r = await registerLoss(org, form);
      if (!r.ok) { setError(r.message); return; }
      if (r.loss) window.dispatchEvent(new CustomEvent<SavedLoss>(EVENT, { detail: r.loss }));
      router.refresh();
      onSaved(r.message);
    });
  }

  return <div className="fv-sheet-layer fv-modal-layer" onClick={() => { if (!pending) onClose(); }}>
    <div ref={dialog} className="fv-modal" role="dialog" aria-modal="true" aria-labelledby="fv-loss-title" onClick={e => e.stopPropagation()}>
      <header><div><small>Mermas</small><h2 id="fv-loss-title">Registrar merma</h2></div>
        <button type="button" className="fv-icon-button" onClick={onClose} aria-label="Cerrar" disabled={pending}>✕</button></header>
      <form className="fv-form fv-modal-form" onSubmit={e => { e.preventDefault(); save(); }}>
        <div className="fv-field">
          <span className="fv-field-title">1 · Producto</span>
          {product ? <div className="fv-picked">
            <span><strong>{product.name}</strong><small>Stock disponible: {qty(product.stock)} {unitText(product.unit)}{product.unit_cost != null ? ` · costo ${fmt(product.unit_cost, currency)}` : " · sin costo"}</small></span>
            <button type="button" className="fv-link" onClick={() => { setProduct(null); setAmount(""); setTimeout(() => search.current?.focus()); }}>Cambiar</button>
          </div> : <>
            <input ref={search} type="search" value={query} onChange={e => setQuery(e.target.value)} placeholder="Busca por nombre o código de barras" aria-label="Buscar producto"
              onKeyDown={e => { if (e.key === "Enter") { e.preventDefault(); if (found.length >= 1) { setProduct(found[0]); setError(null); } } }} />
            <ul className="fv-pick-list" role="listbox" aria-label="Productos con stock">{found.map(p =>
              <li key={p.id}><button type="button" role="option" aria-selected={false} onClick={() => { setProduct(p); setError(null); }}>
                <span>{p.name}</span><small>Stock: {qty(p.stock)} {unitText(p.unit)}</small></button></li>)}
              {!found.length && <li className="fv-muted">{products.length ? "Ningún producto con stock coincide." : "No hay productos con stock para dar de baja."}</li>}
            </ul>
          </>}
        </div>
        <label>2 · Cantidad
          <input type="number" inputMode="decimal" min="0.01" step="0.01" max={product?.stock} value={amount} required disabled={!product}
            onChange={e => { setAmount(e.target.value); setError(null); }} aria-invalid={tooMuch} placeholder={product ? `Máximo ${qty(product.stock)}` : "Primero elige el producto"} />
          {tooMuch && <small className="fv-field-error">No puede ser mayor al stock disponible ({qty(product!.stock)}).</small>}
        </label>
        <label>3 · Motivo
          <select value={reason} onChange={e => setReason(e.target.value as (typeof registrableReasons)[number])}>
            {registrableReasons.map(k => <option key={k} value={k}>{lossReasons[k]}</option>)}
          </select>
        </label>
        <label>4 · Observación / nota <span className="fv-muted">(opcional)</span>
          <textarea rows={2} maxLength={200} value={note} onChange={e => setNote(e.target.value)} placeholder={reason === "robo" ? "Qué faltó y cuándo lo notaste" : "Detalles, si quieres"} />
        </label>
        {product && typed && q > 0 && !tooMuch && <p className="fv-loss-impact">Se descontarán {qty(q)} {unitText(product.unit, q)} del stock (quedan {qty(Math.round((product.stock - q) * 100) / 100)}).
          {lost != null ? ` Pérdida: ${fmt(lost, currency)}.` : " Este producto no tiene costo: pon su costo de compra para saber cuánto pierdes."}</p>}
        {error && <p className="fv-error" role="alert">{error}</p>}
        <div className="fv-actions-row">
          <button type="button" className="fv-button secondary" onClick={onClose} disabled={pending}>Cancelar</button>
          <button className="fv-button" disabled={pending || !product || !typed || tooMuch}>{pending ? "Guardando…" : "Registrar merma"}</button>
        </div>
      </form>
    </div>
  </div>;
}

type Row = { id: string; product_name: string; quantity: number; reason: string; unit_cost: number | null; created_at: string; note: string | null; user_name?: string | null };

/** Server rows plus the ones saved here a moment ago (until the refresh brings them). */
function useLiveRows(rows: Row[]) {
  const [extra, setExtra] = useState<Row[]>([]);
  useEffect(() => {
    const on = (e: Event) => { const l = (e as CustomEvent<SavedLoss>).detail; setExtra(x => [{ ...l, user_name: null }, ...x]); };
    window.addEventListener(EVENT, on);
    return () => window.removeEventListener(EVENT, on);
  }, []);
  const known = new Set(rows.map(r => r.id));
  const fresh = extra.filter(r => !known.has(r.id));
  return { fresh, all: [...fresh, ...rows] };
}

const value = (r: Row) => r.unit_cost == null ? 0 : Math.round(r.quantity * r.unit_cost * 100) / 100;

/** «Merma de este mes»: total lost this month in soles; adds a new entry the moment it is saved. */
export function MonthLossCard({ total, count, caption, tone, currency, recent }: { total: number; count: number; caption: string; tone: string; currency: string; recent: Row[] }) {
  const { fresh } = useLiveRows(recent);
  const now = Math.round((total + fresh.reduce((a, r) => a + value(r), 0)) * 100) / 100;
  return <div style={{ "--tone": tone } as React.CSSProperties} className={fresh.length ? "is-live" : undefined} aria-live="polite">
    <span>Merma de este mes</span><strong>{fmt(now, currency)}</strong><small>{fresh.length ? `${count + fresh.length} mermas · recién registrada` : caption}</small>
  </div>;
}

/** «Últimas mermas»: the visible history right below; the new one appears at the top at once. */
export function RecentLosses({ rows, currency, historyHref }: { rows: Row[]; currency: string; historyHref: string }) {
  const { all, fresh } = useLiveRows(rows);
  const ids = new Set(fresh.map(r => r.id));
  return <section className="fv-create fv-cash-card fv-recent-losses">
    <header className="fv-report-head"><h3>Últimas mermas</h3><a className="fv-link" href={historyHref}>Ver todo el historial</a></header>
    {!all.length ? <p className="fv-muted">Aún no hay mermas registradas este mes. Usa «+ Registrar merma» arriba a la derecha.</p>
      : <ul className="fv-lines fv-ledger">{all.slice(0, 10).map(r => <li key={r.id} className={ids.has(r.id) ? "is-new" : undefined}>
        <span><b className="is-out">{reasonIcon[r.reason]} {lossReasons[r.reason as keyof typeof lossReasons] ?? r.reason}</b> {r.product_name}{r.note ? ` · ${r.note}` : ""}{r.user_name ? ` · ${r.user_name}` : ""}<br /><small className="fv-muted">{when(r.created_at)}</small></span>
        <span>−{qty(r.quantity)}{r.unit_cost != null ? ` · ${fmt(value(r), currency)}` : " · sin costo"}</span>
      </li>)}</ul>}
  </section>;
}

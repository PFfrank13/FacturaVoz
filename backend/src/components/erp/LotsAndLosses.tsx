"use client";
import { useActionState, useEffect, useRef, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { addLot, getProductLots, recordLoss, removeLot, type FormResult } from "@/app/erp/actions";
import { activeLots, expiryBucket, lossExplainer, lossReasonHints, lossReasons, suggestedPrice, summarizeLosses, summarizeLots, type LossRow, type LotStatus } from "@/lib/erp/lots";

const empty: FormResult = { ok: false, message: "" };
const fmt = (value: number, currency: string) => new Intl.NumberFormat("es-PE", { style: "currency", currency }).format(value);
const qty = (q: number) => (Number.isInteger(q) ? String(q) : q.toFixed(2));
const dateText = (d: string) => new Intl.DateTimeFormat("es-PE", { day: "numeric", month: "short", year: "numeric", timeZone: "UTC" }).format(new Date(`${d}T12:00:00Z`));
const daysText = (d: number) => d < 0 ? (d === -1 ? "venció ayer" : `venció hace ${-d} días`) : d === 0 ? "vence hoy" : d === 1 ? "vence mañana" : `vence en ${d} días`;
const newId = () => crypto.randomUUID();

/** Runs once per successful result: refresh the server data, then the caller's reset. */
function useDone(state: FormResult, then?: () => void) {
  const router = useRouter();
  const done = useRef(state);
  const after = useRef(then);
  after.current = then;
  useEffect(() => {
    if (state === done.current || !state.ok) return;
    done.current = state;
    router.refresh();
    after.current?.();
  }, [state, router]);
}

/** A product that can be written off: it tracks stock and has units on the shelf. */
export type LossProduct = { id: string; name: string; stock: number; unit: string; unit_cost: number | null };

const reasonIcon: Record<string, string> = { vencido: "⌛", danado: "💥", robo: "🔍", consumo: "☕", canje: "↩", otro: "✎" };

/**
 * Shrinkage and expiry home (v3.10, same layout as the app): what shrinkage is and how much was lost this month, one
 * button to write off ANY product (before, only lots with an expiry date could), then what expires soon.
 */
export function ExpiryOverview({ org, lots, losses, currency, salesTotal, canEdit, products = [] }: {
  org: string; lots: LotStatus[]; losses: LossRow[]; currency: string; salesTotal: number | null; canEdit: boolean; products?: LossProduct[];
}) {
  const sum = summarizeLots(lots);
  const lossSum = summarizeLosses(losses, salesTotal);
  return <section className="fv-expiry" aria-labelledby="fv-expiry-title">
    <div className="fv-expiry-head">
      <h2 id="fv-expiry-title">{lossSum.total > 0 ? `Este mes perdiste ${fmt(lossSum.total, currency)}` : losses.length ? "Mermas sin costo registrado" : "Sin mermas este mes"}</h2>
      <p className="fv-muted">{lossExplainer}</p>
    </div>
    <div className="fv-kpis">
      <div style={{ "--tone": "#a98bff" } as React.CSSProperties}><span>Merma de este mes</span><strong>{fmt(lossSum.total, currency)}</strong><small>{lossSum.share !== null ? `${lossSum.share} % de lo vendido` : losses.length ? `${losses.length} registros` : "nada registrado"}</small></div>
      <div style={{ "--tone": "#ff6b6b" } as React.CSSProperties}><span>Vencidos con stock</span><strong>{sum.vencido.count ? `${sum.vencido.count} ${sum.vencido.count === 1 ? "lote" : "lotes"}` : "Ninguno"}</strong><small>{sum.vencido.count ? `${fmt(sum.vencido.value, currency)} por retirar` : "nada que retirar del anaquel"}</small></div>
      <div style={{ "--tone": "#ffb35c" } as React.CSSProperties}><span>Vencen esta semana</span><strong>{sum.semana.count ? `${qty(sum.semana.units)} u.` : "Nada"}</strong><small>{sum.semana.count ? `${fmt(sum.semana.value, currency)} en riesgo: ponlos adelante` : "sin urgencias en 7 días"}</small></div>
      <div style={{ "--tone": "#6fb7ff" } as React.CSSProperties}><span>Vencen este mes</span><strong>{sum.mes.count ? `${qty(sum.mes.units)} u.` : "Nada"}</strong><small>{sum.mes.count ? fmt(sum.mes.value, currency) : "próximos 30 días tranquilos"}</small></div>
    </div>

    {canEdit && products.length > 0 && <RegisterLoss org={org} products={products} currency={currency} />}

    <h3 className="fv-section-title">Por vencer</h3>
    <p className="fv-caption">Véndelos primero o retíralos a tiempo. Se calcula con tus compras: se asume que vendes primero lo que vence antes.</p>
    <ExpiryList org={org} lots={lots} currency={currency} canEdit={canEdit} />

    {losses.length > 0 && <>
      <h3 className="fv-section-title">¿En qué se fue la plata este mes?</h3>
      <ul className="fv-shares">{lossSum.reasons.map(r => <li key={r.reason} style={{ "--share": `${lossSum.total ? Math.round((r.value / lossSum.total) * 100) : 0}%` } as React.CSSProperties}>
        <span>{reasonIcon[r.reason]} {r.label} · {r.count}</span><span>{fmt(r.value, currency)}</span><i aria-hidden="true" />
      </li>)}</ul>
      {lossSum.uncosted > 0 && <p className="fv-caption">{lossSum.uncosted} sin costo: pon el costo de compra en la ficha del producto para saber cuánto pierdes.</p>}
      <details className="fv-losses">
        <summary>Ver las {losses.length} mermas del mes</summary>
        <ul className="fv-lines fv-ledger">{losses.slice(0, 50).map(r => <li key={r.id}>
          <span><b className="is-out">{lossReasons[r.reason]}</b> {r.product_name}{r.note ? ` · ${r.note}` : ""}{r.user_name ? ` · ${r.user_name}` : ""}</span>
          <span>−{qty(r.quantity)}{r.unit_cost != null ? ` · ${fmt(r.quantity * Number(r.unit_cost), currency)}` : ""}</span>
        </li>)}</ul>
      </details>
    </>}
  </section>;
}


/** «Registrar una merma» (v3.10): any product with stock, in three steps — which product, why, how many. */
export function RegisterLoss({ org, products, currency }: { org: string; products: LossProduct[]; currency: string }) {
  const [picking, setPicking] = useState(false);
  const [query, setQuery] = useState("");
  const [chosen, setChosen] = useState<LossProduct | null>(null);
  const found = query.trim() ? products.filter(p => p.name.toLocaleLowerCase("es").includes(query.trim().toLocaleLowerCase("es"))).slice(0, 12) : products.slice(0, 12);
  return <div className="fv-loss-start">
      {!picking && !chosen && <button className="fv-button" onClick={() => setPicking(true)}>− Registrar una merma</button>}
      {picking && !chosen && <div className="fv-create">
        <h3>¿Qué producto se perdió?</h3>
        <label className="fv-search"><span>Buscar producto</span><input type="search" autoFocus value={query} onChange={e => setQuery(e.target.value)} placeholder="Nombre del producto…" /></label>
        <ul className="fv-lines">{found.map(p => <li key={p.id}><button type="button" className="fv-link" onClick={() => { setChosen(p); setPicking(false); }}>{p.name}</button><span>Stock {qty(p.stock)}</span></li>)}</ul>
        {!found.length && <p className="fv-muted">Ningún producto con stock coincide.</p>}
        <button type="button" className="fv-button secondary" onClick={() => { setPicking(false); setQuery(""); }}>Cancelar</button>
      </div>}
      {chosen && <div className="fv-create">
        <header className="fv-report-head"><h3>Registrar merma · {chosen.name}</h3><button type="button" className="fv-icon-button" aria-label="Cerrar" onClick={() => setChosen(null)}>✕</button></header>
        <LossForm org={org} productId={chosen.id} stock={chosen.stock} lots={[]} unitCost={chosen.unit_cost} unit={chosen.unit} currency={currency} onDone={() => { setChosen(null); setQuery(""); }} />
      </div>}
    </div>;
}

/** What expires in the next 30 days, most urgent first, with the suggested markdown and «sacar del stock». */
export function ExpiryList({ org, lots, currency, canEdit }: { org: string; lots: LotStatus[]; currency: string; canEdit: boolean }) {
  const urgent = activeLots(lots).filter(l => l.days_left <= 30).slice(0, 60);
  const [writing, setWriting] = useState<string | null>(null);
  return <>
    {urgent.length ? <ul className="fv-lots">{urgent.map(l => {
      const bucket = expiryBucket(l.days_left);
      const offer = suggestedPrice(l.unit_price == null ? null : Number(l.unit_price), l.unit_cost == null ? null : Number(l.unit_cost), l.days_left);
      return <li key={l.lot_id} className={`is-${bucket}`}>
        <div>
          <strong>{l.product_name}</strong>
          <span>{qty(l.remaining)} {l.unit === "KGM" ? "kg" : "u."} · {daysText(l.days_left)} ({dateText(l.expires_on)}){l.lot_code ? ` · lote ${l.lot_code}` : ""}</span>
          {offer !== null && <span className="fv-offer">Rebájalo a {fmt(offer, currency)} para venderlo antes de que venza.</span>}
        </div>
        {canEdit && <button className={`fv-button ${bucket === "vencido" ? "" : "secondary"}`} onClick={() => setWriting(writing === l.lot_id ? null : l.lot_id)} aria-expanded={writing === l.lot_id}>
          {bucket === "vencido" ? "Sacar del stock (vencido)" : "Registrar merma"}
        </button>}
        {writing === l.lot_id && <LossForm org={org} productId={l.product_id} stock={null} lots={[l]} unitCost={l.unit_cost == null ? null : Number(l.unit_cost)} unit={l.unit} currency={currency} defaults={{ reason: bucket === "vencido" ? "vencido" : "danado", quantity: l.remaining, lot: l.lot_id }} onDone={() => setWriting(null)} />}
      </li>;
    })}</ul> : <p className="fv-muted">{lots.length ? "Nada vence en los próximos 30 días." : "Aún no hay fechas de vencimiento. Anótalas al registrar una compra o en la ficha de cada producto."}</p>}
  </>;
}

/**
 * Shrinkage form (same steps as the app): why it can no longer be sold (big tiles with an explanation), how many,
 * and what is lost before saving. The database lowers stock in the same step.
 */
export function LossForm({ org, productId, stock, lots, defaults, onDone, unitCost = null, unit = "NIU", currency = "PEN" }: {
  org: string; productId: string; stock: number | null; lots: LotStatus[];
  defaults?: { reason?: string; quantity?: number; lot?: string }; onDone?: () => void; unitCost?: number | null; unit?: string; currency?: string;
}) {
  const [requestId, setRequestId] = useState(newId);
  const [reason, setReason] = useState(defaults?.reason ?? "vencido");
  const [amount, setAmount] = useState(defaults?.quantity != null ? String(defaults.quantity) : "");
  const [state, action, pending] = useActionState(recordLoss.bind(null, org, stock ?? defaults?.quantity ?? null), empty);
  const form = useRef<HTMLFormElement>(null);
  useDone(state, () => { form.current?.reset(); setAmount(""); setRequestId(newId()); onDone?.(); });
  const q = Number(amount.replace(",", "."));
  const valid = amount.trim() !== "" && Number.isFinite(q) && q > 0;
  const u = unit === "KGM" ? "kg" : q === 1 ? "unidad" : "unidades";
  return <form ref={form} action={action} className="fv-loss-form">
    <input type="hidden" name="request_id" value={requestId} />
    <input type="hidden" name="product_id" value={productId} />
    <input type="hidden" name="reason" value={reason} />
    <fieldset className="fv-reasons"><legend>¿Por qué ya no se puede vender?</legend>
      {(Object.keys(lossReasons) as (keyof typeof lossReasons)[]).map(k => <button type="button" key={k} className="fv-reason" aria-pressed={reason === k} onClick={() => setReason(k)}>
        <b aria-hidden="true">{reasonIcon[k]}</b><strong>{lossReasons[k]}</strong><small>{lossReasonHints[k]}</small>
      </button>)}
    </fieldset>
    <div className="fv-two">
      <label><span>¿Cuántos? ({unit === "KGM" ? "kg" : "unidades"})</span><input name="quantity" inputMode="decimal" required autoComplete="off" value={amount} onChange={e => setAmount(e.target.value)} placeholder="0" /></label>
      {lots.length > 0 && <label><span>¿De qué lote?</span><select name="lot_id" defaultValue={defaults?.lot ?? ""}>
        <option value="">No sé / sin lote</option>
        {lots.map(l => <option key={l.lot_id} value={l.lot_id}>{dateText(l.expires_on)}{l.lot_code ? ` · ${l.lot_code}` : ""}</option>)}
      </select></label>}
    </div>
    <label><span>{reason === "otro" ? "¿Qué pasó? (obligatorio)" : "Nota (opcional)"}</span><input name="note" maxLength={200} required={reason === "otro"} placeholder={reason === "robo" ? "Qué faltó y cuándo lo notaste" : "Opcional"} /></label>
    {valid && <p className="fv-loss-impact">Se descontarán {qty(q)} {u} del stock{stock != null && lots.length === 0 ? ` (te quedan ${qty(Math.max(0, Math.round((stock - q) * 100) / 100))})` : ""}.{unitCost != null ? ` Pierdes aprox. ${fmt(q * unitCost, currency)}.` : ""}</p>}
    <button className="fv-button" disabled={pending}>{pending ? "Guardando…" : "Registrar merma"}</button>
    {state.message && <p className={state.ok ? "fv-ok" : "fv-error"} role={state.ok ? "status" : "alert"}>{state.message}</p>}
  </form>;
}

/** The product sheet's expiry dates: what is left of each lot, add one, remove one, and record shrinkage. */
export function ProductLots({ org, productId, unit, stock, canEdit }: { org: string; productId: string; unit: string; stock: number; canEdit: boolean }) {
  const [data, setData] = useState<Awaited<ReturnType<typeof getProductLots>> | null>(null);
  const [version, setVersion] = useState(0);
  const [removing, startRemove] = useTransition();
  const [message, setMessage] = useState("");
  useEffect(() => {
    let alive = true;
    getProductLots(org, productId).then(d => { if (alive) setData(d); });
    return () => { alive = false; };
  }, [org, productId, version]);
  const [state, action, pending] = useActionState(addLot.bind(null, org, productId), empty);
  const form = useRef<HTMLFormElement>(null);
  useDone(state, () => { form.current?.reset(); setVersion(v => v + 1); });
  const lots = data?.ok ? data.lots : [];
  const shown = lots.filter(l => l.remaining > 0 || l.days_left >= -30);
  const u = unit === "KGM" ? "kg" : "u.";
  return <section className="fv-client-block">
    <h3>Vencimientos</h3>
    {!data ? <div className="fv-skeleton" aria-label="Cargando vencimientos"><i /></div>
      : !data.ok ? <p role="alert" className="fv-error">{data.message}</p>
      : !shown.length ? <p className="fv-muted">Sin fechas de vencimiento. Anótalas al recibir la compra o aquí abajo.</p>
      : <ul className="fv-lines fv-ledger">{shown.map(l => <li key={l.lot_id} className={`is-${expiryBucket(l.days_left)}`}>
        <span><b className={l.days_left < 0 ? "is-out" : l.days_left <= 7 ? "is-warn" : "is-in"}>{dateText(l.expires_on)}</b> {daysText(l.days_left)}{l.lot_code ? ` · ${l.lot_code}` : ""}</span>
        <span>quedan {qty(l.remaining)} de {qty(l.quantity)} {u}
          {canEdit && <button className="fv-link" disabled={removing} onClick={() => startRemove(async () => { const r = await removeLot(org, l.lot_id); setMessage(r.message); if (r.ok) setVersion(v => v + 1); })} aria-label={`Quitar el lote que vence el ${dateText(l.expires_on)}`}>Quitar</button>}
        </span>
      </li>)}</ul>}
    {message && <p className="fv-caption" role="status">{message}</p>}
    {canEdit && <form ref={form} action={action} className="fv-fiado-form">
      <label><span>Vence el</span><input type="date" name="expires_on" required /></label>
      <label><span>Cantidad ({u})</span><input name="quantity" inputMode="decimal" required autoComplete="off" placeholder="0" /></label>
      <label className="fv-grow"><span>Lote</span><input name="lot_code" maxLength={40} placeholder="Opcional" /></label>
      <button className="fv-button secondary" disabled={pending}>{pending ? "Guardando…" : "Añadir fecha"}</button>
      {state.message && <p className={state.ok ? "fv-ok" : "fv-error"} role={state.ok ? "status" : "alert"}>{state.message}</p>}
    </form>}
    {canEdit && stock > 0 && <>
      <h3>Registrar merma</h3>
      <LossForm org={org} productId={productId} stock={stock} lots={lots.filter(l => l.remaining > 0)} onDone={() => setVersion(v => v + 1)} />
    </>}
  </section>;
}

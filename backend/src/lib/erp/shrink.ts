/**
 * Mermas completas (v3.10): resumen, análisis, plan anti-mermas y control. Pure, no I/O.
 * Same rules, thresholds and texts as the mobile app (app/lib/logic/shrink.dart); both are tested with the same cases.
 *
 * Plans (the Hub decides with the keys it already sends):
 *   · Básico (stock): registrar, resumen del mes, historial, por vencer.
 *   · Pro (copiloto): + análisis de 6 meses y por categoría, y el Plan anti-mermas (qué hacer, por producto y en soles).
 *   · Empresa (antifraude): + control por persona y horario, y mermas para revisar.
 */
import { lossReasons, type LossReason, type LotStatus } from "./lots";

export type ShrinkRow = {
  id: string; product_id: string; product_name: string; category: string | null; quantity: number; reason: LossReason;
  unit_cost: number | null; created_at: string; user_id: string | null; user_name: string | null; note: string | null;
};

const round2 = (n: number) => Math.round(n * 100) / 100;
const LIMA_MS = 5 * 3600 * 1000;
/** Value lost: quantity × cost (0 when the product had no cost). */
export const lossValue = (r: Pick<ShrinkRow, "quantity" | "unit_cost">) => r.unit_cost == null ? 0 : round2(r.quantity * r.unit_cost);
/** 'YYYY-MM' of a timestamp in Lima (UTC−5). */
export const limaMonth = (iso: string) => new Date(Date.parse(iso) - LIMA_MS).toISOString().slice(0, 7);
/** Hour 0–23 in Lima. */
export const limaHour = (iso: string) => new Date(Date.parse(iso) - LIMA_MS).getUTCHours();
/** Day of week in Lima, 0 = lunes … 6 = domingo. */
export const limaWeekday = (iso: string) => (new Date(Date.parse(iso) - LIMA_MS).getUTCDay() + 6) % 7;
const monthNames = ["ene.", "feb.", "mar.", "abr.", "may.", "jun.", "jul.", "ago.", "set.", "oct.", "nov.", "dic."];
export const monthLabel = (ym: string) => `${monthNames[Number(ym.slice(5, 7)) - 1]} ${ym.slice(2, 4)}`;
/** The last [n] months up to the current one (oldest first), in Lima. */
export function lastMonths(nowIso: string, n: number): string[] {
  const [y, m] = limaMonth(nowIso).split("-").map(Number);
  const out: string[] = [];
  for (let i = n - 1; i >= 0; i--) {
    const d = new Date(Date.UTC(y, m - 1 - i, 1));
    out.push(d.toISOString().slice(0, 7));
  }
  return out;
}

/**
 * How healthy shrinkage is, as a share of sales. A well-run shop loses under 1 %; 1–2 % needs attention; over 2 %
 * is money that is clearly leaking. Null when sales are unknown.
 */
export const levelText = { ok: "Bien controlada", atencion: "Atención: está subiendo", alto: "Alta: estás perdiendo plata" } as const;
export type ShrinkLevel = keyof typeof levelText;
export const shrinkLevel = (sharePct: number | null): ShrinkLevel | null => sharePct == null ? null : sharePct < 1 ? "ok" : sharePct < 2 ? "atencion" : "alto";

/** Everything the «Resumen» shows. Sales are the month's sales (null when the person cannot see them). */
export function shrinkOverview(rows: ShrinkRow[], nowIso: string, sales: { thisMonth: number | null; lastMonth: number | null }) {
  const [prevMonth, month] = lastMonths(nowIso, 2);
  const cur = rows.filter(r => limaMonth(r.created_at) === month);
  const prev = rows.filter(r => limaMonth(r.created_at) === prevMonth);
  const total = round2(cur.reduce((a, r) => a + lossValue(r), 0));
  const lastTotal = round2(prev.reduce((a, r) => a + lossValue(r), 0));
  const share = sales.thisMonth && sales.thisMonth > 0 ? Math.round((total / sales.thisMonth) * 1000) / 10 : null;
  const lastShare = sales.lastMonth && sales.lastMonth > 0 ? Math.round((lastTotal / sales.lastMonth) * 1000) / 10 : null;
  const change = lastTotal > 0 ? Math.round(((total - lastTotal) / lastTotal) * 100) : null;
  const group = <K extends string>(list: ShrinkRow[], key: (r: ShrinkRow) => K, name: (r: ShrinkRow) => string) => {
    const m = new Map<K, { key: K; name: string; value: number; quantity: number; count: number }>();
    for (const r of list) {
      const k = key(r);
      const g = m.get(k) ?? { key: k, name: name(r), value: 0, quantity: 0, count: 0 };
      g.value = round2(g.value + lossValue(r)); g.quantity = round2(g.quantity + r.quantity); g.count++;
      m.set(k, g);
    }
    return [...m.values()].sort((a, b) => b.value - a.value || b.quantity - a.quantity || a.name.localeCompare(b.name, "es"));
  };
  const byReason = group(cur, r => r.reason, r => lossReasons[r.reason] ?? r.reason);
  const topProducts = group(cur, r => r.product_id, r => r.product_name).slice(0, 5);
  const byCategory = group(cur, r => (r.category ?? "").trim().toLocaleLowerCase("es") || "~", r => (r.category ?? "").trim() || "Sin categoría");
  const trend = lastMonths(nowIso, 6).map(ym => {
    const list = rows.filter(r => limaMonth(r.created_at) === ym);
    return { month: ym, label: monthLabel(ym), total: round2(list.reduce((a, r) => a + lossValue(r), 0)), count: list.length };
  });
  return { month, total, count: cur.length, uncosted: cur.filter(r => r.unit_cost == null).length, lastTotal, lastCount: prev.length,
    change, share, lastShare, level: shrinkLevel(share), byReason, topProducts, byCategory, trend };
}

/** Products that spoil: their expiry dates matter (by category or name). Same patterns as the app. */
export const perishablePattern = /\b(lacteos?|leches?|yogurt?|quesos?|mantequilla|panaderia|pan|panes|keke|tortas?|embutidos?|jamon(ada)?|hot ?dog|salchichas?|huevos?|pollos?|carnes?|pescados?|frutas?|verduras?|refrigerados?|helados?)\b/;
const plain = (s: string) => s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
export const isPerishable = (name: string, category: string | null) => perishablePattern.test(plain(`${category ?? ""} ${name}`));

export type PlanProduct = { id: string; name: string; category: string | null; stock: number | null; unit_cost: number | null };
export type PlanAction = {
  id: string; kind: "vencido" | "vence" | "sobrecompra" | "faltantes" | "danados" | "consumo" | "sincosto" | "sinfechas" | "parado";
  priority: 1 | 2 | 3; title: string; detail: string; impact: number; product_id?: string;
};

/**
 * The anti-shrinkage plan: concrete things to do this week, most urgent and most expensive first.
 * [losses] = the last 90 days; [perDay] = units sold per day in the last 30 days; [withLots] = products with expiry dates.
 */
export function antiShrinkPlan(input: {
  losses: ShrinkRow[]; lots: LotStatus[]; perDay: Map<string, number>; products: PlanProduct[]; withLots: Set<string>;
}): PlanAction[] {
  const out: PlanAction[] = [];
  const money = (v: number) => `S/ ${v.toFixed(2)}`;
  // 1) What already expired and what expires this week (money is still on the shelf).
  for (const l of input.lots) {
    const left = Number(l.remaining), days = Number(l.days_left);
    if (!(left > 0) || days > 7) continue;
    const cost = round2(left * Number(l.unit_cost ?? l.unit_price ?? 0));
    if (days < 0) out.push({ id: `vencido-${l.lot_id}`, kind: "vencido", priority: 1, product_id: l.product_id, impact: cost,
      title: `Retira hoy ${left} de ${l.product_name}`, detail: "Ya venció: sácalo del anaquel y regístralo como merma «Vencido» para que tu stock cuadre." });
    else {
      const price = l.unit_price == null ? null : Number(l.unit_price);
      const off = days <= 3 ? 0.3 : 0.15;
      const floor = l.unit_cost != null && Number(l.unit_cost) > 0 ? Number(l.unit_cost) * 1.02 : 0;
      const offer = price != null && price > 0 ? Math.round(Math.max(price * (1 - off), floor) * 10) / 10 : null;
      out.push({ id: `vence-${l.lot_id}`, kind: "vence", priority: days <= 3 ? 1 : 2, product_id: l.product_id, impact: cost,
        title: `${l.product_name}: vence ${days === 0 ? "hoy" : days === 1 ? "mañana" : `en ${days} días`} (${left} u.)`,
        detail: `${offer != null && offer < price! ? `Rebájalo a ${money(offer)} y ` : ""}ponlo adelante, a la vista: lo que vence primero se vende primero.` });
    }
  }
  // Per product over 90 days.
  type P = { name: string; value: number; byReason: Map<LossReason, { count: number; quantity: number; value: number }> };
  const per = new Map<string, P>();
  for (const r of input.losses) {
    const p = per.get(r.product_id) ?? { name: r.product_name, value: 0, byReason: new Map() };
    const g = p.byReason.get(r.reason) ?? { count: 0, quantity: 0, value: 0 };
    g.count++; g.quantity = round2(g.quantity + r.quantity); g.value = round2(g.value + lossValue(r));
    p.byReason.set(r.reason, g); p.value = round2(p.value + lossValue(r));
    per.set(r.product_id, p);
  }
  for (const [id, p] of per) {
    // 2) Buying more than you sell: it keeps expiring.
    const exp = p.byReason.get("vencido");
    if (exp) {
      const v = input.perDay.get(id) ?? 0;
      const week = Math.ceil(v * 7);
      out.push({ id: `sobrecompra-${id}`, kind: "sobrecompra", priority: exp.value >= 30 || exp.count >= 3 ? 1 : 2, product_id: id, impact: exp.value,
        title: `${p.name}: se te vence porque compras de más`,
        detail: v > 0 ? `Vendes unas ${week} por semana. Compra como máximo ${week} a la vez y pide más seguido, en vez de mucho de golpe.`
          : "Casi no se vende: no vuelvas a comprar hasta terminar lo que tienes, o deja de traerlo." });
    }
    // 3) Repeated missing units (theft or uncounted sales).
    const gone = p.byReason.get("robo");
    if (gone && gone.count >= 2) out.push({ id: `faltantes-${id}`, kind: "faltantes", priority: gone.count >= 3 ? 1 : 2, product_id: id, impact: gone.value,
      title: `${p.name}: faltó ${gone.count} veces`,
      detail: "Cuéntalo todos los días al cerrar y guárdalo a la vista de la caja o detrás del mostrador. Si falta otra vez, revisa quién estaba de turno." });
    // 4) Repeated damage.
    const broken = p.byReason.get("danado");
    if (broken && broken.count >= 2) out.push({ id: `danados-${id}`, kind: "danados", priority: 2, product_id: id, impact: broken.value,
      title: `${p.name}: se dañó ${broken.count} veces`,
      detail: "Revísalo al recibirlo y si llega dañado devuélvelo al proveedor en ese momento. Cambia dónde lo guardas (lejos del paso, del sol o de la humedad)." });
  }
  // 5) Internal use eating the margin.
  const total = input.losses.reduce((a, r) => a + lossValue(r), 0);
  const use = input.losses.filter(r => r.reason === "consumo").reduce((a, r) => a + lossValue(r), 0);
  if (use > 0 && total > 0 && use / total >= 0.2) out.push({ id: "consumo", kind: "consumo", priority: 3, impact: round2(use),
    title: `El consumo del negocio es el ${Math.round((use / total) * 100)} % de tus mermas`,
    detail: "Fija un tope al mes para lo que se consume en el negocio y anótalo siempre: lo que no se anota parece robo." });
  // 6) Losses without cost: you cannot measure them.
  const noCost = new Set(input.losses.filter(r => r.unit_cost == null).map(r => r.product_id));
  if (noCost.size) out.push({ id: "sincosto", kind: "sincosto", priority: 3, impact: 0,
    title: `${noCost.size} ${noCost.size === 1 ? "producto con mermas no tiene" : "productos con mermas no tienen"} costo`,
    detail: "Pon el costo de compra en su ficha: así sabes cuánta plata pierdes de verdad." });
  // 7) Perishables without expiry dates: nobody will warn you.
  const blind = input.products.filter(p => (p.stock ?? 0) > 0 && !input.withLots.has(p.id) && isPerishable(p.name, p.category));
  if (blind.length) out.push({ id: "sinfechas", kind: "sinfechas", priority: 2, impact: round2(blind.reduce((a, p) => a + (p.stock ?? 0) * (p.unit_cost ?? 0), 0)),
    title: `${blind.length} ${blind.length === 1 ? "producto perecible no tiene" : "productos perecibles no tienen"} fecha de vencimiento`,
    detail: `Anota la fecha al recibirlos (${blind.slice(0, 3).map(p => p.name).join(", ")}${blind.length > 3 ? "…" : ""}) y te avisamos antes de que se venzan.` });
  // 8) Stock that does not move: tomorrow's shrinkage.
  const idle = input.products
    .filter(p => (p.stock ?? 0) > 0 && (input.perDay.get(p.id) ?? 0) === 0 && (p.unit_cost ?? 0) > 0)
    .map(p => ({ p, value: round2((p.stock ?? 0) * (p.unit_cost ?? 0)) }))
    .filter(x => x.value >= 20).sort((a, b) => b.value - a.value).slice(0, 5);
  for (const { p, value } of idle) out.push({ id: `parado-${p.id}`, kind: "parado", priority: 3, product_id: p.id, impact: value,
    title: `${p.name}: no se vende hace 30 días (${money(value)} parados)`,
    detail: "Ponlo en oferta o en un lugar más visible, y no compres más hasta que rote." });
  return out.sort((a, b) => a.priority - b.priority || b.impact - a.impact).slice(0, 15);
}

/** Owner's daily routine against shrinkage (same list as the app). */
export const shrinkRoutine = [
  { when: "Al abrir", what: "Pon adelante lo que vence primero y revisa lo que vence esta semana." },
  { when: "Al recibir mercadería", what: "Cuenta, revisa fechas y estado. Lo dañado o por vencer se devuelve en ese momento." },
  { when: "Durante el día", what: "Todo lo que se rompe, se consume o falta se anota aquí en el momento, con su motivo." },
  { when: "Al cerrar", what: "Cuenta los productos que más faltan (los del plan) y cuadra la caja." },
  { when: "Cada semana", what: "Revisa este plan y compra según lo que vendes, no a ojo." },
] as const;

/** Control (Empresa): shrinkage by person, by hour, and entries worth a second look. */
export function shrinkControl(rows: ShrinkRow[]) {
  const people = new Map<string, { user_id: string; name: string; count: number; total: number; robo: number }>();
  for (const r of rows) {
    const k = r.user_id ?? "?";
    const p = people.get(k) ?? { user_id: k, name: r.user_name || "Sin nombre", count: 0, total: 0, robo: 0 };
    p.count++; p.total = round2(p.total + lossValue(r)); if (r.reason === "robo") p.robo++;
    people.set(k, p);
  }
  const values = rows.map(lossValue).filter(v => v > 0);
  const avg = values.length ? values.reduce((a, v) => a + v, 0) / values.length : 0;
  const big = Math.max(50, round2(avg * 3));
  const flagged = rows.map(r => {
    const why: string[] = [];
    if (lossValue(r) >= big) why.push(`Monto alto (${lossValue(r).toFixed(2)})`);
    const h = limaHour(r.created_at);
    if (h >= 22 || h < 6) why.push("Fuera de horario");
    if (r.reason === "otro" && (r.note ?? "").trim().length < 8) why.push("Motivo poco claro");
    return { row: r, why };
  }).filter(x => x.why.length).slice(0, 30);
  const byWeekday = [0, 0, 0, 0, 0, 0, 0];
  for (const r of rows) byWeekday[limaWeekday(r.created_at)] = round2(byWeekday[limaWeekday(r.created_at)] + lossValue(r));
  return { people: [...people.values()].sort((a, b) => b.total - a.total || b.count - a.count), flagged, bigThreshold: big, byWeekday };
}
export const weekdayNames = ["Lun", "Mar", "Mié", "Jue", "Vie", "Sáb", "Dom"] as const;

import type React from "react";
import Link from "next/link";
import type { workspaceContext } from "@/lib/erp/context";
import { money } from "@/lib/schemas";
import { can, hasFeature } from "@/lib/erp/access";
import LiveRefresh from "@/components/erp/LiveRefresh";
import { ExpiryList, MonthLossCard, RecentLosses, RegisterLossButton } from "@/components/erp/lazy";
import { lossExplainer, lossReasons, summarizeLots, type LossReason, type LotStatus } from "@/lib/erp/lots";
import { antiShrinkPlan, lastMonths, levelText, limaMonth, lossValue, shrinkControl, shrinkOverview, shrinkRoutine, weekdayNames, type ShrinkRow } from "@/lib/erp/shrink";
import { suggestOrder, type Velocity } from "@/lib/erp/purchases";

type Ctx = Awaited<ReturnType<typeof workspaceContext>>;
const tone = (t: string) => ({ "--tone": t }) as React.CSSProperties;
const heading = (eyebrow: string, title: string, text: string, org: string, live?: readonly string[]) =>
  <section className="fv-heading"><div className="fv-heading-row"><p className="fv-eyebrow">{eyebrow}</p>{live && <LiveRefresh org={org} tables={live} />}</div><h1>{title}</h1><p>{text}</p></section>;
const failed = (what: string) => <div className="fv-empty" role="alert"><h2>No pudimos cargar {what}</h2><p>Pulsa Actualizar para reintentar. No se han modificado tus datos.</p></div>;
const n = (v: unknown) => (v == null || v === "" ? 0 : Number(v) || 0);
const liveInventory = ["products", "product_lots", "stock_losses"] as const;

/** «Reposición inteligente» and «Mermas y vencimientos» as their own modules, like in the mobile menu. */
export async function renderExtra5(id: string, c: Ctx, org: string, title: string, search: { dias?: string; ver?: string; periodo?: string; motivo?: string; q?: string }) {
  const cur = c.organization.currency || "PEN";
  const fmt = (v: number) => money(v, cur);
  const name = c.organization.name;

  if (id === "reponer") {
    const days = [7, 14, 30].includes(Number(search.dias)) ? Number(search.dias) : 14;
    const [vel, prods, buys] = await Promise.all([
      c.db.rpc("product_velocity", { p_org: org, p_days: 30 }),
      c.db.from("products").select("id,name,stock,unit_cost,category,unit").eq("org_id", org).eq("active", true).not("stock", "is", null).limit(3000),
      c.db.from("retail_receipts").select("supplier_name,created_at,items:retail_receipt_items(product_id,unit_cost_cents)").eq("org_id", org).gt("total_cents", 0).order("created_at", { ascending: false }).limit(200),
    ]);
    if (vel.error) return <>{heading(`MERCADERÍA / ${name}`, title, "", org)}{failed("las ventas de tus productos")}</>;
    const last = new Map<string, { supplier: string; unit_cost: number | null }>();
    for (const r of (buys.data ?? []) as { supplier_name: string; items: { product_id: string; unit_cost_cents: number | string }[] | null }[])
      for (const it of r.items ?? []) if (!last.has(it.product_id)) last.set(it.product_id, { supplier: r.supplier_name, unit_cost: n(it.unit_cost_cents) / 100 });
    type P = { id: string; name: string; stock: number | string; unit_cost: number | string | null; category: string | null; unit: string };
    const products = new Map(((prods.data ?? []) as P[]).map(p => [p.id, p] as const));
    const velocity = ((vel.data ?? []) as Velocity[]).filter(v => products.has(v.product_id));
    const list = suggestOrder(velocity, last, days).map(s => ({ ...s, unit_cost: s.unit_cost ?? (products.get(s.product_id)?.unit_cost == null ? null : n(products.get(s.product_id)!.unit_cost)), category: products.get(s.product_id)?.category ?? "" }));
    const sold = new Set(velocity.filter(v => n(v.units) > 0).map(v => v.product_id));
    const stuck = [...products.values()].filter(p => n(p.stock) > 0 && !sold.has(p.id)).map(p => ({ ...p, value: n(p.stock) * n(p.unit_cost) })).sort((a, b) => b.value - a.value);
    const bySupplier = new Map<string, typeof list>();
    for (const s of list) bySupplier.set(s.supplier || "Sin proveedor registrado", [...(bySupplier.get(s.supplier || "Sin proveedor registrado") ?? []), s]);
    const cost = list.reduce((a, s) => a + s.quantity * (s.unit_cost ?? 0), 0);
    const out = list.filter(s => s.stock <= 0).length;
    return <>{heading(`MERCADERÍA / ${name}`, title, `Según lo que vendiste en los últimos 30 días: qué se te va a acabar y cuánto pedir para cubrir ${days === 7 ? "una semana" : days === 14 ? "dos semanas" : "un mes"}.`, org, liveInventory)}
      <div className="fv-kpis fv-kpis-4">
        <div style={tone("#ff8aa8")}><span>Por pedir</span><strong>{list.length}</strong><small>{out} ya agotados</small></div>
        <div style={tone("#3ee6b0")}><span>Costo estimado del pedido</span><strong>{fmt(cost)}</strong><small>con el último costo de compra</small></div>
        <div style={tone("#ffb35c")}><span>Plata parada</span><strong>{fmt(stuck.reduce((a, s) => a + s.value, 0))}</strong><small>{stuck.length} productos sin ventas en 30 días</small></div>
        <div style={tone("#6fb7ff")}><span>Proveedores</span><strong>{[...bySupplier.keys()].filter(k => k !== "Sin proveedor registrado").length}</strong><small>a los que les toca pedido</small></div>
      </div>
      <nav className="fv-chips" aria-label="Cobertura">{[7, 14, 30].map(d => <Link key={d} className="fv-chip" aria-pressed={days === d} href={`/erp/${org}/reponer?dias=${d}`}>Cubrir {d === 7 ? "1 semana" : d === 14 ? "2 semanas" : "1 mes"}</Link>)}</nav>
      {!list.length ? <div className="fv-empty"><h2>No se te acaba nada pronto</h2><p>Con lo que vendes, tu stock alcanza. Fija el stock mínimo de cada producto en Productos para que te avise antes.</p></div>
        : [...bySupplier.entries()].map(([sup, rows]) => {
          const text = `Hola${sup !== "Sin proveedor registrado" ? ` ${sup}` : ""}, soy de ${name}. Quisiera pedir:\n${rows.map(r => `• ${r.quantity} × ${r.name}`).join("\n")}\nGracias.`;
          return <section key={sup} className="fv-create fv-cash-card" style={{ marginBottom: 12 }}>
            <header className="fv-report-head"><h3>{sup}</h3><span className="fv-actions"><a className="fv-button secondary" target="_blank" rel="noreferrer" href={`https://wa.me/?text=${encodeURIComponent(text)}`}>Enviar pedido por WhatsApp</a>
              {can(c.access, "products_edit") && <Link className="fv-button secondary" href={`/erp/${org}/compras`}>Registrar la compra</Link>}</span></header>
            <div className="fv-table-scroll"><table><thead><tr><th>Producto</th><th>Queda</th><th>Vendes al día</th><th>Alcanza</th><th>Pedir</th><th>Costo aprox.</th></tr></thead><tbody>
              {rows.map(r => <tr key={r.product_id}><td><strong>{r.name}</strong>{r.category ? <><br /><small className="fv-muted">{r.category}</small></> : null}</td><td>{r.stock}</td><td>{r.per_day}</td>
                <td>{r.stock <= 0 ? <span className="fv-pill is-bad">Agotado</span> : r.cover_days == null ? "—" : <span className={`fv-pill ${r.cover_days < 3 ? "is-bad" : "is-wait"}`}>{r.cover_days} días</span>}</td>
                <td><b>{r.quantity}</b></td><td>{r.unit_cost == null ? "—" : fmt(r.quantity * r.unit_cost)}</td></tr>)}
            </tbody></table></div>
          </section>;
        })}
      {stuck.length > 0 && <section className="fv-create fv-cash-card"><h3>No se vendieron en 30 días</h3><p className="fv-caption">Tienen stock pero nadie los compró. No compres más hasta que roten: ponles una promoción o muévelos de lugar.</p>
        <ul className="fv-lines">{stuck.slice(0, 30).map(s => <li key={s.id}><span>{s.name}</span><span>{n(s.stock)} en stock{s.value ? ` · ${fmt(s.value)}` : ""}</span></li>)}</ul></section>}
    </>;
  }

  if (id === "vencimientos") {
    // Mermas completas (v3.10), los mismos apartados que la app: Resumen · Historial · Por vencer (Básico, «stock»)
    // · Plan anti-mermas (Pro, «copiloto») · Control (Empresa, «antifraude»). Todo se calcula aquí, en el servidor.
    const tab = ["resumen", "historial", "vencer", "plan", "control"].includes(search.ver ?? "") ? search.ver! : "resumen";
    const owner = c.access.is_admin === true;
    const hasPlan = hasFeature(c.license, "copiloto");
    const hasControl = hasFeature(c.license, "antifraude");
    const canEdit = can(c.access, "products_edit");
    const nowIso = new Date().toISOString();
    const months = lastMonths(nowIso, 6);
    const nextMonth = (ym: string) => { const d = new Date(`${ym}-01T12:00:00Z`); d.setUTCMonth(d.getUTCMonth() + 1); return d.toISOString().slice(0, 10); };
    const finance = can(c.access, "finance");
    const [lotRes, lossRes, members, salesNow, salesPrev, stockRes, velRes] = await Promise.all([
      c.db.rpc("lot_status", { p_org: org }),
      c.db.from("stock_losses").select("id,product_id,quantity,reason,note,unit_cost,created_at,user_id,product:products(name,category)")
        .eq("org_id", org).gte("created_at", `${months[0]}-01T05:00:00Z`).order("created_at", { ascending: false }).limit(3000),
      c.db.from("organization_members").select("user_id,display_name").eq("org_id", org),
      finance ? c.db.rpc("sales_summary", { p_org: org, p_from: `${months[5]}-01`, p_to: nextMonth(months[5]), p_currency: cur }) : Promise.resolve({ data: null }),
      finance ? c.db.rpc("sales_summary", { p_org: org, p_from: `${months[4]}-01`, p_to: nextMonth(months[4]), p_currency: cur }) : Promise.resolve({ data: null }),
      c.db.from("products").select("id,name,category,stock,unit,unit_cost,barcode").eq("org_id", org).eq("active", true).gt("stock", 0).order("name").limit(3000),
      hasPlan && tab === "plan" ? c.db.rpc("product_velocity", { p_org: org, p_days: 30 }) : Promise.resolve({ data: [] }),
    ]);
    if (lotRes.error) return <>{heading(`MERCADERÍA / ${name}`, title, "", org)}{failed("las mermas")}</>;
    const lots = ((lotRes.data ?? []) as LotStatus[]).map(l => ({ ...l, quantity: n(l.quantity), remaining: n(l.remaining), days_left: n(l.days_left), unit_cost: l.unit_cost == null ? null : n(l.unit_cost), unit_price: l.unit_price == null ? null : n(l.unit_price) }));
    const names = new Map(((members.data ?? []) as { user_id: string; display_name: string | null }[]).map(m => [m.user_id, m.display_name] as const));
    const first = <T,>(v: T | T[] | null | undefined): T | null => (Array.isArray(v) ? v[0] : v) ?? null;
    type RawLoss = { id: string; product_id: string; quantity: number | string; reason: LossReason; note: string | null; unit_cost: number | string | null; created_at: string; user_id: string | null; product: unknown };
    const rows: ShrinkRow[] = ((lossRes.data ?? []) as unknown as RawLoss[]).map(r => {
      const p = first(r.product as { name: string; category: string | null } | null);
      return { id: r.id, product_id: r.product_id, product_name: p?.name ?? "Producto", category: p?.category ?? null, quantity: n(r.quantity), reason: r.reason,
        unit_cost: r.unit_cost == null ? null : n(r.unit_cost), created_at: r.created_at, user_id: r.user_id, user_name: r.user_id ? names.get(r.user_id) ?? null : null, note: r.note };
    });
    type StockP = { id: string; name: string; category: string | null; stock: number | string; unit: string; unit_cost: number | string | null; barcode: string | null };
    const stockProducts = ((stockRes.data ?? []) as StockP[]).map(p => ({ id: p.id, name: p.name, category: p.category, stock: n(p.stock), unit: p.unit, unit_cost: p.unit_cost == null ? null : n(p.unit_cost), barcode: p.barcode }));
    const sales = (s: { data: unknown }) => s.data ? n((s.data as { sales_total?: number | string }).sales_total) : null;
    const o = shrinkOverview(rows, nowIso, { thisMonth: sales(salesNow), lastMonth: sales(salesPrev) });
    const tabs = [["resumen", "Resumen"], ["historial", "Historial"], ["vencer", "Por vencer"],
      ...(hasPlan || owner ? [["plan", "Plan anti-mermas"]] : []), ...(owner ? [["control", "Control"]] : [])] as [string, string][];
    const locked = (plan: string, what: string) => <div className="fv-empty"><h2>🔒 Disponible en el plan {plan}</h2><p>{what}</p><Link className="fv-button secondary" href={`/erp/${org}/plan`}>Ver mi plan</Link></div>;
    const bars = (list: { key: string; label: string; value: number }[], total: number) => <ul className="fv-shares">{list.map(r =>
      <li key={r.key} style={{ "--share": `${total ? Math.round((r.value / total) * 100) : 0}%` } as React.CSSProperties}><span>{r.label}</span><span>{fmt(r.value)}</span><i aria-hidden="true" /></li>)}</ul>;
    const levelTone = o.level === "ok" ? "#3ee6b0" : o.level === "atencion" ? "#ffb35c" : o.level === "alto" ? "#ff6b6b" : "#a98bff";
    const reasonIcon: Record<string, string> = { vencido: "⌛", danado: "💥", robo: "🔍", consumo: "☕", canje: "↩", otro: "✎" };
    const when = (iso: string) => new Intl.DateTimeFormat("es-PE", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit", timeZone: "America/Lima" }).format(new Date(iso));

    // The 10 latest of this month, for «Últimas mermas» (the live list adds a new one the moment it is saved).
    const recent = rows.filter(r => limaMonth(r.created_at) === o.month).slice(0, 10)
      .map(r => ({ id: r.id, product_name: r.product_name, quantity: r.quantity, reason: r.reason, unit_cost: r.unit_cost, created_at: r.created_at, note: r.note, user_name: r.user_name }));
    let body: React.ReactNode;
    if (tab === "historial") {
      const period = ["mes", "pasado", "3m", "6m"].includes(search.periodo ?? "") ? search.periodo! : "mes";
      const reason = search.motivo && Object.hasOwn(lossReasons, search.motivo) ? search.motivo : "";
      const q = (search.q ?? "").trim().toLocaleLowerCase("es");
      const inPeriod = (r: ShrinkRow) => period === "mes" ? limaMonth(r.created_at) === months[5] : period === "pasado" ? limaMonth(r.created_at) === months[4] : period === "3m" ? months.slice(3).includes(limaMonth(r.created_at)) : true;
      const list = rows.filter(r => inPeriod(r) && (!reason || r.reason === reason) && (!q || `${r.product_name} ${r.note ?? ""} ${r.user_name ?? ""}`.toLocaleLowerCase("es").includes(q)));
      const href = (p: Record<string, string>) => `/erp/${org}/vencimientos?${new URLSearchParams({ ver: "historial", periodo: period, ...(reason ? { motivo: reason } : {}), ...(search.q ? { q: search.q } : {}), ...p })}`;
      body = <section className="fv-create fv-cash-card">
        <form className="fv-board-tools" action={`/erp/${org}/vencimientos`}><input type="hidden" name="ver" value="historial" /><input type="hidden" name="periodo" value={period} />{reason && <input type="hidden" name="motivo" value={reason} />}
          <label className="fv-search"><span>Buscar</span><input type="search" name="q" defaultValue={search.q ?? ""} placeholder="Producto, nota o persona…" /></label><button className="fv-button secondary">Buscar</button></form>
        <nav className="fv-chips" aria-label="Período">{([["mes", "Este mes"], ["pasado", "Mes pasado"], ["3m", "3 meses"], ["6m", "6 meses"]] as const).map(([k, l]) => <Link key={k} className="fv-chip" aria-pressed={period === k} href={href({ periodo: k })}>{l}</Link>)}</nav>
        <nav className="fv-chips" aria-label="Motivo"><Link className="fv-chip" aria-pressed={!reason} href={`/erp/${org}/vencimientos?${new URLSearchParams({ ver: "historial", periodo: period })}`}>Todos los motivos</Link>
          {Object.entries(lossReasons).map(([k, l]) => <Link key={k} className="fv-chip" aria-pressed={reason === k} href={href({ motivo: k })}>{reasonIcon[k]} {l}</Link>)}</nav>
        <h3>{list.length} {list.length === 1 ? "merma" : "mermas"} · {fmt(list.reduce((a, r) => a + lossValue(r), 0))}</h3>
        <p className="fv-caption">Las mermas no se borran ni se editan: quedan como constancia de quién, cuánto y por qué.</p>
        {!list.length ? <p className="fv-muted">No hay mermas con estos filtros.</p> : <div className="fv-table-scroll"><table><thead><tr><th>Fecha</th><th>Producto</th><th>Motivo</th><th>Cantidad</th><th>Pérdida</th><th>Registró</th><th>Nota</th></tr></thead><tbody>
          {list.slice(0, 500).map(r => <tr key={r.id}><td>{when(r.created_at)}</td><td><strong>{r.product_name}</strong>{r.category ? <><br /><small className="fv-muted">{r.category}</small></> : null}</td>
            <td>{reasonIcon[r.reason]} {lossReasons[r.reason]}</td><td>−{r.quantity}</td><td>{r.unit_cost == null ? <span className="fv-muted">sin costo</span> : fmt(lossValue(r))}</td><td>{r.user_name ?? "—"}</td><td>{r.note ?? ""}</td></tr>)}
        </tbody></table></div>}
      </section>;
    } else if (tab === "vencer") {
      const s = summarizeLots(lots);
      body = <section className="fv-expiry">
        <div className="fv-kpis">
          <div style={tone("#ff6b6b")}><span>Vencidos con stock</span><strong>{s.vencido.count ? `${s.vencido.count} ${s.vencido.count === 1 ? "lote" : "lotes"}` : "Ninguno"}</strong><small>{s.vencido.count ? `${fmt(s.vencido.value)} por retirar` : "nada que retirar del anaquel"}</small></div>
          <div style={tone("#ffb35c")}><span>Vencen esta semana</span><strong>{s.semana.count ? `${s.semana.units} u.` : "Nada"}</strong><small>{s.semana.count ? `${fmt(s.semana.value)} en riesgo: ponlos adelante` : "sin urgencias en 7 días"}</small></div>
          <div style={tone("#6fb7ff")}><span>Vencen este mes</span><strong>{s.mes.count ? `${s.mes.units} u.` : "Nada"}</strong><small>{s.mes.count ? fmt(s.mes.value) : "próximos 30 días tranquilos"}</small></div>
        </div>
        <p className="fv-caption">Se calcula con tus compras: se asume que vendes primero lo que vence antes. Rebaja a tiempo y pon adelante lo que vence primero. Anota las fechas al registrar una <Link className="fv-link" href={`/erp/${org}/compras`}>compra</Link> o en la ficha de cada producto.</p>
        <ExpiryList org={org} lots={lots} currency={cur} canEdit={canEdit} />
      </section>;
    } else if (tab === "plan") {
      if (!hasPlan) body = locked("Pro", "Tu plan anti-mermas: qué hacer esta semana, producto por producto y en soles — lo que vence y cuánto rebajarlo, qué estás comprando de más, qué falta seguido y qué no se vende. Además, el análisis de 6 meses y por categoría.");
      else {
        const since = Date.now() - 90 * 86400000;
        const plan = antiShrinkPlan({
          losses: rows.filter(r => Date.parse(r.created_at) >= since), lots,
          perDay: new Map(((velRes.data ?? []) as { product_id: string; per_day: number | string }[]).map(v => [v.product_id, n(v.per_day)] as const)),
          products: stockProducts, withLots: new Set(lots.filter(l => l.remaining > 0).map(l => l.product_id)),
        });
        const atStake = plan.filter(a => a.kind !== "sincosto").reduce((a, x) => a + x.impact, 0);
        const groups = [[1, "Hoy", "Lo urgente: plata que se pierde si no actúas ya"], [2, "Esta semana", "Cambios que frenan la merma"], [3, "Cuando puedas", "Para que no vuelva a pasar"]] as const;
        body = <>
          <div className="fv-kpis">
            <div style={tone("#ff8aa8")}><span>Acciones</span><strong>{plan.length}</strong><small>{plan.filter(a => a.priority === 1).length} urgentes</small></div>
            <div style={tone("#3ee6b0")}><span>Plata en juego</span><strong>{fmt(atStake)}</strong><small>lo que puedes dejar de perder</small></div>
            <div style={tone("#6fb7ff")}><span>Base</span><strong>90 días</strong><small>ventas, compras, fechas y mermas</small></div>
          </div>
          {!plan.length && <div className="fv-empty"><h2>Todo en orden por ahora</h2><p>Sigue registrando cada merma y anotando las fechas de vencimiento: el plan se arma con eso.</p></div>}
          {groups.map(([p, t, sub]) => plan.some(a => a.priority === p) && <section key={p} className="fv-create fv-cash-card" style={{ marginBottom: 12 }}>
            <h3>{t}</h3><p className="fv-caption">{sub}</p>
            <ul className="fv-plan">{plan.filter(a => a.priority === p).map(a => <li key={a.id} className={`is-p${a.priority}`}>
              <strong>{a.title}</strong><span>{a.detail}</span>{a.impact > 0 && <em>{fmt(a.impact)} en juego</em>}
            </li>)}</ul>
          </section>)}
          <section className="fv-create fv-cash-card"><h3>Tu rutina diaria anti-mermas</h3><p className="fv-caption">Cinco momentos del día que evitan casi todas las pérdidas.</p>
            <ol className="fv-routine">{shrinkRoutine.map(r => <li key={r.when}><strong>{r.when}</strong><span>{r.what}</span></li>)}</ol></section>
        </>;
      }
    } else if (tab === "control") {
      if (!hasControl) body = locked("Empresa", "Control de mermas: quién registra cuánto, en qué días y horarios, y las mermas que conviene revisar (montos altos, fuera de horario o sin motivo claro).");
      else {
        const since = Date.now() - 90 * 86400000;
        const ctl = shrinkControl(rows.filter(r => Date.parse(r.created_at) >= since));
        const peopleTotal = ctl.people.reduce((a, p) => a + p.total, 0);
        const dayTotal = ctl.byWeekday.reduce((a, v) => a + v, 0);
        body = <>
          <p className="fv-caption">Últimos 90 días. Esto no acusa a nadie: te muestra dónde mirar. Las mermas no se pueden borrar ni editar.</p>
          <section className="fv-create fv-cash-card" style={{ marginBottom: 12 }}><h3>¿Quién registra las mermas?</h3>
            {!ctl.people.length ? <p className="fv-muted">Sin mermas en 90 días.</p> : bars(ctl.people.map(p => ({ key: p.user_id, label: `${p.name} · ${p.count}${p.robo ? ` · ${p.robo} faltantes` : ""}`, value: p.total })), peopleTotal)}</section>
          <section className="fv-create fv-cash-card" style={{ marginBottom: 12 }}><h3>¿Qué días se pierde más?</h3>
            {bars(ctl.byWeekday.map((v, i) => ({ key: String(i), label: weekdayNames[i], value: v })), dayTotal)}</section>
          <section className="fv-create fv-cash-card"><h3>Para revisar</h3><p className="fv-caption">Montos altos (desde {fmt(ctl.bigThreshold)}), de noche o sin motivo claro.</p>
            {!ctl.flagged.length ? <p className="fv-muted">Nada fuera de lo normal.</p> : <ul className="fv-lines fv-ledger">{ctl.flagged.map(f => <li key={f.row.id}>
              <span><b className="is-out">{f.why.join(" · ")}</b> {f.row.product_name} · {lossReasons[f.row.reason]}{f.row.user_name ? ` · ${f.row.user_name}` : ""} · {when(f.row.created_at)}</span>
              <span>−{f.row.quantity}{f.row.unit_cost != null ? ` · ${fmt(lossValue(f.row))}` : ""}</span></li>)}</ul>}</section>
        </>;
      }
    } else {
      const maxTrend = Math.max(1, ...o.trend.map(t => t.total));
      body = <>
        <div className="fv-kpis fv-kpis-4">
          <MonthLossCard total={o.total} count={o.count} tone={levelTone} currency={cur} recent={recent}
            caption={o.level ? `${levelText[o.level]}: ${o.share} % de lo vendido` : o.count ? `${o.count} ${o.count === 1 ? "merma" : "mermas"}` : "nada registrado"} />
          <div style={tone("#a98bff")}><span>Mermas del mes</span><strong>{o.count}</strong><small>{o.uncosted ? `${o.uncosted} sin costo` : "todas con costo"}</small></div>
          <div style={tone(o.change != null && o.change > 0 ? "#ff6b6b" : "#3ee6b0")}><span>Vs. mes pasado</span><strong>{o.change == null ? "—" : `${o.change > 0 ? "▲" : o.change < 0 ? "▼" : ""} ${Math.abs(o.change)} %`}</strong><small>el mes pasado {fmt(o.lastTotal)}</small></div>
          <div style={tone("#6fb7ff")}><span>Meta</span><strong>menos de 1 %</strong><small>{o.share != null ? `hoy vas en ${o.share} %` : "de lo que vendes"}</small></div>
        </div>
        <RecentLosses rows={recent} currency={cur} historyHref={`/erp/${org}/vencimientos?ver=historial`} />
        <section className="fv-create fv-cash-card" style={{ marginBottom: 12 }}><h3>¿Qué es una merma?</h3><p>{lossExplainer}</p>
          <p className="fv-caption">¿Qué es normal? En una bodega bien cuidada la merma es menos del 1 % de lo que vendes. Entre 1 y 2 %, atención. Más de 2 %, se está yendo plata.</p></section>
        <div className="fv-two">
          <section className="fv-create fv-cash-card"><h3>¿Por qué se perdió?</h3><p className="fv-caption">Este mes, por motivo</p>
            {!o.byReason.length ? <p className="fv-muted">Nada registrado este mes.</p> : bars(o.byReason.map(r => ({ key: r.key, label: `${reasonIcon[r.key]} ${r.name} · ${r.count}`, value: r.value })), o.total)}</section>
          <section className="fv-create fv-cash-card"><h3>Lo que más pierdes</h3><p className="fv-caption">Los 5 productos que más plata te hicieron perder este mes</p>
            {!o.topProducts.length ? <p className="fv-muted">Nada registrado este mes.</p> : bars(o.topProducts.map(p => ({ key: p.key, label: `${p.name} · ${p.quantity} u.`, value: p.value })), o.total)}</section>
        </div>
        {hasPlan ? <div className="fv-two" style={{ marginTop: 12 }}>
          <section className="fv-create fv-cash-card"><h3>Por categoría</h3><p className="fv-caption">Dónde se concentra la pérdida</p>
            {!o.byCategory.length ? <p className="fv-muted">Nada registrado este mes.</p> : bars(o.byCategory.map(x => ({ key: x.key, label: `${x.name} · ${x.count}`, value: x.value })), o.total)}</section>
          <section className="fv-create fv-cash-card"><h3>Últimos 6 meses</h3><p className="fv-caption">¿Está bajando o subiendo?</p>
            <div className="fv-trend" role="img" aria-label={o.trend.map(t => `${t.label}: ${fmt(t.total)}`).join(", ")}>{o.trend.map((t, i) =>
              <div key={t.month} className={i === o.trend.length - 1 ? "is-now" : ""}><small>{t.total ? t.total.toFixed(0) : "—"}</small><i style={{ height: `${Math.max(4, Math.round((t.total / maxTrend) * 96))}px` }} /><span>{t.label}</span></div>)}</div></section>
        </div> : owner ? <div style={{ marginTop: 12 }}>{locked("Pro", "El análisis de 6 meses y por categoría, y tu plan anti-mermas: qué hacer esta semana, producto por producto y en soles.")}</div> : null}
      </>;
    }
    // «+ Registrar merma» arriba a la derecha, junto a «En vivo» (v3.10.1).
    return <><section className="fv-heading"><div className="fv-heading-row"><p className="fv-eyebrow">MERCADERÍA / {name}</p>
        <span className="fv-heading-actions"><LiveRefresh org={org} tables={liveInventory} />{canEdit && <RegisterLossButton org={org} products={stockProducts} currency={cur} />}</span></div>
        <h1>{title}</h1><p>Lo que se perdió (vencido, roto, robado o usado), por qué, y cómo dejar de perderlo.</p></section>
      <nav className="fv-chips fv-tabs" aria-label="Apartados de mermas">{tabs.map(([k, l]) => <Link key={k} className="fv-chip" aria-pressed={tab === k} href={`/erp/${org}/vencimientos${k === "resumen" ? "" : `?ver=${k}`}`}>{l}</Link>)}</nav>
      {body}
    </>;
  }

  return null;
}

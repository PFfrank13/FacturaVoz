import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { createAdminClient } from "@/lib/supabase/admin";
import { amountLegend } from "@/lib/fiscal/words";
import { amountInWords, customerDocLabel, displayDate, docTitle, emissionDateTime, legalLegend, noteReference, paymentLines, sunatQr, totalRows, unitLabel } from "@/lib/fiscal/representation";
import { totalsOf } from "@/lib/publicbase";

/**
 * Portal del cliente final (sin cuenta): con el enlace/QR de su comprobante ve su historial con ese negocio,
 * imprime la representación (A4 o ticket) y descarga el XML y la constancia (CDR) de SUNAT.
 */
export type PortalItem = { id: string; number: string; issueDate: string; currency: string; status: string; total: number; paid: number; fiscal: { series: string; correlative: number; status: string; docType: string } | null };
export type Portal = { token: string; org: { name: string; legalName: string; ruc: string; address: string; logoUrl: string | null }; client: { name: string; taxId: string } | null; invoiceId: string; history: PortalItem[] };

export const isPortalToken = (t: unknown): t is string => typeof t === "string" && /^[A-Za-z0-9_-]{20,80}$/.test(t);

export async function signedLogo(path: string | null | undefined): Promise<string | null> {
  if (!path) return null;
  const { data } = await createAdminClient().storage.from("org-media").createSignedUrl(path, 3600);
  return data?.signedUrl ?? null;
}

export async function getPortal(token: string): Promise<Portal | null> {
  if (!isPortalToken(token)) return null;
  const { data } = await createAdminClient().rpc("portal_get", { p_token: token });
  if (!data) return null;
  const d = data as {
    org: { name: string; legal_name: string; ruc: string | null; address: string | null; logo_path: string | null };
    client: { name: string; tax_id: string | null } | null;
    invoice_id: string;
    history: { id: string; number: string; issue_date: string; currency: string; status: string; total: number; paid: number; fiscal: { series: string; correlative: number; status: string; doc_type: string } | null }[];
  };
  return {
    token,
    org: { name: d.org.name, legalName: d.org.legal_name, ruc: d.org.ruc ?? "", address: d.org.address ?? "", logoUrl: await signedLogo(d.org.logo_path) },
    client: d.client ? { name: d.client.name, taxId: d.client.tax_id ?? "" } : null,
    invoiceId: d.invoice_id,
    history: d.history.map((h) => ({
      id: h.id,
      number: h.number,
      issueDate: h.issue_date,
      currency: h.currency,
      status: h.status,
      total: Number(h.total),
      paid: Number(h.paid),
      fiscal: h.fiscal ? { series: h.fiscal.series, correlative: h.fiscal.correlative, status: h.fiscal.status, docType: h.fiscal.doc_type } : null,
    })),
  };
}

export type PrintLine = { qty: number; unit: string; description: string; unitValue: number; amount: number;
  /** Precio de venta unitario (con impuestos) y el importe que paga el cliente por la línea. */ unitPrice: number; gross: number };
export type PrintDoc = {
  title: string;
  number: string;
  fiscal: boolean;
  env: string;
  status: string;
  /** Catálogo 01: 01 factura · 03 boleta · 07 nota de crédito · 08 nota de débito ("" = nota de venta interna). */
  docType: string;
  issuer: { name: string; trade: string; ruc: string; address: string; logoUrl: string | null };
  client: { name: string; docLabel: string; doc: string; address: string; docType: string };
  date: string;
  /** Fecha y hora de emisión como se envió (dd/mm/aaaa hh:mm). */
  dateTime: string;
  currency: string;
  payment: string;
  /** Contado, o Crédito + monto neto pendiente + cada cuota con su vencimiento. */
  paymentLines: string[];
  lines: PrintLine[];
  totals: { label: string; value: number; strong?: boolean }[];
  legend: string;
  hash: string;
  qr: string | null;
  /** «Representación impresa de la …». */
  legal: string;
  /** Notas: documento que modifica y motivo. */
  noteRef: string;
  hasXml: boolean;
  hasCdr: boolean;
};

const n = (v: unknown) => (typeof v === "number" ? v : Number(v ?? 0) || 0);

/**
 * Representación impresa: si hay comprobante SUNAT se arma SOLO con lo enviado a SUNAT (como la app).
 * `db` decide quién lee: el portal usa service_role tras validar el token; el ERP, la sesión del usuario con RLS.
 */
export async function buildPrintDoc(db: SupabaseClient, invoiceId: string, signLogo: (path: string | null | undefined) => Promise<string | null>): Promise<PrintDoc | null> {
  const { data: inv } = await db
    .from("invoices")
    .select("id, number, issue_date, due_date, currency, tax_rate, status, clients(name, tax_id, address), invoice_items(description, quantity, unit_price, position), organizations(name, trade_name, tax_id, address, logo_path)")
    .eq("id", invoiceId)
    .order("position", { referencedTable: "invoice_items", ascending: true })
    .maybeSingle();
  if (!inv) return null;
  const { data: fd } = await db.from("fiscal_documents").select("doc_type, series, correlative, env, status, payload, totals, legend, hash, xml, cdr").eq("invoice_id", invoiceId).maybeSingle();
  const org = (Array.isArray(inv.organizations) ? inv.organizations[0] : inv.organizations) as { name: string; trade_name: string | null; tax_id: string | null; address: string | null; logo_path: string | null } | null;
  const logoUrl = await signLogo(org?.logo_path);
  if (fd) {
    const p = fd.payload as Record<string, unknown>;
    const company = (p.company ?? {}) as Record<string, unknown>;
    const addr = (company.address ?? {}) as Record<string, unknown>;
    const client = (p.client ?? {}) as Record<string, unknown>;
    const t = fd.totals as Record<string, unknown>;
    const fp = (p.formaPago ?? {}) as Record<string, unknown>;
    const cuotas = Array.isArray(p.cuotas) ? (p.cuotas as Record<string, unknown>[]) : [];
    const details = Array.isArray(p.details) ? (p.details as Record<string, unknown>[]) : [];
    const isoDate = String(p.fechaEmision ?? "").slice(0, 10);
    const series = fd.series as string;
    const corr = String(fd.correlative).padStart(8, "0");
    const tipoDoc = String(client.tipoDoc ?? "-");
    const igv = n(t.igv);
    const total = n(t.total);
    const rate = details.length ? n(details[0].porcentajeIgv) : 18;
    const docType = String(fd.doc_type);
    const currency = String(p.tipoMoneda ?? "PEN");
    // Representación impresa SUNAT: built only with what was sent (lib/fiscal/representation.ts, same as the app).
    return {
      title: docTitle(docType),
      number: `${series}-${corr}`,
      fiscal: true,
      docType,
      env: fd.env as string,
      status: fd.status as string,
      issuer: {
        name: String(company.razonSocial ?? ""),
        trade: String(company.nombreComercial ?? ""),
        ruc: String(company.ruc ?? ""),
        address: [addr.direccion, [addr.distrito, addr.provincia, addr.departamento].filter((x) => x && x !== "-").join(" - ")].filter(Boolean).join(" · "),
        logoUrl,
      },
      client: {
        name: String(client.rznSocial ?? ""),
        docLabel: customerDocLabel(tipoDoc),
        doc: tipoDoc === "-" ? "" : String(client.numDoc ?? ""),
        address: String(((client.address ?? {}) as Record<string, unknown>).direccion ?? ""),
        docType: tipoDoc,
      },
      date: isoDate,
      dateTime: emissionDateTime(String(p.fechaEmision ?? "")),
      currency,
      payment: fp.tipo === "Credito" ? `Crédito${cuotas.length ? ` · vence ${displayDate(String(cuotas[0].fechaPago ?? ""))}` : ""}` : "Contado",
      paymentLines: docType === "07" || docType === "08" ? [] : paymentLines(p, currency),
      lines: details.map((d) => ({ qty: n(d.cantidad), unit: unitLabel(String(d.unidad ?? "NIU")), description: String(d.descripcion ?? ""), unitValue: n(d.mtoValorUnitario), amount: n(d.mtoValorVenta),
        unitPrice: n(d.mtoPrecioUnitario), gross: Math.round(n(d.mtoPrecioUnitario) * n(d.cantidad) * 100) / 100 })),
      totals: totalRows({ ...t, icbper: t.icbper ?? p.icbper }, rate),
      legend: amountInWords(String(fd.legend ?? "")),
      hash: String(fd.hash ?? ""),
      // Anexo N.° 6 (Aspectos técnicos), num. 6.4 — 10 campos separados por "|" y corrección de errores nivel Q:
      // RUC|TIPO|SERIE|NÚMERO|IGV|TOTAL|FECHA|TIPO DOC ADQ.|NÚM. DOC ADQ.|VALOR RESUMEN (hash)
      qr: sunatQr({ ruc: String(company.ruc ?? ""), docType, series, correlative: corr, igv, total, date: isoDate, customerDocType: tipoDoc, customerDoc: String(client.numDoc ?? ""), hash: String(fd.hash ?? "") }),
      legal: legalLegend(docType),
      noteRef: docType === "07" || docType === "08" ? noteReference(p) : "",
      hasXml: !!fd.xml,
      hasCdr: !!fd.cdr,
    };
  }
  const items = ((inv.invoice_items ?? []) as { description: string; quantity: number | string; unit_price: number | string }[]).map((i) => ({ description: i.description, quantity: Number(i.quantity), unit_price: Number(i.unit_price) }));
  const tt = totalsOf(items, inv.tax_rate as number);
  const client = (Array.isArray(inv.clients) ? inv.clients[0] : inv.clients) as { name: string; tax_id: string | null; address: string | null } | null;
  return {
    title: "NOTA DE VENTA",
    number: inv.number as string,
    fiscal: false,
    docType: "",
    env: "",
    status: inv.status as string,
    issuer: { name: org?.name ?? "", trade: org?.trade_name ?? "", ruc: org?.tax_id ?? "", address: org?.address ?? "", logoUrl },
    client: { name: client?.name ?? "", docLabel: "Documento", doc: client?.tax_id ?? "", address: client?.address ?? "", docType: "" },
    date: inv.issue_date as string,
    dateTime: displayDate(String(inv.issue_date ?? "")),
    currency: inv.currency as string,
    payment: inv.due_date ? `Crédito · vence ${displayDate(String(inv.due_date))}` : "Contado",
    paymentLines: [inv.due_date ? `Crédito · vence ${displayDate(String(inv.due_date))}` : "Contado"],
    lines: items.map((i) => {
      const gross = Math.round(i.unit_price * (1 + Number(inv.tax_rate ?? 0) / 100) * 100) / 100;
      return { qty: i.quantity, unit: "", description: i.description, unitValue: i.unit_price, amount: Math.round(i.quantity * i.unit_price * 100) / 100, unitPrice: gross, gross: Math.round(gross * i.quantity * 100) / 100 };
    }),
    totals: [
      { label: "Subtotal", value: tt.subtotal },
      { label: `Impuesto (${Number(inv.tax_rate)}%)`, value: tt.tax },
      { label: "TOTAL", value: tt.total, strong: true },
    ],
    legend: amountInWords(amountLegend(tt.total, (inv.currency as string) === "USD" ? "USD" : "PEN")),
    hash: "",
    qr: null,
    legal: "Documento interno: no es un comprobante de pago electrónico.",
    noteRef: "",
    hasXml: false,
    hasCdr: false,
  };
}

/** Representación impresa para el portal público: solo comprobantes del historial de ese enlace. */
export async function getPrintDoc(portal: Portal, invoiceId: string): Promise<PrintDoc | null> {
  if (!portal.history.some((h) => h.id === invoiceId)) return null;
  return buildPrintDoc(createAdminClient(), invoiceId, signedLogo);
}

/**
 * Representación impresa SUNAT (v3.10.2): what a printed electronic receipt must show, built ONLY from what was
 * sent to SUNAT. Same rules and texts as the mobile app (app/lib/logic/sunat_print.dart); both tested alike.
 *
 * Basis: R. de Superintendencia N.° 097-2012/SUNAT (SEE del contribuyente) and its anexos — representación impresa
 * de factura, boleta y notas; Anexo N.° 6 num. 6.4 (QR with 10 fields, error correction Q); R.S. 193-2020/SUNAT
 * (forma de pago: Contado / Crédito, monto neto pendiente de pago, cuotas con fecha de vencimiento).
 */

export const docTitles: Record<string, string> = {
  "01": "FACTURA ELECTRÓNICA",
  "03": "BOLETA DE VENTA ELECTRÓNICA",
  "07": "NOTA DE CRÉDITO ELECTRÓNICA",
  "08": "NOTA DE DÉBITO ELECTRÓNICA",
};
const legalNames: Record<string, string> = {
  "01": "Factura Electrónica", "03": "Boleta de Venta Electrónica", "07": "Nota de Crédito Electrónica", "08": "Nota de Débito Electrónica",
};
export const docTitle = (docType: string) => docTitles[docType] ?? docTitles["03"];
/** Required legend: «Representación impresa de la …» and where to check it. */
export const legalLegend = (docType: string) =>
  `Representación impresa de la ${legalNames[docType] ?? legalNames["03"]}. Consulte su validez en www.sunat.gob.pe`;

/** Customer document type (catálogo 06), as printed. */
export const customerDocLabels: Record<string, string> = { "6": "RUC", "1": "DNI", "4": "CARNET DE EXTRANJERÍA", "7": "PASAPORTE", "0": "DOC. TRIB. NO DOM.", "A": "CÉDULA DIPLOMÁTICA" };
export const customerDocLabel = (tipoDoc: string) => customerDocLabels[tipoDoc] ?? "DOCUMENTO";

/** Unit of measure (catálogo 03) in words: "NIU" means nothing to the customer. */
const unitNames: Record<string, string> = { NIU: "UNIDAD", ZZ: "SERVICIO", KGM: "KILOGRAMO", LTR: "LITRO", MTR: "METRO", BX: "CAJA", PK: "PAQUETE", GRM: "GRAMO" };
export const unitLabel = (code: string) => unitNames[code] ?? code;

const pad2 = (n: number) => String(n).padStart(2, "0");
/** dd/mm/aaaa from "aaaa-mm-dd…". */
export const displayDate = (iso: string) => { const d = iso.slice(0, 10).split("-"); return d.length === 3 ? `${d[2]}/${d[1]}/${d[0]}` : iso; };
/** Date and time of issue as sent («2026-12-02T10:35:00-05:00» → «02/12/2026 10:35»). */
export function emissionDateTime(fechaEmision: string): string {
  const m = /^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2}))?/.exec(fechaEmision);
  if (!m) return fechaEmision;
  return `${m[3]}/${m[2]}/${m[1]}${m[4] ? ` ${pad2(Number(m[4]))}:${m[5]}` : ""}`;
}

const money = (v: number, currency: string) => `${currency === "USD" ? "US$" : currency === "EUR" ? "€" : "S/"} ${v.toFixed(2)}`;
type Json = Record<string, unknown>;
const num = (v: unknown) => (typeof v === "number" ? v : Number(v ?? 0) || 0);

/**
 * Forma de pago as sent: «Contado», or «Crédito» with the monto neto pendiente de pago and every cuota with its
 * due date (required on credit invoices since R.S. 193-2020/SUNAT).
 */
export function paymentLines(payload: Json, currency: string): string[] {
  const fp = (payload.formaPago ?? {}) as Json;
  if (fp.tipo !== "Credito") return ["Contado"];
  const cuotas = Array.isArray(payload.cuotas) ? (payload.cuotas as Json[]) : [];
  const pending = fp.monto != null ? num(fp.monto) : cuotas.reduce((a, c) => a + num(c.monto), 0);
  return [
    "Crédito",
    `Monto neto pendiente de pago: ${money(pending, currency)}`,
    ...cuotas.map((c, i) => `Cuota ${String(i + 1).padStart(3, "0")}: ${money(num(c.monto), currency)} · vence ${displayDate(String(c.fechaPago ?? ""))}`),
  ];
}

/** For credit/debit notes: the document it modifies and why (tipo de nota, catálogo 09/10). */
export function noteReference(payload: Json): string {
  const ref = String(payload.numDocfectado ?? "");
  if (!ref) return "";
  const [series, corr] = ref.split("-");
  const shown = corr != null && /^\d+$/.test(corr) ? `${series}-${corr.padStart(8, "0")}` : ref;
  const kind = payload.tipDocAfectado === "01" ? "Factura" : payload.tipDocAfectado === "03" ? "Boleta" : "Comprobante";
  const code = payload.codMotivo ? ` (${String(payload.codMotivo)})` : "";
  return `Documento que modifica: ${kind} ${shown} · Motivo${code}: ${String(payload.desMotivo ?? "")}`;
}

/** «SON: CIEN CON 00/100 SOLES». */
export const amountInWords = (legend: string) => (legend ? (legend.startsWith("SON:") ? legend : `SON: ${legend.replace(/^SON\s+/, "")}`) : "");

/**
 * QR of the printed receipt (Anexo N.° 6, num. 6.4): RUC | TIPO | SERIE | NÚMERO | IGV | TOTAL | FECHA |
 * TIPO DOC ADQ. | NÚM. DOC ADQ. | VALOR RESUMEN — printed with error correction level Q.
 */
export function sunatQr(f: { ruc: string; docType: string; series: string; correlative: number | string; igv: number; total: number; date: string; customerDocType: string; customerDoc: string; hash: string }) {
  return [f.ruc, f.docType, f.series, String(f.correlative).padStart(8, "0"), f.igv.toFixed(2), f.total.toFixed(2), f.date.slice(0, 10), f.customerDocType, f.customerDoc, f.hash].join("|");
}

/** Totals block: every amount that applies, ICBPER (plastic bags) included, so it always adds up to the total. */
export function totalRows(totals: Json, rate: number): { label: string; value: number; strong?: boolean }[] {
  const icbper = num(totals.icbper);
  return [
    ...(num(totals.gravadas) > 0 ? [{ label: "Op. Gravada", value: num(totals.gravadas) }] : []),
    ...(num(totals.exoneradas) > 0 ? [{ label: "Op. Exonerada", value: num(totals.exoneradas) }] : []),
    ...(num(totals.inafectas) > 0 ? [{ label: "Op. Inafecta", value: num(totals.inafectas) }] : []),
    { label: `IGV (${rate}%)`, value: num(totals.igv) },
    ...(icbper > 0 ? [{ label: "ICBPER (impuesto a las bolsas)", value: icbper }] : []),
    { label: "IMPORTE TOTAL", value: num(totals.total), strong: true },
  ];
}

/** What a printed receipt shows, reduced to the pieces SUNAT requires (for the checklist). */
export type SunatPrint = {
  docType: string; title: string; number: string; issuerName: string; issuerRuc: string; issuerAddress: string; date: string;
  customerName: string; customerDocType: string; customerDoc: string; currency: string; lines: { qty: number; unit: string; description: string; unitValue: number }[];
  totals: { label: string; value: number }[]; words: string; payment: string[]; qr: string | null; hash: string; legal: string; noteRef: string;
};

/** The required elements missing from a printed receipt (empty = complete). Used by the tests of every format. */
export function missingSunatElements(p: SunatPrint): string[] {
  const out: string[] = [];
  if (!docTitles[p.docType] || p.title !== docTitles[p.docType]) out.push("denominación del comprobante");
  if (!p.issuerName.trim()) out.push("razón social del emisor");
  if (!/^\d{11}$/.test(p.issuerRuc)) out.push("RUC del emisor");
  if (!p.issuerAddress.trim()) out.push("domicilio fiscal");
  if (!/^[FBE][A-Z0-9]{3}-\d{8}$/.test(p.number)) out.push("serie y número");
  if (!/^\d{2}\/\d{2}\/\d{4}/.test(p.date)) out.push("fecha de emisión");
  if (!p.customerName.trim()) out.push("nombre o razón social del adquirente");
  if (p.docType === "01" && !(p.customerDocType === "6" && /^\d{11}$/.test(p.customerDoc))) out.push("RUC del adquirente");
  if (!p.currency) out.push("moneda");
  if (!p.lines.length || p.lines.some(l => !(l.qty > 0) || !l.unit || !l.description.trim())) out.push("detalle: cantidad, unidad y descripción");
  if (!p.totals.some(t => t.label.startsWith("IGV"))) out.push("IGV");
  if (!p.totals.some(t => t.label === "IMPORTE TOTAL")) out.push("importe total");
  if (!p.words.startsWith("SON:")) out.push("importe en letras");
  if ((p.docType === "01" || p.docType === "03") && !p.payment.length) out.push("forma de pago");
  if (p.payment[0] === "Crédito" && (!p.payment.some(l => l.startsWith("Monto neto pendiente")) || !p.payment.some(l => l.startsWith("Cuota")))) out.push("crédito: monto pendiente y cuotas");
  if ((p.docType === "07" || p.docType === "08") && !p.noteRef.startsWith("Documento que modifica")) out.push("documento que modifica y motivo");
  if (!p.qr || p.qr.split("|").length !== 10) out.push("código QR");
  if (!p.hash) out.push("valor resumen");
  if (!p.legal.startsWith("Representación impresa de la")) out.push("leyenda de representación impresa");
  return out;
}

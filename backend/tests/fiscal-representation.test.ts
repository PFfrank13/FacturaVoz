import { describe, expect, it } from "vitest";
import {
  amountInWords, customerDocLabel, docTitle, emissionDateTime, legalLegend, missingSunatElements, noteReference, paymentLines, sunatQr, totalRows, unitLabel, type SunatPrint,
} from "../src/lib/fiscal/representation";

// Same cases as app/test/sunat_print_test.dart.
const factura = {
  tipoDoc: "01", fechaEmision: "2026-12-02T10:35:00-05:00", tipoMoneda: "PEN",
  formaPago: { moneda: "PEN", tipo: "Credito", monto: 120.5 },
  cuotas: [{ moneda: "PEN", monto: 120.5, fechaPago: "2026-12-30T00:00:00-05:00" }],
};
const nota = { tipoDoc: "07", tipDocAfectado: "01", numDocfectado: "F001-12", codMotivo: "01", desMotivo: "ANULACION DE LA OPERACION" };

function print(docType: string, o: Partial<SunatPrint> = {}): SunatPrint {
  const payload = docType === "07" ? nota : docType === "01" ? factura : { formaPago: { tipo: "Contado" } };
  return {
    docType, title: docTitle(docType), number: `${docType === "03" ? "B" : "F"}001-00000012`, issuerName: "BODEGA DOÑA ROSA E.I.R.L.", issuerRuc: "20123456789",
    issuerAddress: "AV. LOS ÁLAMOS 123 · LIMA - LIMA - SAN JUAN DE LURIGANCHO", date: emissionDateTime("2026-12-02T10:35:00-05:00"),
    customerName: docType === "03" ? "CLIENTES VARIOS" : "COMERCIAL SAC", customerDocType: docType === "03" ? "-" : "6", customerDoc: docType === "03" ? "" : "20654321987",
    currency: "PEN", lines: [{ qty: 2, unit: unitLabel("NIU"), description: "Inca Kola 500 ml", unitValue: 2.54 }],
    totals: totalRows({ gravadas: 101.69, igv: 18.31, icbper: 0.5, total: 120.5 }, 18), words: amountInWords("SON CIENTO VEINTE CON 50/100 SOLES"),
    payment: docType === "07" ? [] : paymentLines(payload, "PEN"), qr: sunatQr({ ruc: "20123456789", docType, series: "F001", correlative: 12, igv: 18.31, total: 120.5, date: "2026-12-02", customerDocType: "6", customerDoc: "20654321987", hash: "abc=" }),
    hash: "abc=", legal: legalLegend(docType), noteRef: docType === "07" ? noteReference(nota) : "", ...o,
  };
}

describe("Representación impresa SUNAT", () => {
  it("denominación y leyenda según el tipo (la nota de crédito ya no sale como boleta)", () => {
    expect(docTitle("01")).toBe("FACTURA ELECTRÓNICA");
    expect(docTitle("03")).toBe("BOLETA DE VENTA ELECTRÓNICA");
    expect(docTitle("07")).toBe("NOTA DE CRÉDITO ELECTRÓNICA");
    expect(docTitle("08")).toBe("NOTA DE DÉBITO ELECTRÓNICA");
    expect(legalLegend("07")).toBe("Representación impresa de la Nota de Crédito Electrónica. Consulte su validez en www.sunat.gob.pe");
  });
  it("fecha y hora de emisión, unidades y documentos en palabras", () => {
    expect(emissionDateTime("2026-12-02T10:35:00-05:00")).toBe("02/12/2026 10:35");
    expect(emissionDateTime("2026-12-02")).toBe("02/12/2026");
    expect(unitLabel("NIU")).toBe("UNIDAD");
    expect(unitLabel("KGM")).toBe("KILOGRAMO");
    expect(unitLabel("ZZ")).toBe("SERVICIO");
    expect(customerDocLabel("4")).toBe("CARNET DE EXTRANJERÍA");
  });
  it("crédito: monto neto pendiente y cada cuota con su vencimiento", () => {
    expect(paymentLines(factura, "PEN")).toEqual(["Crédito", "Monto neto pendiente de pago: S/ 120.50", "Cuota 001: S/ 120.50 · vence 30/12/2026"]);
    expect(paymentLines({ formaPago: { tipo: "Contado" } }, "PEN")).toEqual(["Contado"]);
  });
  it("los totales incluyen el ICBPER y suman el total", () => {
    const rows = totalRows({ gravadas: 101.69, igv: 18.31, icbper: 0.5, total: 120.5 }, 18);
    expect(rows.map(r => r.label)).toEqual(["Op. Gravada", "IGV (18%)", "ICBPER (impuesto a las bolsas)", "IMPORTE TOTAL"]);
    const parts = rows.filter(r => !r.strong).reduce((a, r) => a + r.value, 0);
    expect(Math.round(parts * 100) / 100).toBe(120.5);
  });
  it("nota de crédito: documento que modifica y motivo", () => {
    expect(noteReference(nota)).toBe("Documento que modifica: Factura F001-00000012 · Motivo (01): ANULACION DE LA OPERACION");
  });
  it("QR de 10 campos e importe en letras", () => {
    expect(sunatQr({ ruc: "20123456789", docType: "03", series: "B001", correlative: 7, igv: 1.53, total: 10, date: "2026-12-02T10:00", customerDocType: "1", customerDoc: "45678912", hash: "h=" }))
      .toBe("20123456789|03|B001|00000007|1.53|10.00|2026-12-02|1|45678912|h=");
    expect(amountInWords("SON DIEZ CON 00/100 SOLES")).toBe("SON: DIEZ CON 00/100 SOLES");
  });
  it("factura, boleta y nota de crédito completas: no falta ningún elemento", () => {
    expect(missingSunatElements(print("01"))).toEqual([]);
    expect(missingSunatElements(print("03"))).toEqual([]);
    expect(missingSunatElements(print("07"))).toEqual([]);
  });
  it("la lista detecta lo que falte", () => {
    expect(missingSunatElements(print("01", { customerDocType: "1", customerDoc: "45678912" }))).toContain("RUC del adquirente");
    expect(missingSunatElements(print("01", { payment: ["Crédito"] }))).toContain("crédito: monto pendiente y cuotas");
    expect(missingSunatElements(print("07", { noteRef: "" }))).toContain("documento que modifica y motivo");
    expect(missingSunatElements(print("03", { title: "BOLETA" }))).toContain("denominación del comprobante");
    expect(missingSunatElements(print("03", { qr: "a|b" }))).toContain("código QR");
    expect(missingSunatElements(print("03", { legal: "" }))).toContain("leyenda de representación impresa");
  });
});

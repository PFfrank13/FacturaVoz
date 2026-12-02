// Representación impresa SUNAT: mismos casos que backend/tests/fiscal-representation.test.ts, y además se revisan
// los datos REALES del PDF A4 y del ticket térmico que se imprimirían para una factura, una boleta y una nota.
import 'package:facturavoz/logic/sunat_print.dart';
import 'package:facturavoz/models.dart';
import 'package:facturavoz/services/pdf_builder.dart';
import 'package:facturavoz/services/print/ticket_printer.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> payload(String docType) => {
      'tipoDoc': docType,
      'fechaEmision': '2026-12-02T10:35:00-05:00',
      'tipoMoneda': 'PEN',
      if (docType == '01') 'formaPago': {'moneda': 'PEN', 'tipo': 'Credito', 'monto': 120.5},
      if (docType == '01') 'cuotas': [{'moneda': 'PEN', 'monto': 120.5, 'fechaPago': '2026-12-30T00:00:00-05:00'}],
      if (docType == '03') 'formaPago': {'tipo': 'Contado'},
      if (docType == '07') ...{'tipDocAfectado': '01', 'numDocfectado': 'F001-12', 'codMotivo': '01', 'desMotivo': 'ANULACION DE LA OPERACION'},
      'company': {
        'ruc': '20123456789', 'razonSocial': 'BODEGA DOÑA ROSA E.I.R.L.', 'nombreComercial': 'Bodega Rosa',
        'address': {'direccion': 'AV. LOS ÁLAMOS 123', 'distrito': 'SAN JUAN DE LURIGANCHO', 'provincia': 'LIMA', 'departamento': 'LIMA'},
      },
      'client': docType == '03'
          ? {'tipoDoc': '-', 'numDoc': '', 'rznSocial': 'CLIENTES VARIOS'}
          : {'tipoDoc': '6', 'numDoc': '20654321987', 'rznSocial': 'COMERCIAL SAC'},
      'icbper': 0.5,
      'details': [
        {'unidad': 'NIU', 'cantidad': 2, 'descripcion': 'Inca Kola 500 ml', 'mtoValorUnitario': 2.54, 'mtoValorVenta': 5.08, 'porcentajeIgv': 18, 'mtoPrecioUnitario': 3.0},
        {'unidad': 'NIU', 'cantidad': 1, 'descripcion': 'Bolsa plástica', 'mtoValorUnitario': 0.08, 'mtoValorVenta': 0.08, 'porcentajeIgv': 18, 'mtoPrecioUnitario': 0.6},
      ],
    };

FiscalDoc doc(String docType) => FiscalDoc(
      docType: docType, series: docType == '03' ? 'B001' : 'F001', correlative: 12, env: 'prod', status: 'accepted',
      legend: 'SON CIENTO VEINTE CON 50/100 SOLES', sunatCode: '0', sunatMessage: '', hash: 'abc=',
      payload: payload(docType), totals: {'gravadas': 101.69, 'igv': 18.31, 'icbper': 0.5, 'total': 120.5},
    );

void main() {
  test('denominación y leyenda según el tipo', () {
    expect(docTitle('01'), 'FACTURA ELECTRÓNICA');
    expect(docTitle('03'), 'BOLETA DE VENTA ELECTRÓNICA');
    expect(docTitle('07'), 'NOTA DE CRÉDITO ELECTRÓNICA');
    expect(docTitle('08'), 'NOTA DE DÉBITO ELECTRÓNICA');
    expect(legalLegend('07'), 'Representación impresa de la Nota de Crédito Electrónica. Consulte su validez en www.sunat.gob.pe');
  });

  test('fecha y hora, unidades y documentos en palabras', () {
    expect(emissionDateTime('2026-12-02T10:35:00-05:00'), '02/12/2026 10:35');
    expect(emissionDateTime('2026-12-02'), '02/12/2026');
    expect(unitLabel('NIU'), 'UNIDAD');
    expect(unitLabel('KGM'), 'KILOGRAMO');
    expect(unitLabel('ZZ'), 'SERVICIO');
    expect(customerDocLabel('4'), 'CARNET DE EXTRANJERÍA');
  });

  test('crédito: monto neto pendiente y cada cuota con su vencimiento', () {
    expect(paymentLines(payload('01'), 'PEN'), ['Crédito', 'Monto neto pendiente de pago: S/ 120.50', 'Cuota 001: S/ 120.50 · vence 30/12/2026']);
    expect(paymentLines(payload('03'), 'PEN'), ['Contado']);
  });

  test('los totales incluyen el ICBPER y suman el total', () {
    final rows = totalRows({'gravadas': 101.69, 'igv': 18.31, 'icbper': 0.5, 'total': 120.5}, 18);
    expect(rows.map((r) => r.$1), ['Op. Gravada', 'IGV (18%)', 'ICBPER (impuesto a las bolsas)', 'IMPORTE TOTAL']);
    final parts = rows.where((r) => !r.$3).fold(0.0, (a, r) => a + r.$2);
    expect((parts * 100).round() / 100, 120.5);
  });

  test('nota de crédito: documento que modifica y motivo', () {
    expect(noteReference(payload('07')), 'Documento que modifica: Factura F001-00000012 · Motivo (01): ANULACION DE LA OPERACION');
  });

  test('QR de 10 campos e importe en letras', () {
    expect(sunatQr(ruc: '20123456789', docType: '03', series: 'B001', correlative: 7, igv: 1.53, total: 10, date: '2026-12-02T10:00',
        customerDocType: '1', customerDoc: '45678912', hash: 'h='), '20123456789|03|B001|00000007|1.53|10.00|2026-12-02|1|45678912|h=');
    expect(amountInWords('SON DIEZ CON 00/100 SOLES'), 'SON: DIEZ CON 00/100 SOLES');
  });

  test('el PDF A4 de factura, boleta y nota de crédito tiene todo lo que exige SUNAT', () {
    expect(fiscalPdfMissing(doc('01')), isEmpty);
    expect(fiscalPdfMissing(doc('03')), isEmpty);
    expect(fiscalPdfMissing(doc('07')), isEmpty);
  });

  test('el ticket térmico de factura, boleta y nota de crédito también', () {
    expect(fiscalTicketMissing(doc('01')), isEmpty);
    expect(fiscalTicketMissing(doc('03')), isEmpty);
    expect(fiscalTicketMissing(doc('07')), isEmpty);
    final t = ticketFromFiscal(doc('01'));
    expect(t.totals.map((r) => r.$1), contains('ICBPER (impuesto a las bolsas)'));
    expect(t.paymentLines.last, 'Cuota 001: S/ 120.50 · vence 30/12/2026');
    expect(t.date, '02/12/2026 10:35');
    expect(ticketFromFiscal(doc('07')).title, 'NOTA DE CRÉDITO ELECTRÓNICA');
  });

  test('la lista detecta lo que falte', () {
    final f = doc('01');
    final broken = FiscalDoc(docType: '01', series: 'F001', correlative: 12, env: 'prod', status: 'accepted', legend: '', sunatCode: '', sunatMessage: '', hash: '',
      payload: {...f.payload, 'client': {'tipoDoc': '1', 'numDoc': '45678912', 'rznSocial': 'Ana'}, 'cuotas': const []}, totals: f.totals);
    final missing = fiscalPdfMissing(broken);
    expect(missing, containsAll(['RUC del adquirente', 'importe en letras', 'valor resumen', 'crédito: monto pendiente y cuotas']));
  });
}

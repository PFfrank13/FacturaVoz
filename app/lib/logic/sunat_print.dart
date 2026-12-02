// Representación impresa SUNAT (v3.10.2): lo que debe mostrar un comprobante electrónico impreso, armado SOLO con lo
// enviado a SUNAT. Mismas reglas y textos que la web (backend/src/lib/fiscal/representation.ts); se prueban igual.
//
// Base: R. de Superintendencia N.° 097-2012/SUNAT (SEE del contribuyente) y sus anexos — representación impresa de
// factura, boleta y notas; Anexo N.° 6 num. 6.4 (QR de 10 campos, corrección Q); R.S. 193-2020/SUNAT (forma de pago:
// Contado / Crédito, monto neto pendiente de pago, cuotas con fecha de vencimiento).

const docTitles = <String, String>{
  '01': 'FACTURA ELECTRÓNICA',
  '03': 'BOLETA DE VENTA ELECTRÓNICA',
  '07': 'NOTA DE CRÉDITO ELECTRÓNICA',
  '08': 'NOTA DE DÉBITO ELECTRÓNICA',
};
const _legalNames = <String, String>{
  '01': 'Factura Electrónica', '03': 'Boleta de Venta Electrónica', '07': 'Nota de Crédito Electrónica', '08': 'Nota de Débito Electrónica',
};

String docTitle(String docType) => docTitles[docType] ?? docTitles['03']!;

/// Leyenda obligatoria: «Representación impresa de la …» y dónde consultarla.
String legalLegend(String docType) =>
    'Representación impresa de la ${_legalNames[docType] ?? _legalNames['03']}. Consulte su validez en www.sunat.gob.pe';

/// Tipo de documento del cliente (catálogo 06), como se imprime.
const customerDocLabels = <String, String>{'6': 'RUC', '1': 'DNI', '4': 'CARNET DE EXTRANJERÍA', '7': 'PASAPORTE', '0': 'DOC. TRIB. NO DOM.', 'A': 'CÉDULA DIPLOMÁTICA'};
String customerDocLabel(String tipoDoc) => customerDocLabels[tipoDoc] ?? 'DOCUMENTO';

/// Unidad de medida (catálogo 03) en palabras: «NIU» no le dice nada al cliente.
const _unitNames = <String, String>{'NIU': 'UNIDAD', 'ZZ': 'SERVICIO', 'KGM': 'KILOGRAMO', 'LTR': 'LITRO', 'MTR': 'METRO', 'BX': 'CAJA', 'PK': 'PAQUETE', 'GRM': 'GRAMO'};
String unitLabel(String code) => _unitNames[code] ?? code;

/// dd/mm/aaaa desde «aaaa-mm-dd…».
String sunatDate(String iso) {
  final d = (iso.length >= 10 ? iso.substring(0, 10) : iso).split('-');
  return d.length == 3 ? '${d[2]}/${d[1]}/${d[0]}' : iso;
}

/// Fecha y hora de emisión como se envió («2026-12-02T10:35:00-05:00» → «02/12/2026 10:35»).
String emissionDateTime(String fechaEmision) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2}))?').firstMatch(fechaEmision);
  if (m == null) return fechaEmision;
  return '${m[3]}/${m[2]}/${m[1]}${m[4] != null ? ' ${m[4]}:${m[5]}' : ''}';
}

String _money(double v, String currency) => '${currency == 'USD' ? 'US\$' : currency == 'EUR' ? '€' : 'S/'} ${v.toStringAsFixed(2)}';
double _n(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
Map<String, dynamic> _m(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

/// Forma de pago tal como se envió: «Contado», o «Crédito» con el monto neto pendiente de pago y cada cuota con su
/// fecha de vencimiento (obligatorio en facturas a crédito desde la R.S. 193-2020/SUNAT).
List<String> paymentLines(Map<String, dynamic> payload, String currency) {
  final fp = _m(payload['formaPago']);
  if (fp['tipo'] != 'Credito') return const ['Contado'];
  final cuotas = ((payload['cuotas'] ?? const []) as List).map(_m).toList();
  final pending = fp['monto'] != null ? _n(fp['monto']) : cuotas.fold(0.0, (a, c) => a + _n(c['monto']));
  return [
    'Crédito',
    'Monto neto pendiente de pago: ${_money(pending, currency)}',
    for (final (i, c) in cuotas.indexed)
      'Cuota ${(i + 1).toString().padLeft(3, '0')}: ${_money(_n(c['monto']), currency)} · vence ${sunatDate('${c['fechaPago'] ?? ''}')}',
  ];
}

/// Notas de crédito/débito: el documento que modifica y el motivo (tipo de nota, catálogo 09/10).
String noteReference(Map<String, dynamic> payload) {
  final ref = '${payload['numDocfectado'] ?? ''}';
  if (ref.isEmpty) return '';
  final parts = ref.split('-');
  final shown = parts.length == 2 && RegExp(r'^\d+$').hasMatch(parts[1]) ? '${parts[0]}-${parts[1].padLeft(8, '0')}' : ref;
  final kind = payload['tipDocAfectado'] == '01' ? 'Factura' : payload['tipDocAfectado'] == '03' ? 'Boleta' : 'Comprobante';
  final code = payload['codMotivo'] == null ? '' : ' (${payload['codMotivo']})';
  return 'Documento que modifica: $kind $shown · Motivo$code: ${payload['desMotivo'] ?? ''}';
}

/// «SON: CIEN CON 00/100 SOLES».
String amountInWords(String legend) =>
    legend.isEmpty ? '' : legend.startsWith('SON:') ? legend : 'SON: ${legend.replaceFirst(RegExp(r'^SON\s+'), '')}';

/// QR de la representación impresa (Anexo N.° 6, num. 6.4): RUC | TIPO | SERIE | NÚMERO | IGV | TOTAL | FECHA |
/// TIPO DOC ADQ. | NÚM. DOC ADQ. | VALOR RESUMEN — se imprime con corrección de errores nivel Q.
String sunatQr({required String ruc, required String docType, required String series, required int correlative, required double igv,
    required double total, required String date, required String customerDocType, required String customerDoc, required String hash}) =>
    [ruc, docType, series, correlative.toString().padLeft(8, '0'), igv.toStringAsFixed(2), total.toStringAsFixed(2),
      date.length >= 10 ? date.substring(0, 10) : date, customerDocType, customerDoc, hash].join('|');

/// Totales: todo lo que aplica, ICBPER (bolsas) incluido, para que siempre sume el importe total.
List<(String, double, bool)> totalRows(Map<String, dynamic> totals, double rate) {
  final icbper = _n(totals['icbper']);
  final r = rate == rate.roundToDouble() ? rate.toStringAsFixed(0) : rate.toString();
  return [
    if (_n(totals['gravadas']) > 0) ('Op. Gravada', _n(totals['gravadas']), false),
    if (_n(totals['exoneradas']) > 0) ('Op. Exonerada', _n(totals['exoneradas']), false),
    if (_n(totals['inafectas']) > 0) ('Op. Inafecta', _n(totals['inafectas']), false),
    ('IGV ($r%)', _n(totals['igv']), false),
    if (icbper > 0) ('ICBPER (impuesto a las bolsas)', icbper, false),
    ('IMPORTE TOTAL', _n(totals['total']), true),
  ];
}

/// Lo que muestra un comprobante impreso, reducido a lo que SUNAT exige (para la lista de verificación).
class SunatPrint {
  const SunatPrint({
    required this.docType, required this.title, required this.number, required this.issuerName, required this.issuerRuc,
    required this.issuerAddress, required this.date, required this.customerName, required this.customerDocType, required this.customerDoc,
    required this.currency, required this.lines, required this.totals, required this.words, required this.payment, this.qr,
    required this.hash, required this.legal, this.noteRef = '',
  });
  final String docType, title, number, issuerName, issuerRuc, issuerAddress, date, customerName, customerDocType, customerDoc, currency;
  final List<({double qty, String unit, String description})> lines;
  final List<(String, double, bool)> totals;
  final String words;
  final List<String> payment;
  final String? qr;
  final String hash, legal, noteRef;
}

/// Lo que falta de lo exigido (vacío = completo). La usan las pruebas de cada formato (A4 y ticket).
List<String> missingSunatElements(SunatPrint p) {
  final out = <String>[];
  if (!docTitles.containsKey(p.docType) || p.title != docTitles[p.docType]) out.add('denominación del comprobante');
  if (p.issuerName.trim().isEmpty) out.add('razón social del emisor');
  if (!RegExp(r'^\d{11}$').hasMatch(p.issuerRuc)) out.add('RUC del emisor');
  if (p.issuerAddress.trim().isEmpty) out.add('domicilio fiscal');
  if (!RegExp(r'^[FBE][A-Z0-9]{3}-\d{8}$').hasMatch(p.number)) out.add('serie y número');
  if (!RegExp(r'^\d{2}/\d{2}/\d{4}').hasMatch(p.date)) out.add('fecha de emisión');
  if (p.customerName.trim().isEmpty) out.add('nombre o razón social del adquirente');
  if (p.docType == '01' && !(p.customerDocType == '6' && RegExp(r'^\d{11}$').hasMatch(p.customerDoc))) out.add('RUC del adquirente');
  if (p.currency.isEmpty) out.add('moneda');
  if (p.lines.isEmpty || p.lines.any((l) => !(l.qty > 0) || l.unit.isEmpty || l.description.trim().isEmpty)) out.add('detalle: cantidad, unidad y descripción');
  if (!p.totals.any((t) => t.$1.startsWith('IGV'))) out.add('IGV');
  if (!p.totals.any((t) => t.$1 == 'IMPORTE TOTAL')) out.add('importe total');
  if (!p.words.startsWith('SON:')) out.add('importe en letras');
  if ((p.docType == '01' || p.docType == '03') && p.payment.isEmpty) out.add('forma de pago');
  if (p.payment.isNotEmpty && p.payment.first == 'Crédito' &&
      (!p.payment.any((l) => l.startsWith('Monto neto pendiente')) || !p.payment.any((l) => l.startsWith('Cuota')))) {
    out.add('crédito: monto pendiente y cuotas');
  }
  if ((p.docType == '07' || p.docType == '08') && !p.noteRef.startsWith('Documento que modifica')) out.add('documento que modifica y motivo');
  if (p.qr == null || p.qr!.split('|').length != 10) out.add('código QR');
  if (p.hash.isEmpty) out.add('valor resumen');
  if (!p.legal.startsWith('Representación impresa de la')) out.add('leyenda de representación impresa');
  return out;
}

// Lotes con vencimiento y mermas con motivo (v3.6). Misma base que el ERP web: lot_status, record_loss,
// product_lot_add/remove. Investigación: docs/INVESTIGACION_RETAIL.md, filas 3 y 4.
import 'package:supabase_flutter/supabase_flutter.dart';

import 'repo.dart';
import '../logic/shrink.dart' show ShrinkRow;
import '../errors.dart';

const lossReasons = <String, String>{
  'vencido': 'Vencido',
  'danado': 'Roto / Dañado',
  'robo': 'Robo / Extravío',
  'consumo': 'Consumo interno',
  'canje': 'Devuelto al proveedor',
  'otro': 'Otro motivo',
};

/// Los motivos que se eligen al registrar una merma (v3.10.1, iguales en la app y la web). «Devuelto al proveedor» y
/// «Otro motivo» siguen existiendo solo para leer las mermas antiguas.
const registrableReasons = ['vencido', 'danado', 'robo', 'consumo'];

/// Qué significa cada motivo, en palabras del dueño (v3.10). Mismo texto que la web (lib/erp/lots.ts).
const lossReasonHints = <String, String>{
  'vencido': 'Pasó su fecha de vencimiento',
  'danado': 'Se rompió, se malogró o se derramó',
  'robo': 'No está y no se vendió',
  'consumo': 'Lo usaste tú o tu personal',
  'canje': 'Se lo devolviste a tu proveedor',
  'otro': 'Escribe cuál en la nota',
};

/// Explicación corta de qué es una merma (misma frase en la app y la web).
const lossExplainer = 'Una merma es mercadería que ya no vas a vender: se venció, se rompió, se perdió o la usaste en el negocio. '
    'Al registrarla, tu stock queda cuadrado y sabes cuánto dinero se fue.';

/// Una merma ya registrada (tabla stock_losses).
class LossEntry {
  const LossEntry({required this.id, required this.productName, required this.quantity, required this.reason, this.note, this.unitCost, required this.createdAt});
  final String id;
  final String productName;
  final double quantity;
  final String reason;
  final String? note;
  final double? unitCost;
  final DateTime createdAt;

  /// Dinero perdido (cantidad × costo); null si el producto no tenía costo.
  double? get value => unitCost == null ? null : quantity * unitCost!;

  factory LossEntry.fromJson(Map<String, dynamic> j) {
    final p = j['product'];
    final product = p is List ? (p.isEmpty ? null : p.first) : p;
    return LossEntry(
      id: j['id'] as String,
      productName: ((product as Map?)?['name'] ?? 'Producto') as String,
      quantity: (j['quantity'] as num).toDouble(),
      reason: (j['reason'] ?? 'otro') as String,
      note: j['note'] as String?,
      unitCost: (j['unit_cost'] as num?)?.toDouble(),
      createdAt: DateTime.parse(j['created_at'] as String),
    );
  }
}

/// Total del mes y por motivo (de mayor a menor), y cuántas mermas no tienen costo. Igual que summarizeLosses de la web.
({double total, List<({String reason, double value, int count})> byReason, int uncosted}) summarizeLosses(List<LossEntry> rows) {
  final by = <String, ({double value, int count})>{};
  var total = 0.0;
  var uncosted = 0;
  for (final r in rows) {
    final v = r.value ?? 0;
    if (r.value == null) uncosted++;
    total += v;
    final cur = by[r.reason] ?? (value: 0.0, count: 0);
    by[r.reason] = (value: cur.value + v, count: cur.count + 1);
  }
  final list = [for (final e in by.entries) (reason: e.key, value: (e.value.value * 100).round() / 100, count: e.value.count)]
    ..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : b.count.compareTo(a.count));
  return (total: (total * 100).round() / 100, byReason: list, uncosted: uncosted);
}

/// Inicio del mes en Lima (UTC−5), como la web: '2026-12-01T05:00:00Z'.
String limaMonthStartIso(DateTime nowUtc) {
  final lima = nowUtc.toUtc().subtract(const Duration(hours: 5));
  return '${lima.year.toString().padLeft(4, '0')}-${lima.month.toString().padLeft(2, '0')}-01T05:00:00Z';
}

class LotStatus {
  const LotStatus({
    required this.lotId, required this.productId, required this.productName, required this.unit, this.lotCode,
    required this.expiresOn, required this.quantity, required this.remaining, required this.daysLeft,
    this.unitCost, this.unitPrice,
  });
  final String lotId;
  final String productId;
  final String productName;
  final String unit;
  final String? lotCode;
  final DateTime expiresOn;
  final double quantity;
  final double remaining;
  final int daysLeft;
  final double? unitCost;
  final double? unitPrice;

  factory LotStatus.fromJson(Map<String, dynamic> j) => LotStatus(
        lotId: j['lot_id'] as String,
        productId: j['product_id'] as String,
        productName: (j['product_name'] ?? '') as String,
        unit: (j['unit'] ?? 'NIU') as String,
        lotCode: j['lot_code'] as String?,
        expiresOn: DateTime.parse(j['expires_on'] as String),
        quantity: (j['quantity'] as num).toDouble(),
        remaining: (j['remaining'] as num).toDouble(),
        daysLeft: (j['days_left'] as num).toInt(),
        unitCost: (j['unit_cost'] as num?)?.toDouble(),
        unitPrice: (j['unit_price'] as num?)?.toDouble(),
      );
}

/// vencido · semana (≤ 7 días) · mes (≤ 30) · ok.
String expiryBucket(int daysLeft) => daysLeft < 0 ? 'vencido' : daysLeft <= 7 ? 'semana' : daysLeft <= 30 ? 'mes' : 'ok';

/// Rebaja sugerida cerca del vencimiento: 30 % en los últimos 3 días, 15 % en la semana, nunca bajo costo + 2 %.
/// Igual que el ERP web (lib/erp/lots.ts). null si no hace falta.
double? suggestedPrice(double? price, double? cost, int daysLeft) {
  if (price == null || price <= 0 || daysLeft < 0 || daysLeft > 7) return null;
  final off = daysLeft <= 3 ? 0.3 : 0.15;
  final floor = cost != null && cost > 0 ? cost * 1.02 : 0.0;
  final v = (price * (1 - off)) > floor ? price * (1 - off) : floor;
  return v < price - 0.004 ? (v * 10).round() / 10 : null;
}

/// Primer problema de una merma, en palabras del dueño, o null.
String? lossProblem(double? quantity, String reason, String note, double? stock) {
  if (stock == null) return 'Este producto no controla stock: actívalo primero.';
  if (quantity == null || quantity <= 0 || (quantity * 100 - (quantity * 100).round()).abs() > 1e-6) {
    return 'Escribe una cantidad mayor que cero, con hasta 2 decimales.';
  }
  if (quantity > stock) return 'No puede ser mayor al stock disponible (${stock.toStringAsFixed(stock == stock.roundToDouble() ? 0 : 2)}). La merma no puede superar el stock actual.';
  if (!lossReasons.containsKey(reason)) return 'Elige el motivo de la merma.';
  if (reason == 'otro' && note.trim().isEmpty) return 'Escribe el motivo de la merma.';
  if (note.trim().length > 200) return 'La nota admite hasta 200 caracteres.';
  return null;
}

/// Lotes con stock, lo más urgente primero.
List<LotStatus> activeLots(List<LotStatus> lots) =>
    lots.where((l) => l.remaining > 0).toList()..sort((a, b) => a.daysLeft != b.daysLeft ? a.daysLeft.compareTo(b.daysLeft) : a.productName.compareTo(b.productName));

class StockLotsRepo {
  StockLotsRepo._();
  static SupabaseClient get _db => Supabase.instance.client;
  static String get _org {
    final org = Repo.activeOrgId;
    if (org == null) throw AppException('Selecciona una empresa.');
    return org;
  }

  static Future<List<LotStatus>> status() async {
    final rows = await _db.rpc('lot_status', params: {'p_org': _org});
    return [for (final r in rows as List) LotStatus.fromJson(Map<String, dynamic>.from(r as Map))];
  }

  /// Merma idempotente: el mismo [requestId] nunca descuenta dos veces. Devuelve el stock que queda.
  static Future<double> recordLoss({
    required String requestId, required String productId, required double quantity, required String reason,
    String? lotId, String? note,
  }) async {
    final rows = await _db.rpc('record_loss', params: {
      'p_org': _org, 'p_request_id': requestId, 'p_product': productId,
      'p_quantity': double.parse(quantity.toStringAsFixed(2)), 'p_reason': reason,
      'p_lot': lotId, 'p_note': (note == null || note.trim().isEmpty) ? null : note.trim(),
    });
    final row = (rows as List).isEmpty ? null : Map<String, dynamic>.from(rows.first as Map);
    return ((row?['stock_after'] ?? 0) as num).toDouble();
  }

  /// Mermas de este mes (las más recientes primero).
  static Future<List<LossEntry>> lossesThisMonth() async {
    final rows = await _db.from('stock_losses')
        .select('id, quantity, reason, note, unit_cost, created_at, product:products(name)')
        .eq('org_id', _org).gte('created_at', limaMonthStartIso(DateTime.now().toUtc()))
        .order('created_at', ascending: false).limit(300);
    return [for (final r in rows as List) LossEntry.fromJson(Map<String, dynamic>.from(r as Map))];
  }

  /// Mermas desde [sinceIso] con producto, categoría y quién la registró (para el módulo completo de mermas).
  static Future<List<ShrinkRow>> shrinkRows({required String sinceIso}) async {
    final res = await Future.wait<dynamic>([
      _db.from('stock_losses')
          .select('id, product_id, quantity, reason, note, unit_cost, created_at, user_id, product:products(name, category)')
          .eq('org_id', _org).gte('created_at', sinceIso).order('created_at', ascending: false).limit(3000),
      _db.from('organization_members').select('user_id, display_name').eq('org_id', _org).then((v) => v, onError: (Object _) => const []),
    ]);
    final names = <String, String>{
      for (final m in res[1] as List)
        if ((m as Map)['user_id'] != null) m['user_id'] as String: ((m['display_name'] ?? '') as String),
    };
    return [for (final r in res[0] as List) ShrinkRow.fromJson(Map<String, dynamic>.from(r as Map), names: names)];
  }

  static Future<void> addLot({required String productId, required DateTime expiresOn, required double quantity, String? code}) async {
    await _db.rpc('product_lot_add', params: {
      'p_org': _org, 'p_product': productId, 'p_expires': isoDate(expiresOn),
      'p_quantity': double.parse(quantity.toStringAsFixed(2)), 'p_code': (code == null || code.trim().isEmpty) ? null : code.trim(),
    });
  }

  static Future<void> removeLot(String lotId) async {
    await _db.rpc('product_lot_remove', params: {'p_org': _org, 'p_lot': lotId});
  }
}

String isoDate(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

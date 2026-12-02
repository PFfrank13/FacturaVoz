// Mermas completas (v3.10): resumen, análisis, plan anti-mermas y control. Lógica pura.
// Mismas reglas, umbrales y textos que la web (backend/src/lib/erp/shrink.ts); las dos se prueban con los mismos casos.
//
// Planes (los decide el Hub con las llaves que ya envía):
//   · Básico (stock): registrar, resumen del mes, historial, por vencer.
//   · Pro (copiloto): + análisis de 6 meses y por categoría, y el Plan anti-mermas (qué hacer, por producto y en soles).
//   · Empresa (antifraude): + control por persona y horario, y mermas para revisar.
import 'dart:math' as math;

import '../services/stock_lots.dart' show LotStatus, lossReasons;

class ShrinkRow {
  const ShrinkRow({
    required this.id, required this.productId, required this.productName, this.category, required this.quantity,
    required this.reason, this.unitCost, required this.createdAt, this.userId, this.userName, this.note,
  });
  final String id;
  final String productId;
  final String productName;
  final String? category;
  final double quantity;
  final String reason;
  final double? unitCost;
  final DateTime createdAt; // UTC
  final String? userId;
  final String? userName;
  final String? note;

  /// Lee una fila de stock_losses con product:products(name, category).
  factory ShrinkRow.fromJson(Map<String, dynamic> j, {Map<String, String> names = const {}}) {
    final p = j['product'];
    final product = (p is List ? (p.isEmpty ? null : p.first) : p) as Map?;
    final uid = j['user_id'] as String?;
    return ShrinkRow(
      id: j['id'] as String,
      productId: (j['product_id'] ?? '') as String,
      productName: (product?['name'] ?? 'Producto') as String,
      category: product?['category'] as String?,
      quantity: (j['quantity'] as num).toDouble(),
      reason: (j['reason'] ?? 'otro') as String,
      unitCost: (j['unit_cost'] as num?)?.toDouble(),
      createdAt: DateTime.parse(j['created_at'] as String).toUtc(),
      userId: uid,
      userName: uid == null ? null : names[uid],
      note: j['note'] as String?,
    );
  }
}

double _r2(double n) => (n * 100).round() / 100;

/// Plata perdida: cantidad × costo (0 si el producto no tenía costo).
double lossValue(ShrinkRow r) => r.unitCost == null ? 0 : _r2(r.quantity * r.unitCost!);

DateTime _lima(DateTime utc) => utc.toUtc().subtract(const Duration(hours: 5));

/// 'AAAA-MM' en Lima (UTC−5).
String limaMonth(DateTime utc) {
  final d = _lima(utc);
  return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';
}

int limaHour(DateTime utc) => _lima(utc).hour;

/// 0 = lunes … 6 = domingo, en Lima.
int limaWeekday(DateTime utc) => _lima(utc).weekday - 1;

const _monthNames = ['ene.', 'feb.', 'mar.', 'abr.', 'may.', 'jun.', 'jul.', 'ago.', 'set.', 'oct.', 'nov.', 'dic.'];
String monthLabel(String ym) => '${_monthNames[int.parse(ym.substring(5, 7)) - 1]} ${ym.substring(2, 4)}';

/// Los últimos [n] meses hasta el actual (el más antiguo primero), en Lima.
List<String> lastMonths(DateTime nowUtc, int n) {
  final cur = limaMonth(nowUtc);
  final y = int.parse(cur.substring(0, 4)), m = int.parse(cur.substring(5, 7));
  return [
    for (var i = n - 1; i >= 0; i--)
      () {
        final d = DateTime.utc(y, m - i, 1);
        return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';
      }(),
  ];
}

/// Qué tan sana está la merma como % de las ventas: menos de 1 % bien; 1–2 % atención; más de 2 % se está yendo plata.
String? shrinkLevel(double? sharePct) => sharePct == null ? null : sharePct < 1 ? 'ok' : sharePct < 2 ? 'atencion' : 'alto';
const levelText = {'ok': 'Bien controlada', 'atencion': 'Atención: está subiendo', 'alto': 'Alta: estás perdiendo plata'};

class ShrinkGroup {
  ShrinkGroup(this.key, this.name);
  final String key;
  final String name;
  double value = 0;
  double quantity = 0;
  int count = 0;
}

class ShrinkOverview {
  const ShrinkOverview({
    required this.month, required this.total, required this.count, required this.uncosted, required this.lastTotal,
    required this.lastCount, this.change, this.share, this.lastShare, this.level, required this.byReason,
    required this.topProducts, required this.byCategory, required this.trend,
  });
  final String month;
  final double total;
  final int count;
  final int uncosted;
  final double lastTotal;
  final int lastCount;
  final int? change;
  final double? share;
  final double? lastShare;
  final String? level;
  final List<ShrinkGroup> byReason;
  final List<ShrinkGroup> topProducts;
  final List<ShrinkGroup> byCategory;
  final List<({String month, String label, double total, int count})> trend;
}

List<ShrinkGroup> _group(Iterable<ShrinkRow> list, String Function(ShrinkRow) key, String Function(ShrinkRow) name) {
  final m = <String, ShrinkGroup>{};
  for (final r in list) {
    final g = m.putIfAbsent(key(r), () => ShrinkGroup(key(r), name(r)));
    g.value = _r2(g.value + lossValue(r));
    g.quantity = _r2(g.quantity + r.quantity);
    g.count++;
  }
  return m.values.toList()
    ..sort((a, b) {
      final v = b.value.compareTo(a.value);
      if (v != 0) return v;
      final q = b.quantity.compareTo(a.quantity);
      return q != 0 ? q : a.name.compareTo(b.name);
    });
}

/// Todo lo que muestra el «Resumen». [salesThisMonth]/[salesLastMonth]: ventas del mes (null si la persona no las ve).
ShrinkOverview shrinkOverview(List<ShrinkRow> rows, DateTime nowUtc, {double? salesThisMonth, double? salesLastMonth}) {
  final months = lastMonths(nowUtc, 2);
  final cur = rows.where((r) => limaMonth(r.createdAt) == months[1]).toList();
  final prev = rows.where((r) => limaMonth(r.createdAt) == months[0]).toList();
  final total = _r2(cur.fold(0.0, (a, r) => a + lossValue(r)));
  final lastTotal = _r2(prev.fold(0.0, (a, r) => a + lossValue(r)));
  final share = salesThisMonth != null && salesThisMonth > 0 ? (total / salesThisMonth * 1000).round() / 10 : null;
  final lastShare = salesLastMonth != null && salesLastMonth > 0 ? (lastTotal / salesLastMonth * 1000).round() / 10 : null;
  return ShrinkOverview(
    month: months[1], total: total, count: cur.length, uncosted: cur.where((r) => r.unitCost == null).length,
    lastTotal: lastTotal, lastCount: prev.length,
    change: lastTotal > 0 ? ((total - lastTotal) / lastTotal * 100).round() : null,
    share: share, lastShare: lastShare, level: shrinkLevel(share),
    byReason: _group(cur, (r) => r.reason, (r) => lossReasons[r.reason] ?? r.reason),
    topProducts: _group(cur, (r) => r.productId, (r) => r.productName).take(5).toList(),
    byCategory: _group(cur, (r) => (r.category ?? '').trim().toLowerCase().isEmpty ? '~' : (r.category ?? '').trim().toLowerCase(),
        (r) => (r.category ?? '').trim().isEmpty ? 'Sin categoría' : r.category!.trim()),
    trend: [
      for (final ym in lastMonths(nowUtc, 6))
        () {
          final list = rows.where((r) => limaMonth(r.createdAt) == ym);
          return (month: ym, label: monthLabel(ym), total: _r2(list.fold(0.0, (a, r) => a + lossValue(r))), count: list.length);
        }(),
    ],
  );
}

/// Productos que se malogran: su fecha de vencimiento importa (por categoría o nombre). Mismo patrón que la web.
final perishablePattern = RegExp(r'\b(lacteos?|leches?|yogurt?|quesos?|mantequilla|panaderia|pan|panes|keke|tortas?|embutidos?|jamon(ada)?|hot ?dog|salchichas?|huevos?|pollos?|carnes?|pescados?|frutas?|verduras?|refrigerados?|helados?)\b');

String _plain(String s) {
  const from = 'áàäâéèëêíìïîóòöôúùüûñÁÀÄÂÉÈËÊÍÌÏÎÓÒÖÔÚÙÜÛÑ';
  const to = 'aaaaeeeeiiiioooouuuunAAAAEEEEIIIIOOOOUUUUN';
  final b = StringBuffer();
  for (final ch in s.split('')) {
    final i = from.indexOf(ch);
    b.write(i < 0 ? ch : to[i]);
  }
  return b.toString().toLowerCase();
}

bool isPerishable(String name, String? category) => perishablePattern.hasMatch(_plain('${category ?? ''} $name'));

class PlanProduct {
  const PlanProduct({required this.id, required this.name, this.category, this.stock, this.unitCost});
  final String id;
  final String name;
  final String? category;
  final double? stock;
  final double? unitCost;
}

class PlanAction {
  const PlanAction({required this.id, required this.kind, required this.priority, required this.title, required this.detail, required this.impact, this.productId});
  final String id;
  /// vencido · vence · sobrecompra · faltantes · danados · consumo · sincosto · sinfechas · parado
  final String kind;
  final int priority; // 1 urgente · 2 esta semana · 3 cuando puedas
  final String title;
  final String detail;
  final double impact;
  final String? productId;
}

/// El plan anti-mermas: cosas concretas para hacer esta semana, lo más urgente y lo que más plata cuesta primero.
/// [losses] = últimos 90 días; [perDay] = unidades vendidas por día (30 días); [withLots] = productos con fechas.
List<PlanAction> antiShrinkPlan({
  required List<ShrinkRow> losses, required List<LotStatus> lots, required Map<String, double> perDay,
  required List<PlanProduct> products, required Set<String> withLots,
}) {
  final out = <PlanAction>[];
  String money(double v) => 'S/ ${v.toStringAsFixed(2)}';
  String q(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
  // 1) Lo vencido y lo que vence esta semana (la plata sigue en el anaquel).
  for (final l in lots) {
    final left = l.remaining, days = l.daysLeft;
    if (!(left > 0) || days > 7) continue;
    final cost = _r2(left * (l.unitCost ?? l.unitPrice ?? 0));
    if (days < 0) {
      out.add(PlanAction(id: 'vencido-${l.lotId}', kind: 'vencido', priority: 1, productId: l.productId, impact: cost,
        title: 'Retira hoy ${q(left)} de ${l.productName}',
        detail: 'Ya venció: sácalo del anaquel y regístralo como merma «Vencido» para que tu stock cuadre.'));
    } else {
      final price = l.unitPrice;
      final off = days <= 3 ? 0.3 : 0.15;
      final floor = l.unitCost != null && l.unitCost! > 0 ? l.unitCost! * 1.02 : 0.0;
      final offer = price != null && price > 0 ? (math.max(price * (1 - off), floor) * 10).round() / 10 : null;
      out.add(PlanAction(id: 'vence-${l.lotId}', kind: 'vence', priority: days <= 3 ? 1 : 2, productId: l.productId, impact: cost,
        title: '${l.productName}: vence ${days == 0 ? 'hoy' : days == 1 ? 'mañana' : 'en $days días'} (${q(left)} u.)',
        detail: '${offer != null && offer < price! ? 'Rebájalo a ${money(offer)} y ' : ''}ponlo adelante, a la vista: lo que vence primero se vende primero.'));
    }
  }
  // Por producto en 90 días.
  final per = <String, ({String name, Map<String, ({int count, double quantity, double value})> byReason})>{};
  for (final r in losses) {
    final p = per.putIfAbsent(r.productId, () => (name: r.productName, byReason: <String, ({int count, double quantity, double value})>{}));
    final g = p.byReason[r.reason] ?? (count: 0, quantity: 0.0, value: 0.0);
    p.byReason[r.reason] = (count: g.count + 1, quantity: _r2(g.quantity + r.quantity), value: _r2(g.value + lossValue(r)));
  }
  for (final e in per.entries) {
    final id = e.key, p = e.value;
    // 2) Compras de más: se sigue venciendo.
    final exp = p.byReason['vencido'];
    if (exp != null) {
      final v = perDay[id] ?? 0;
      final week = (v * 7).ceil();
      out.add(PlanAction(id: 'sobrecompra-$id', kind: 'sobrecompra', priority: exp.value >= 30 || exp.count >= 3 ? 1 : 2, productId: id, impact: exp.value,
        title: '${p.name}: se te vence porque compras de más',
        detail: v > 0 ? 'Vendes unas $week por semana. Compra como máximo $week a la vez y pide más seguido, en vez de mucho de golpe.'
            : 'Casi no se vende: no vuelvas a comprar hasta terminar lo que tienes, o deja de traerlo.'));
    }
    // 3) Faltantes que se repiten (robo o ventas sin registrar).
    final gone = p.byReason['robo'];
    if (gone != null && gone.count >= 2) {
      out.add(PlanAction(id: 'faltantes-$id', kind: 'faltantes', priority: gone.count >= 3 ? 1 : 2, productId: id, impact: gone.value,
        title: '${p.name}: faltó ${gone.count} veces',
        detail: 'Cuéntalo todos los días al cerrar y guárdalo a la vista de la caja o detrás del mostrador. Si falta otra vez, revisa quién estaba de turno.'));
    }
    // 4) Daños que se repiten.
    final broken = p.byReason['danado'];
    if (broken != null && broken.count >= 2) {
      out.add(PlanAction(id: 'danados-$id', kind: 'danados', priority: 2, productId: id, impact: broken.value,
        title: '${p.name}: se dañó ${broken.count} veces',
        detail: 'Revísalo al recibirlo y si llega dañado devuélvelo al proveedor en ese momento. Cambia dónde lo guardas (lejos del paso, del sol o de la humedad).'));
    }
  }
  // 5) Consumo del negocio que se come el margen.
  final total = losses.fold(0.0, (a, r) => a + lossValue(r));
  final use = losses.where((r) => r.reason == 'consumo').fold(0.0, (a, r) => a + lossValue(r));
  if (use > 0 && total > 0 && use / total >= 0.2) {
    out.add(PlanAction(id: 'consumo', kind: 'consumo', priority: 3, impact: _r2(use),
      title: 'El consumo del negocio es el ${(use / total * 100).round()} % de tus mermas',
      detail: 'Fija un tope al mes para lo que se consume en el negocio y anótalo siempre: lo que no se anota parece robo.'));
  }
  // 6) Mermas sin costo: no se pueden medir.
  final noCost = {for (final r in losses) if (r.unitCost == null) r.productId};
  if (noCost.isNotEmpty) {
    out.add(PlanAction(id: 'sincosto', kind: 'sincosto', priority: 3, impact: 0,
      title: '${noCost.length} ${noCost.length == 1 ? 'producto con mermas no tiene' : 'productos con mermas no tienen'} costo',
      detail: 'Pon el costo de compra en su ficha: así sabes cuánta plata pierdes de verdad.'));
  }
  // 7) Perecibles sin fecha de vencimiento: nadie te va a avisar.
  final blind = products.where((p) => (p.stock ?? 0) > 0 && !withLots.contains(p.id) && isPerishable(p.name, p.category)).toList();
  if (blind.isNotEmpty) {
    out.add(PlanAction(id: 'sinfechas', kind: 'sinfechas', priority: 2,
      impact: _r2(blind.fold(0.0, (a, p) => a + (p.stock ?? 0) * (p.unitCost ?? 0))),
      title: '${blind.length} ${blind.length == 1 ? 'producto perecible no tiene' : 'productos perecibles no tienen'} fecha de vencimiento',
      detail: 'Anota la fecha al recibirlos (${blind.take(3).map((p) => p.name).join(', ')}${blind.length > 3 ? '…' : ''}) y te avisamos antes de que se venzan.'));
  }
  // 8) Stock que no se mueve: la merma de mañana.
  final idle = [
    for (final p in products)
      if ((p.stock ?? 0) > 0 && (perDay[p.id] ?? 0) == 0 && (p.unitCost ?? 0) > 0) (p: p, value: _r2((p.stock ?? 0) * (p.unitCost ?? 0))),
  ].where((x) => x.value >= 20).toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  for (final x in idle.take(5)) {
    out.add(PlanAction(id: 'parado-${x.p.id}', kind: 'parado', priority: 3, productId: x.p.id, impact: x.value,
      title: '${x.p.name}: no se vende hace 30 días (${money(x.value)} parados)',
      detail: 'Ponlo en oferta o en un lugar más visible, y no compres más hasta que rote.'));
  }
  out.sort((a, b) => a.priority != b.priority ? a.priority.compareTo(b.priority) : b.impact.compareTo(a.impact));
  return out.take(15).toList();
}

/// Rutina diaria del dueño contra las mermas (la misma lista que la web).
const shrinkRoutine = [
  (when: 'Al abrir', what: 'Pon adelante lo que vence primero y revisa lo que vence esta semana.'),
  (when: 'Al recibir mercadería', what: 'Cuenta, revisa fechas y estado. Lo dañado o por vencer se devuelve en ese momento.'),
  (when: 'Durante el día', what: 'Todo lo que se rompe, se consume o falta se anota aquí en el momento, con su motivo.'),
  (when: 'Al cerrar', what: 'Cuenta los productos que más faltan (los del plan) y cuadra la caja.'),
  (when: 'Cada semana', what: 'Revisa este plan y compra según lo que vendes, no a ojo.'),
];

class ShrinkPerson {
  ShrinkPerson(this.userId, this.name);
  final String userId;
  final String name;
  int count = 0;
  double total = 0;
  int robo = 0;
}

/// Control (Empresa): mermas por persona, por día y las que conviene revisar.
({List<ShrinkPerson> people, List<({ShrinkRow row, List<String> why})> flagged, double bigThreshold, List<double> byWeekday}) shrinkControl(List<ShrinkRow> rows) {
  final people = <String, ShrinkPerson>{};
  for (final r in rows) {
    final p = people.putIfAbsent(r.userId ?? '?', () => ShrinkPerson(r.userId ?? '?', (r.userName ?? '').isEmpty ? 'Sin nombre' : r.userName!));
    p.count++;
    p.total = _r2(p.total + lossValue(r));
    if (r.reason == 'robo') p.robo++;
  }
  final values = rows.map(lossValue).where((v) => v > 0).toList();
  final avg = values.isEmpty ? 0.0 : values.reduce((a, b) => a + b) / values.length;
  final big = math.max(50.0, _r2(avg * 3));
  final flagged = <({ShrinkRow row, List<String> why})>[];
  for (final r in rows) {
    final why = <String>[];
    if (lossValue(r) >= big) why.add('Monto alto (${lossValue(r).toStringAsFixed(2)})');
    final h = limaHour(r.createdAt);
    if (h >= 22 || h < 6) why.add('Fuera de horario');
    if (r.reason == 'otro' && (r.note ?? '').trim().length < 8) why.add('Motivo poco claro');
    if (why.isNotEmpty && flagged.length < 30) flagged.add((row: r, why: why));
  }
  final byWeekday = List<double>.filled(7, 0);
  for (final r in rows) {
    final d = limaWeekday(r.createdAt);
    byWeekday[d] = _r2(byWeekday[d] + lossValue(r));
  }
  final list = people.values.toList()
    ..sort((a, b) => b.total != a.total ? b.total.compareTo(a.total) : b.count.compareTo(a.count));
  return (people: list, flagged: flagged, bigThreshold: big, byWeekday: byWeekday);
}

const weekdayNames = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];

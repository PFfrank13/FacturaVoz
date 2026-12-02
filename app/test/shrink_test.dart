// Mismos casos que backend/tests/erp-shrink.test.ts: la app y la web calculan las mermas igual.
import 'package:facturavoz/logic/shrink.dart';
import 'package:facturavoz/services/stock_lots.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime.utc(2026, 12, 15, 17);
var _n = 0;
ShrinkRow row({String productId = 'p1', String productName = 'Yogurt', String? category = 'Lácteos', double quantity = 1, String reason = 'vencido',
    double? unitCost = 2, bool noCost = false, DateTime? at, String userId = 'u1', String userName = 'Ana', String? note}) =>
    ShrinkRow(id: 'r${++_n}', productId: productId, productName: productName, category: category, quantity: quantity, reason: reason,
      unitCost: noCost ? null : unitCost, createdAt: at ?? DateTime.utc(2026, 12, 10, 15), userId: userId, userName: userName, note: note);

LotStatus lot({String lotId = 'l1', String productId = 'p1', String productName = 'Yogurt', double remaining = 4, int daysLeft = 2}) => LotStatus(
  lotId: lotId, productId: productId, productName: productName, unit: 'NIU', expiresOn: DateTime(2026, 12, 17),
  quantity: 10, remaining: remaining, daysLeft: daysLeft, unitCost: 2, unitPrice: 3.5);

void main() {
  test('mes, hora y día de la semana en Lima', () {
    expect(limaMonth(DateTime.utc(2026, 12, 1, 4, 59)), '2026-11');
    expect(limaMonth(DateTime.utc(2026, 12, 1, 5)), '2026-12');
    expect(limaHour(DateTime.utc(2026, 12, 2, 3, 30)), 22);
    expect(limaWeekday(DateTime.utc(2026, 12, 14, 15)), 0);
    expect(lastMonths(now, 3), ['2026-10', '2026-11', '2026-12']);
    expect(lastMonths(DateTime.utc(2026, 1, 10, 15), 2), ['2025-12', '2026-01']);
  });

  group('resumen', () {
    final rows = [
      row(quantity: 3),
      row(productId: 'p2', productName: 'Ron', category: 'Licores', reason: 'robo', unitCost: 30),
      row(productId: 'p3', productName: 'Huevos', category: null, reason: 'danado', quantity: 6, unitCost: 0.5),
      row(productId: 'p4', productName: 'Pan', reason: 'consumo', noCost: true),
      row(at: DateTime.utc(2026, 11, 20, 15), quantity: 10),
    ];
    final o = shrinkOverview(rows, now, salesThisMonth: 1950, salesLastMonth: 2000);
    test('total, cantidad, sin costo y comparación con el mes pasado', () {
      expect(o.total, 39);
      expect(o.count, 4);
      expect(o.uncosted, 1);
      expect(o.lastTotal, 20);
      expect(o.change, 95);
    });
    test('porcentaje de las ventas y semáforo', () {
      expect(o.share, 2);
      expect(o.level, 'alto');
      expect(shrinkLevel(0.8), 'ok');
      expect(shrinkLevel(1.5), 'atencion');
      expect(shrinkLevel(null), isNull);
    });
    test('por motivo, productos, categoría y 6 meses', () {
      expect(o.byReason.map((r) => r.key), ['robo', 'vencido', 'danado', 'consumo']);
      expect(o.topProducts.first.name, 'Ron');
      expect(o.topProducts.first.value, 30);
      expect(o.byCategory.map((c) => c.name), ['Licores', 'Lácteos', 'Sin categoría']);
      expect(o.trend.map((t) => t.month), ['2026-07', '2026-08', '2026-09', '2026-10', '2026-11', '2026-12']);
      expect(o.trend.last.total, 39);
      expect(o.trend[4].total, 20);
    });
    test('sin ventas conocidas no inventa el porcentaje', () {
      expect(shrinkOverview(rows, now).share, isNull);
    });
  });

  group('plan anti-mermas', () {
    final losses = [
      row(quantity: 12), row(quantity: 6),
      row(productId: 'p2', productName: 'Ron', reason: 'robo', unitCost: 30), row(productId: 'p2', productName: 'Ron', reason: 'robo', unitCost: 30),
      row(productId: 'p2', productName: 'Ron', reason: 'robo', unitCost: 30),
      row(productId: 'p3', productName: 'Huevos', reason: 'danado', quantity: 6, unitCost: 0.5), row(productId: 'p3', productName: 'Huevos', reason: 'danado', quantity: 3, unitCost: 0.5),
      row(productId: 'p4', productName: 'Galletas', reason: 'consumo', quantity: 30, unitCost: 1.5),
      row(productId: 'p5', productName: 'Chicle', reason: 'otro', noCost: true, note: 'se cayó'),
    ];
    final plan = antiShrinkPlan(
      losses: losses,
      lots: [lot(), lot(lotId: 'l2', productName: 'Leche', productId: 'p6', daysLeft: -1, remaining: 3), lot(lotId: 'l3', daysLeft: 20)],
      perDay: {'p1': 1.5},
      products: const [
        PlanProduct(id: 'p7', name: 'Queso fresco', stock: 4, unitCost: 8),
        PlanProduct(id: 'p8', name: 'Detergente', category: 'Limpieza', stock: 10, unitCost: 5),
        PlanProduct(id: 'p1', name: 'Yogurt', category: 'Lácteos', stock: 8, unitCost: 2),
      ],
      withLots: {'p1'},
    );
    final kinds = plan.map((a) => a.kind).toList();
    test('lo vencido y lo que vence en 3 días va primero', () {
      expect(plan.first.priority, 1);
      expect(kinds, contains('vencido'));
      final v = plan.firstWhere((a) => a.kind == 'vence');
      expect(v.priority, 1);
      expect(v.detail, contains('Rebájalo a S/ 2.40'));
      expect(plan.any((a) => a.id == 'vence-l3'), isFalse);
    });
    test('detecta la sobrecompra con lo que realmente vendes', () {
      final a = plan.firstWhere((a) => a.kind == 'sobrecompra');
      expect(a.detail, contains('unas 11 por semana'));
      expect(a.impact, 36);
    });
    test('faltantes y daños repetidos, consumo alto y mermas sin costo', () {
      final f = plan.firstWhere((a) => a.kind == 'faltantes');
      expect(f.priority, 1);
      expect(f.impact, 90);
      expect(plan.firstWhere((a) => a.kind == 'danados').title, contains('2 veces'));
      expect(kinds, contains('consumo'));
      expect(kinds, contains('sincosto'));
    });
    test('perecibles sin fecha y plata parada', () {
      expect(plan.firstWhere((a) => a.kind == 'sinfechas').detail, contains('Queso fresco'));
      expect(plan.firstWhere((a) => a.kind == 'parado').title, contains('Detergente'));
      expect(plan.any((a) => a.kind == 'parado' && a.productId == 'p7'), isTrue);
    });
    test('orden: prioridad y luego el que más plata cuesta', () {
      for (var i = 1; i < plan.length; i++) {
        expect(plan[i - 1].priority <= plan[i].priority, isTrue);
        if (plan[i - 1].priority == plan[i].priority) expect(plan[i - 1].impact >= plan[i].impact, isTrue);
      }
    });
    test('reconoce perecibles por nombre o categoría', () {
      expect(isPerishable('Pan francés', null), isTrue);
      expect(isPerishable('Inca Kola', 'Bebidas'), isFalse);
      expect(isPerishable('Panetón', null), isFalse);
      expect(isPerishable('Danone', 'Lácteos'), isTrue);
    });
    test('la rutina diaria tiene los 5 momentos', () {
      expect(shrinkRoutine.map((r) => r.when), ['Al abrir', 'Al recibir mercadería', 'Durante el día', 'Al cerrar', 'Cada semana']);
    });
  });

  test('control (Empresa): por persona, horario y lo que hay que revisar', () {
    final c = shrinkControl([
      row(),
      row(userId: 'u2', userName: 'Beto', reason: 'robo', unitCost: 80),
      row(userId: 'u2', userName: 'Beto', at: DateTime.utc(2026, 12, 10, 4), unitCost: 1),
      row(reason: 'otro', note: 'x', unitCost: 1),
    ]);
    expect(c.people.first.name, 'Beto');
    expect(c.people.first.count, 2);
    expect(c.people.first.robo, 1);
    expect(c.people.first.total, 81);
    expect(c.bigThreshold, 63);
    final why = c.flagged.map((f) => f.why.join(', ')).toList();
    expect(why, contains('Monto alto (80.00)'));
    expect(why, contains('Fuera de horario'));
    expect(why, contains('Motivo poco claro'));
    expect(c.byWeekday[3], 83);
  });
}

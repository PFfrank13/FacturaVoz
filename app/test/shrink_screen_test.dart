// La pantalla de Mermas se abre con datos simulados y cada apartado se ve según el plan (Hub):
// Básico = Resumen/Historial/Por vencer; Pro (copiloto) = + Plan anti-mermas; Empresa (antifraude) = + Control.
import 'dart:convert';

import 'package:facturavoz/access.dart';
import 'package:facturavoz/screens/stock_lots.dart';
import 'package:facturavoz/services/live.dart';
import 'package:facturavoz/services/repo.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now().toUtc();
  String ago(int days) => now.subtract(Duration(days: days)).toIso8601String();

  var saved = false; // tras record_loss, el servidor devuelve también la merma nueva
  http.Response json(Object body, http.Request r) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), 200, request: r, headers: {'content-type': 'application/json; charset=utf-8'});

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (call) async => call.method == 'getAll' ? <String, Object>{} : true,
    );
    await Supabase.initialize(
      url: 'http://127.0.0.1:1',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(persistSession: false, autoRefreshToken: false, detectSessionInUri: false),
      realtimeClientOptions: const RealtimeClientOptions(logLevel: RealtimeLogLevel.info),
      httpClient: MockClient((request) async {
        final last = request.url.pathSegments.last;
        switch (last) {
          case 'lot_status':
            return json([
              {'lot_id': 'l1', 'product_id': 'p1', 'product_name': 'Yogurt fresa', 'unit': 'NIU', 'lot_code': null, 'expires_on': '2030-01-01',
                'quantity': 10, 'remaining': 4, 'days_left': 2, 'unit_cost': 2, 'unit_price': 3.5},
              {'lot_id': 'l2', 'product_id': 'p6', 'product_name': 'Leche', 'unit': 'NIU', 'lot_code': 'A1', 'expires_on': '2020-01-01',
                'quantity': 5, 'remaining': 3, 'days_left': -1, 'unit_cost': 4, 'unit_price': 5},
            ], request);
          case 'record_loss':
            saved = true;
            return json([{'loss_id': 'nueva', 'stock_after': 2, 'reused': false}], request);
          case 'stock_losses':
            return json([
              if (saved) {'id': 'nueva', 'product_id': 'p7', 'quantity': 2, 'reason': 'danado', 'note': 'se cayó', 'unit_cost': 8, 'created_at': now.toIso8601String(), 'user_id': 'u1', 'product': {'name': 'Queso fresco', 'category': null}},
              {'id': 'a', 'product_id': 'p1', 'quantity': 12, 'reason': 'vencido', 'note': null, 'unit_cost': 2, 'created_at': ago(1), 'user_id': 'u1', 'product': {'name': 'Yogurt fresa', 'category': 'Lácteos'}},
              {'id': 'b', 'product_id': 'p2', 'quantity': 1, 'reason': 'robo', 'note': 'faltó al cerrar', 'unit_cost': 30, 'created_at': ago(2), 'user_id': 'u2', 'product': {'name': 'Ron', 'category': 'Licores'}},
              {'id': 'c', 'product_id': 'p2', 'quantity': 1, 'reason': 'robo', 'note': null, 'unit_cost': 30, 'created_at': ago(3), 'user_id': 'u2', 'product': {'name': 'Ron', 'category': 'Licores'}},
              {'id': 'd', 'product_id': 'p3', 'quantity': 2, 'reason': 'consumo', 'note': null, 'unit_cost': null, 'created_at': ago(40), 'user_id': 'u1', 'product': {'name': 'Galletas', 'category': null}},
            ], request);
          case 'organization_members':
            return json([{'user_id': 'u1', 'display_name': 'Ana'}, {'user_id': 'u2', 'display_name': 'Beto'}], request);
          case 'sales_summary':
            return json({'sales_total': 3000}, request);
          case 'product_velocity':
            return json([{'product_id': 'p1', 'name': 'Yogurt fresa', 'stock': 8, 'reorder_point': 2, 'units': 45, 'per_day': 1.5}], request);
          case 'products':
            return json([
              {'id': 'p1', 'name': 'Yogurt fresa', 'unit_price': 3, 'unit': 'NIU', 'active': true, 'stock': 8, 'reorder_point': 2, 'unit_cost': 2, 'category': 'Lácteos'},
              {'id': 'p7', 'name': 'Queso fresco', 'unit_price': 10, 'unit': 'NIU', 'active': true, 'stock': 4, 'reorder_point': 1, 'unit_cost': 8, 'category': null},
            ], request);
          default:
            return json([], request);
        }
      }),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  Future<void> open(WidgetTester tester, Map<String, dynamic> features, {bool owner = true}) async {
    Repo.activeOrgId = 'org';
    Access.instance
      ..isAdmin = owner
      ..licenseCheckedOnline = true
      ..license = LicenseInfo(mode: 'full', source: 'hub', plan: 'BASICO', features: {'stock': true, ...features});
    tester.view.physicalSize = const Size(1170, 9000); // alto: los apartados se construyen al verse
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: StockLotsScreen()));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    LiveHub.instance.stop();
    await tester.runAsync(() => Supabase.instance.client.removeAllChannels());
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('Básico: resumen, historial y por vencer; el dueño ve con candado lo de Pro y Empresa', (tester) async {
    await open(tester, const {});
    expect(find.text('Resumen'), findsOneWidget);
    expect(find.text('Historial'), findsOneWidget);
    expect(find.text('Por vencer'), findsOneWidget);
    expect(find.text('Plan anti-mermas'), findsOneWidget);
    expect(find.text('Control'), findsOneWidget);
    expect(find.textContaining('MERMA DE ESTE MES'), findsOneWidget); // el encabezado va en mayúsculas
    expect(find.text('Últimas mermas'), findsOneWidget);
    expect(find.text('¿Por qué se perdió?'), findsOneWidget);
    expect(find.text('Lo que más pierdes'), findsOneWidget);
    expect(find.text('Registrar merma'), findsOneWidget);
    await tester.ensureVisible(find.text('Plan anti-mermas'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plan anti-mermas'));
    await tester.pumpAndSettle();
    expect(find.text('Disponible en el plan Pro'), findsOneWidget);
    await tester.ensureVisible(find.text('Control'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Control'));
    await tester.pumpAndSettle();
    expect(find.text('Disponible en el plan Empresa'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('un cajero en Básico no ve los apartados de otros planes', (tester) async {
    await open(tester, const {}, owner: false);
    expect(find.text('Plan anti-mermas'), findsNothing);
    expect(find.text('Control'), findsNothing);
    await close(tester);
  });

  testWidgets('Pro: plan anti-mermas con acciones reales y la rutina diaria', (tester) async {
    await open(tester, const {'copiloto': true});
    await tester.ensureVisible(find.text('Plan anti-mermas'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plan anti-mermas'));
    await tester.pumpAndSettle();
    expect(find.text('Hoy'), findsOneWidget);
    expect(find.textContaining('Retira hoy 3 de Leche'), findsOneWidget);
    await tester.dragUntilVisible(find.textContaining('compras de más'), find.byType(ListView).last, const Offset(0, -300));
    expect(find.textContaining('Yogurt fresa: se te vence porque compras de más'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('Empresa: control por persona y lo que hay que revisar', (tester) async {
    await open(tester, const {'copiloto': true, 'antifraude': true});
    await tester.ensureVisible(find.text('Control'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Control'));
    await tester.pumpAndSettle();
    expect(find.text('¿Quién registra las mermas?'), findsOneWidget);
    expect(find.textContaining('Beto · 2 · 2 faltantes'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('historial con filtros por motivo', (tester) async {
    await open(tester, const {});
    await tester.ensureVisible(find.text('Historial'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Historial'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('6 meses'));
    await tester.pumpAndSettle();
    expect(find.textContaining('4 mermas'), findsOneWidget);
    await tester.tap(find.text('Robo / Extravío'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 mermas'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });
  testWidgets('+ Registrar merma: producto con stock, valida la cantidad y aparece al instante en Últimas mermas', (tester) async {
    await open(tester, const {});
    expect(find.byKey(const ValueKey('register-loss')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('register-loss')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('1 · Producto'), findsOneWidget);
    expect(find.text('3 · Motivo'), findsOneWidget);
    expect(find.text('4 · Observación / nota (opcional)'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'queso');
    await tester.pump();
    expect(find.text('Stock: 4 u.'), findsOneWidget);
    await tester.tap(find.text('Queso fresco'));
    await tester.pump();
    expect(find.textContaining('Stock disponible: 4 u.'), findsOneWidget);
    final qty = find.byType(TextField).first;
    await tester.enterText(qty, '5');
    await tester.pump();
    expect(find.text('No puede ser mayor al stock disponible (4).'), findsOneWidget);
    await tester.enterText(qty, '2');
    await tester.pump();
    expect(find.textContaining('Pérdida: S/'), findsOneWidget);
    await tester.tap(find.text('Vencido').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Roto / Dañado').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Registrar merma').last);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('1 · Producto'), findsNothing); // la ventana se cerró
    expect(find.textContaining('Merma registrada: −2 Queso fresco'), findsOneWidget);
    expect(find.text('Queso fresco'), findsWidgets); // ya está en «Últimas mermas»
    expect(tester.takeException(), isNull);
    await close(tester);
  });
}

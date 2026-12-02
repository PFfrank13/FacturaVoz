import 'package:facturavoz/logic/categories.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('una categoría escrita distinto no se duplica', () {
    expect(cleanCategory('  bebidas ', ['Bebidas', 'Abarrotes']), 'Bebidas');
    expect(cleanCategory('BEBIDAS', ['Bebidas']), 'Bebidas');
    expect(cleanCategory('cuidado   personal', ['Cuidado personal']), 'Cuidado personal');
  });

  test('una categoría nueva queda limpia y con mayúscula inicial', () {
    expect(cleanCategory('  mascotas  '), 'Mascotas');
    expect(cleanCategory('útiles escolares'), 'Útiles escolares');
    expect(cleanCategory('   '), isNull);
    expect(cleanCategory(null), isNull);
    expect(cleanCategory('x' * 80)!.length, categoryMaxLength);
  });

  test('cuenta productos por categoría juntando variantes y sin contar vacías', () {
    final c = categoryCounts(['Bebidas', 'bebidas', 'Abarrotes', '', null, ' Bebidas']);
    expect(c, {'Bebidas': 3, 'Abarrotes': 1});
  });

  test('primero las categorías en uso (más productos primero) y luego las sugeridas que faltan', () {
    final o = categoryOptions({'Limpieza': 2, 'Bebidas': 5, 'Abarrotes': 2}, 'bodega');
    expect(o.used, ['Bebidas', 'Abarrotes', 'Limpieza']);
    expect(o.suggested, isNot(contains('Bebidas')));
    expect(o.suggested, contains('Lácteos'));
    expect(o.suggested.first, isNot('Abarrotes'));
  });

  test('todos los rubros tienen categorías sugeridas', () {
    for (final r in ['bodega', 'restaurante', 'servicios_tecnicos', 'salon', 'consultorio', 'taller', 'mayorista', 'educacion', 'construccion']) {
      expect(suggestedCategories[r], isNotEmpty, reason: r);
    }
  });

  test('filtro por categoría: todas, una categoría (sin importar mayúsculas) y sin categoría', () {
    expect(inCategory('Bebidas', ''), isTrue);
    expect(inCategory('bebidas', 'Bebidas'), isTrue);
    expect(inCategory('Abarrotes', 'Bebidas'), isFalse);
    expect(inCategory('', noCategory), isTrue);
    expect(inCategory(null, noCategory), isTrue);
    expect(inCategory('Bebidas', noCategory), isFalse);
  });
}

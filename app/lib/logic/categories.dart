// Categorías de productos (v3.10): cada producto nuevo empieza por su categoría, como en un POS de escritorio.
// La misma regla que la web (backend/src/lib/erp/categories.ts): sugerencias por rubro, sin duplicados por
// mayúsculas o espacios ("bebidas", " Bebidas " y "BEBIDAS" son la misma categoría) y orden por uso.
// Lógica pura: se prueba en test/categories_test.dart.

/// Categorías sugeridas por rubro (las que el dueño reconoce de su anaquel o su carta).
const suggestedCategories = <String, List<String>>{
  'bodega': ['Abarrotes', 'Bebidas', 'Lácteos', 'Snacks y golosinas', 'Limpieza', 'Cuidado personal', 'Panadería', 'Licores', 'Embutidos', 'Frutas y verduras'],
  'restaurante': ['Entradas', 'Platos', 'Menú', 'Bebidas', 'Postres', 'Insumos'],
  'servicios_tecnicos': ['Servicios', 'Materiales', 'Equipos', 'Repuestos'],
  'salon': ['Cabello', 'Uñas', 'Cuidado', 'Productos'],
  'consultorio': ['Consultas', 'Procedimientos', 'Trámites', 'Productos'],
  'taller': ['Servicios', 'Repuestos', 'Lubricantes', 'Accesorios'],
  'mayorista': ['Abarrotes', 'Bebidas', 'Limpieza', 'Cuidado personal', 'Licores', 'Golosinas'],
  'educacion': ['Matrícula', 'Pensiones', 'Materiales', 'Talleres', 'Otros'],
  'construccion': ['Materiales', 'Herramientas', 'Servicios', 'Acabados'],
};

/// Máximo de caracteres de una categoría (igual que la base y la web).
const categoryMaxLength = 60;

/// Clave para comparar sin importar mayúsculas, tildes repetidas ni espacios.
String categoryKey(String value) => value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

/// Limpia lo que escribió el dueño: sin espacios de más, primera letra en mayúscula, máximo 60 caracteres.
/// Si ya existe una categoría equivalente en [existing], devuelve esa (así no se duplica). Vacío → null.
String? cleanCategory(String? value, [Iterable<String> existing = const []]) {
  final text = (value ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
  if (text.isEmpty) return null;
  final key = categoryKey(text);
  for (final e in existing) {
    if (categoryKey(e) == key) return e.trim();
  }
  final cut = text.length > categoryMaxLength ? text.substring(0, categoryMaxLength).trimRight() : text;
  return cut[0].toUpperCase() + cut.substring(1);
}

/// Cuántos productos hay por categoría (las vacías no cuentan). Agrupa variantes de escritura.
Map<String, int> categoryCounts(Iterable<String?> categories) {
  final names = <String, String>{};
  final counts = <String, int>{};
  for (final raw in categories) {
    final c = (raw ?? '').trim();
    if (c.isEmpty) continue;
    final key = categoryKey(c);
    final name = names.putIfAbsent(key, () => c);
    counts[name] = (counts[name] ?? 0) + 1;
  }
  return counts;
}

/// Lo que el selector muestra: primero las categorías en uso (más productos primero, luego alfabético) y después
/// las sugeridas del rubro que todavía no existen.
({List<String> used, List<String> suggested}) categoryOptions(Map<String, int> counts, String? rubro) {
  final used = counts.keys.toList()
    ..sort((a, b) {
      final c = counts[b]!.compareTo(counts[a]!);
      return c != 0 ? c : a.toLowerCase().compareTo(b.toLowerCase());
    });
  final keys = {for (final u in used) categoryKey(u)};
  final suggested = [
    for (final s in suggestedCategories[rubro] ?? const <String>[])
      if (!keys.contains(categoryKey(s))) s,
  ];
  return (used: used, suggested: suggested);
}

/// ¿El producto pertenece al filtro elegido? '' = todas; [noCategory] = los que no tienen.
const noCategory = '__sin_categoria__';
bool inCategory(String? productCategory, String filter) {
  if (filter.isEmpty) return true;
  final c = (productCategory ?? '').trim();
  if (filter == noCategory) return c.isEmpty;
  return categoryKey(c) == categoryKey(filter);
}

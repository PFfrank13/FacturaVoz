/**
 * Product categories (v3.10): every new product starts with its category, like a desktop POS.
 * Same rules as the mobile app (app/lib/logic/categories.dart): suggestions per business type, no duplicates by case
 * or spaces ("bebidas", " Bebidas " and "BEBIDAS" are one category) and ordered by use. Pure, no I/O.
 */

export const suggestedCategories: Record<string, readonly string[]> = {
  bodega: ["Abarrotes", "Bebidas", "Lácteos", "Snacks y golosinas", "Limpieza", "Cuidado personal", "Panadería", "Licores", "Embutidos", "Frutas y verduras"],
  restaurante: ["Entradas", "Platos", "Menú", "Bebidas", "Postres", "Insumos"],
  servicios_tecnicos: ["Servicios", "Materiales", "Equipos", "Repuestos"],
  salon: ["Cabello", "Uñas", "Cuidado", "Productos"],
  consultorio: ["Consultas", "Procedimientos", "Trámites", "Productos"],
  taller: ["Servicios", "Repuestos", "Lubricantes", "Accesorios"],
  mayorista: ["Abarrotes", "Bebidas", "Limpieza", "Cuidado personal", "Licores", "Golosinas"],
  educacion: ["Matrícula", "Pensiones", "Materiales", "Talleres", "Otros"],
  construccion: ["Materiales", "Herramientas", "Servicios", "Acabados"],
};

export const categoryMaxLength = 60;
/** Filter value for products without a category. */
export const noCategory = "__sin_categoria__";

/** Comparison key: case and repeated spaces do not matter. */
export const categoryKey = (value: string) => value.trim().replace(/\s+/g, " ").toLocaleLowerCase("es");

/** Cleans what the owner typed; reuses an equivalent existing category so it is never duplicated. Empty → null. */
export function cleanCategory(value: string | null | undefined, existing: Iterable<string> = []): string | null {
  const text = (value ?? "").trim().replace(/\s+/g, " ");
  if (!text) return null;
  const key = categoryKey(text);
  for (const e of existing) if (categoryKey(e) === key) return e.trim();
  const cut = text.length > categoryMaxLength ? text.slice(0, categoryMaxLength).trimEnd() : text;
  return cut[0].toLocaleUpperCase("es") + cut.slice(1);
}

/** Products per category, grouping spelling variants; empty ones are not counted. */
export function categoryCounts(categories: Iterable<string | null | undefined>): Map<string, number> {
  const names = new Map<string, string>();
  const counts = new Map<string, number>();
  for (const raw of categories) {
    const c = (raw ?? "").trim();
    if (!c) continue;
    const key = categoryKey(c);
    if (!names.has(key)) names.set(key, c);
    const name = names.get(key)!;
    counts.set(name, (counts.get(name) ?? 0) + 1);
  }
  return counts;
}

/** What the picker shows: categories in use (most products first), then the business type's missing suggestions. */
export function categoryOptions(counts: Map<string, number>, sector: string | null | undefined) {
  const used = [...counts.keys()].sort((a, b) => counts.get(b)! - counts.get(a)! || a.localeCompare(b, "es"));
  const keys = new Set(used.map(categoryKey));
  const suggested = (suggestedCategories[sector ?? ""] ?? []).filter(s => !keys.has(categoryKey(s)));
  return { used, suggested };
}

/** Does a product belong to the chosen filter? "" = all; noCategory = the ones without one. */
export function inCategory(productCategory: string | null | undefined, filter: string): boolean {
  if (!filter) return true;
  const c = (productCategory ?? "").trim();
  if (filter === noCategory) return !c;
  return categoryKey(c) === categoryKey(filter);
}

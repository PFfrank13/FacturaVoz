import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { categoryCounts, categoryMaxLength, categoryOptions, cleanCategory, inCategory, noCategory, suggestedCategories } from "../src/lib/erp/categories";

describe("Categorías de productos (igual que la app)", () => {
  it("una categoría escrita distinto no se duplica", () => {
    expect(cleanCategory("  bebidas ", ["Bebidas", "Abarrotes"])).toBe("Bebidas");
    expect(cleanCategory("BEBIDAS", ["Bebidas"])).toBe("Bebidas");
    expect(cleanCategory("cuidado   personal", ["Cuidado personal"])).toBe("Cuidado personal");
  });

  it("una categoría nueva queda limpia y con mayúscula inicial", () => {
    expect(cleanCategory("  mascotas  ")).toBe("Mascotas");
    expect(cleanCategory("útiles escolares")).toBe("Útiles escolares");
    expect(cleanCategory("   ")).toBeNull();
    expect(cleanCategory(null)).toBeNull();
    expect(cleanCategory("x".repeat(80))!.length).toBe(categoryMaxLength);
  });

  it("cuenta productos por categoría juntando variantes", () => {
    expect(Object.fromEntries(categoryCounts(["Bebidas", "bebidas", "Abarrotes", "", null, " Bebidas"]))).toEqual({ Bebidas: 3, Abarrotes: 1 });
  });

  it("primero las que se usan (más productos primero) y luego las sugeridas que faltan", () => {
    const o = categoryOptions(new Map([["Limpieza", 2], ["Bebidas", 5], ["Abarrotes", 2]]), "bodega");
    expect(o.used).toEqual(["Bebidas", "Abarrotes", "Limpieza"]);
    expect(o.suggested).not.toContain("Bebidas");
    expect(o.suggested).toContain("Lácteos");
  });

  it("filtra por categoría sin importar mayúsculas, y por «sin categoría»", () => {
    expect(inCategory("Bebidas", "")).toBe(true);
    expect(inCategory("bebidas", "Bebidas")).toBe(true);
    expect(inCategory("Abarrotes", "Bebidas")).toBe(false);
    expect(inCategory(null, noCategory)).toBe(true);
    expect(inCategory("Bebidas", noCategory)).toBe(false);
  });

  it("las sugerencias por rubro son las mismas en la app y en la web", () => {
    const dart = readFileSync(new URL("../../app/lib/logic/categories.dart", import.meta.url), "utf8");
    for (const [rubro, list] of Object.entries(suggestedCategories)) {
      const line = dart.split("\n").find(l => l.trim().startsWith(`'${rubro}':`));
      expect(line, rubro).toBeDefined();
      const fromDart = [...line!.matchAll(/'([^']+)'/g)].map(m => m[1]).slice(1);
      expect(fromDart, rubro).toEqual([...list]);
    }
  });
});

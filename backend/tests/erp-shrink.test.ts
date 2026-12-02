import { describe, expect, it } from "vitest";
import { antiShrinkPlan, isPerishable, lastMonths, limaHour, limaMonth, limaWeekday, shrinkControl, shrinkLevel, shrinkOverview, shrinkRoutine, type ShrinkRow } from "../src/lib/erp/shrink";
import type { LotStatus } from "../src/lib/erp/lots";

const NOW = "2026-12-15T17:00:00Z";
let n = 0;
const row = (o: Partial<ShrinkRow>): ShrinkRow => ({ id: `r${++n}`, product_id: "p1", product_name: "Yogurt", category: "Lácteos", quantity: 1, reason: "vencido",
  unit_cost: 2, created_at: "2026-12-10T15:00:00Z", user_id: "u1", user_name: "Ana", note: null, ...o });

describe("Mermas · fechas de Lima", () => {
  it("mes, hora y día de la semana en Lima", () => {
    expect(limaMonth("2026-12-01T04:59:00Z")).toBe("2026-11");
    expect(limaMonth("2026-12-01T05:00:00Z")).toBe("2026-12");
    expect(limaHour("2026-12-02T03:30:00Z")).toBe(22);
    expect(limaWeekday("2026-12-14T15:00:00Z")).toBe(0); // lunes
    expect(lastMonths(NOW, 3)).toEqual(["2026-10", "2026-11", "2026-12"]);
    expect(lastMonths("2026-01-10T15:00:00Z", 2)).toEqual(["2025-12", "2026-01"]);
  });
});

describe("Mermas · resumen", () => {
  const rows = [
    row({ quantity: 3, unit_cost: 2 }), // 6 vencido, Yogurt
    row({ product_id: "p2", product_name: "Ron", category: "Licores", reason: "robo", quantity: 1, unit_cost: 30 }), // 30
    row({ product_id: "p3", product_name: "Huevos", category: null, reason: "danado", quantity: 6, unit_cost: 0.5 }), // 3
    row({ product_id: "p4", product_name: "Pan", reason: "consumo", unit_cost: null }), // sin costo
    row({ created_at: "2026-11-20T15:00:00Z", quantity: 10, unit_cost: 2 }), // mes pasado: 20
  ];
  const o = shrinkOverview(rows, NOW, { thisMonth: 1950, lastMonth: 2000 });
  it("total, cantidad, sin costo y comparación con el mes pasado", () => {
    expect(o.total).toBe(39);
    expect(o.count).toBe(4);
    expect(o.uncosted).toBe(1);
    expect(o.lastTotal).toBe(20);
    expect(o.change).toBe(95);
  });
  it("porcentaje de las ventas y semáforo", () => {
    expect(o.share).toBe(2);
    expect(o.level).toBe("alto");
    expect(shrinkLevel(0.8)).toBe("ok");
    expect(shrinkLevel(1.5)).toBe("atencion");
    expect(shrinkLevel(null)).toBeNull();
  });
  it("por motivo, productos que más pierdes, por categoría y 6 meses", () => {
    expect(o.byReason.map(r => r.key)).toEqual(["robo", "vencido", "danado", "consumo"]);
    expect(o.topProducts[0]).toMatchObject({ name: "Ron", value: 30 });
    expect(o.byCategory.map(c => c.name)).toEqual(["Licores", "Lácteos", "Sin categoría"]);
    expect(o.trend.map(t => t.month)).toEqual(["2026-07", "2026-08", "2026-09", "2026-10", "2026-11", "2026-12"]);
    expect(o.trend.at(-1)!.total).toBe(39);
    expect(o.trend.at(-2)!.total).toBe(20);
  });
  it("sin ventas conocidas no inventa el porcentaje", () => {
    expect(shrinkOverview(rows, NOW, { thisMonth: null, lastMonth: null }).share).toBeNull();
  });
});

describe("Mermas · plan anti-mermas", () => {
  const lot = (o: Partial<LotStatus>): LotStatus => ({ lot_id: "l1", product_id: "p1", product_name: "Yogurt", unit: "NIU", lot_code: null, expires_on: "2026-12-17",
    quantity: 10, remaining: 4, days_left: 2, unit_cost: 2, unit_price: 3.5, ...o });
  const losses = [
    row({ reason: "vencido", quantity: 12, unit_cost: 2 }), row({ reason: "vencido", quantity: 6, unit_cost: 2 }),
    row({ product_id: "p2", product_name: "Ron", reason: "robo", unit_cost: 30 }), row({ product_id: "p2", product_name: "Ron", reason: "robo", unit_cost: 30 }),
    row({ product_id: "p2", product_name: "Ron", reason: "robo", unit_cost: 30 }),
    row({ product_id: "p3", product_name: "Huevos", reason: "danado", quantity: 6, unit_cost: 0.5 }), row({ product_id: "p3", product_name: "Huevos", reason: "danado", quantity: 3, unit_cost: 0.5 }),
    row({ product_id: "p4", product_name: "Galletas", reason: "consumo", quantity: 30, unit_cost: 1.5 }),
    row({ product_id: "p5", product_name: "Chicle", reason: "otro", unit_cost: null, note: "se cayó" }),
  ];
  const plan = antiShrinkPlan({
    losses, lots: [lot({}), lot({ lot_id: "l2", product_name: "Leche", product_id: "p6", days_left: -1, remaining: 3 }), lot({ lot_id: "l3", days_left: 20 })],
    perDay: new Map([["p1", 1.5]]),
    products: [
      { id: "p7", name: "Queso fresco", category: null, stock: 4, unit_cost: 8 },
      { id: "p8", name: "Detergente", category: "Limpieza", stock: 10, unit_cost: 5 },
      { id: "p1", name: "Yogurt", category: "Lácteos", stock: 8, unit_cost: 2 },
    ],
    withLots: new Set(["p1"]),
  });
  const kinds = plan.map(a => a.kind);
  it("lo vencido y lo que vence en 3 días va primero", () => {
    expect(plan[0].priority).toBe(1);
    expect(kinds).toContain("vencido");
    const v = plan.find(a => a.kind === "vence")!;
    expect(v.priority).toBe(1);
    expect(v.detail).toContain("Rebájalo a S/ 2.40");
    expect(plan.some(a => a.id === "vence-l3")).toBe(false);
  });
  it("detecta la sobrecompra con lo que realmente vendes", () => {
    const a = plan.find(a => a.kind === "sobrecompra")!;
    expect(a.detail).toContain("unas 11 por semana");
    expect(a.impact).toBe(36);
  });
  it("faltantes y daños repetidos, consumo alto y mermas sin costo", () => {
    expect(plan.find(a => a.kind === "faltantes")).toMatchObject({ priority: 1, impact: 90 });
    expect(plan.find(a => a.kind === "danados")!.title).toContain("2 veces");
    expect(kinds).toContain("consumo");
    expect(kinds).toContain("sincosto");
  });
  it("perecibles sin fecha y plata parada", () => {
    expect(plan.find(a => a.kind === "sinfechas")!.detail).toContain("Queso fresco");
    expect(plan.find(a => a.kind === "parado")!.title).toContain("Detergente");
    expect(plan.find(a => a.kind === "parado" && a.product_id === "p7")).toBeDefined();
  });
  it("orden: prioridad y luego el que más plata cuesta", () => {
    for (let i = 1; i < plan.length; i++) {
      expect(plan[i - 1].priority <= plan[i].priority).toBe(true);
      if (plan[i - 1].priority === plan[i].priority) expect(plan[i - 1].impact >= plan[i].impact).toBe(true);
    }
  });
  it("reconoce perecibles por nombre o categoría", () => {
    expect(isPerishable("Pan francés", null)).toBe(true);
    expect(isPerishable("Inca Kola", "Bebidas")).toBe(false);
    expect(isPerishable("Panetón", null)).toBe(false);
    expect(isPerishable("Danone", "Lácteos")).toBe(true);
  });
  it("la rutina diaria tiene los 5 momentos", () => {
    expect(shrinkRoutine.map(r => r.when)).toEqual(["Al abrir", "Al recibir mercadería", "Durante el día", "Al cerrar", "Cada semana"]);
  });
});

describe("Mermas · control (Empresa)", () => {
  it("por persona, horario y lo que hay que revisar", () => {
    const c = shrinkControl([
      row({ user_id: "u1", user_name: "Ana", unit_cost: 2 }),
      row({ user_id: "u2", user_name: "Beto", reason: "robo", unit_cost: 80 }),
      row({ user_id: "u2", user_name: "Beto", created_at: "2026-12-10T04:00:00Z", unit_cost: 1 }),
      row({ user_id: "u1", user_name: "Ana", reason: "otro", note: "x", unit_cost: 1 }),
    ]);
    expect(c.people[0]).toMatchObject({ name: "Beto", count: 2, robo: 1, total: 81 });
    expect(c.bigThreshold).toBe(63);
    const why = c.flagged.map(f => f.why.join(", "));
    expect(why).toContain("Monto alto (80.00)");
    expect(why).toContain("Fuera de horario");
    expect(why).toContain("Motivo poco claro");
    expect(c.byWeekday[3]).toBe(83); // jueves 10 dic
  });
});

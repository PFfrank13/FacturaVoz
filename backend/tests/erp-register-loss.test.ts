// «+ Registrar merma» (v3.10.1): valida contra el stock real de la base, solo los 4 motivos del formulario,
// descuenta en un solo paso (record_loss) y devuelve el registro con fecha y costo para mostrarlo al instante.
import { beforeEach, expect, it, vi } from "vitest";
const mock = vi.hoisted(() => ({ context: vi.fn(), rpc: vi.fn(), stock: { stock: 8 } as { stock: number | null } | null, saved: null as unknown }));
vi.mock("@/lib/erp/context", () => ({ workspaceContext: mock.context }));
vi.mock("next/cache", () => ({ revalidatePath: vi.fn() }));
vi.mock("@/lib/lookup", () => ({ lookupDocument: vi.fn() }));
vi.mock("@/lib/dayclose-core", () => ({ closeDay: vi.fn() }));
import { registerLoss } from "../src/app/erp/actions";

const ORG = "11111111-1111-4111-8111-111111111111";
const PRODUCT = "22222222-2222-4222-8222-222222222222";
const REQUEST = "33333333-3333-4333-8333-333333333333";
function from(table: string) {
  const chain = {
    select: () => chain, eq: () => chain,
    maybeSingle: async () => ({ data: table === "products" ? mock.stock : mock.saved, error: null }),
  };
  return chain;
}
function form(o: Record<string, string>) {
  const f = new FormData();
  for (const [k, v] of Object.entries({ request_id: REQUEST, product_id: PRODUCT, quantity: "3", reason: "vencido", note: "", lot_id: "", ...o })) f.set(k, v);
  return f;
}
beforeEach(() => {
  vi.clearAllMocks();
  mock.stock = { stock: 8 };
  mock.saved = { id: "loss-1", product_id: PRODUCT, quantity: "3", reason: "vencido", note: null, unit_cost: "2.5", created_at: "2026-12-02T15:00:00Z", product: { name: "Yogurt" } };
  mock.rpc.mockResolvedValue({ data: [{ loss_id: "loss-1", stock_after: 5, reused: false }], error: null });
  mock.context.mockResolvedValue({ db: { from, rpc: mock.rpc }, user: { id: "u" }, sector: "bodega", access: { is_admin: true },
    license: { enforced: true, source: "hub", mode: "full", features: { stock: true, facturar: true } } });
});

it("guarda, descuenta en un solo paso y devuelve el registro con su costo", async () => {
  const r = await registerLoss(ORG, form({}));
  expect(r.ok).toBe(true);
  expect(mock.rpc).toHaveBeenCalledWith("record_loss", expect.objectContaining({ p_org: ORG, p_product: PRODUCT, p_quantity: 3, p_reason: "vencido", p_request_id: REQUEST }));
  expect(r.loss).toMatchObject({ id: "loss-1", product_name: "Yogurt", quantity: 3, unit_cost: 2.5, stock_after: 5 });
  expect(r.message).toContain("pérdida S/ 7.50");
  expect(r.message).toContain("Quedan 5");
});

it("no deja pasar más que el stock real de la base (no el que manda el navegador)", async () => {
  mock.stock = { stock: 2 };
  const r = await registerLoss(ORG, form({ quantity: "3", stock: "100" }));
  expect(r.ok).toBe(false);
  expect(r.message).toContain("No puede ser mayor al stock disponible (2)");
  expect(mock.rpc).not.toHaveBeenCalled();
});

it("solo los 4 motivos del formulario", async () => {
  for (const reason of ["vencido", "danado", "robo", "consumo"]) expect((await registerLoss(ORG, form({ reason }))).ok).toBe(true);
  const r = await registerLoss(ORG, form({ reason: "canje" }));
  expect(r.ok).toBe(false);
});

it("sin permiso de inventario no escribe", async () => {
  mock.context.mockResolvedValue({ db: { from, rpc: mock.rpc }, sector: "bodega", access: { can: { sell: true, products_edit: false } },
    license: { enforced: true, source: "hub", mode: "full", features: { stock: true } } });
  expect((await registerLoss(ORG, form({}))).ok).toBe(false);
  expect(mock.rpc).not.toHaveBeenCalled();
});

it("cantidad vacía o en cero no se guarda", async () => {
  expect((await registerLoss(ORG, form({ quantity: "0" }))).ok).toBe(false);
  expect((await registerLoss(ORG, form({ quantity: "" }))).ok).toBe(false);
  expect(mock.rpc).not.toHaveBeenCalled();
});

# FacturaVoz vs. EasyPOS 5.0 (diciembre 2026)

Fuente: el folleto oficial de EasyPOS 5.0 (4 páginas, "15 módulos, un solo sistema"). Se revisó cada módulo contra el
código de la app (Flutter) y de la web (Next.js). **Plan** = dónde vive en FacturaVoz según las llaves que envía Solvex
Hub (`stock`, `fiados`, `copiloto`, `antifraude`…); el Hub sigue siendo el que decide.

Leyenda: ✅ lo tenemos · 🆕 agregado en esta versión (v3.10) · 🟡 parcial · ❌ falta

| # | Módulo de EasyPOS | En FacturaVoz | Plan | Estado |
|---|---|---|---|---|
| 1 | Venta en segundos: lector, vuelto exacto | Venta rápida con lector/cámara, vuelto y billetes rápidos (app y web) | Básico | ✅ |
| 1b | …al contado **o al crédito** desde la caja | El fiado existe como módulo aparte; la caja no permite "cobrar al fiado" | Básico | ❌ |
| 1c | Atajos F1–F12 | Web: F2 buscar · F4 cobrar · F6–F10 medio de pago | Básico | 🆕 web · ❌ app de PC |
| 2 | Caja y turnos con arqueo | Turnos, arqueo por billetes, informe de cierre, Yape/Plin aparte | Básico | ✅ |
| 3 | Gastos del turno (se descuentan del arqueo) | Retiros y pagos en efectivo restan del arqueo; módulo Gastos por categoría | Básico | ✅ |
| 4 | Cobra como el cliente quiera | Efectivo, Yape, Plin, tarjeta, transferencia | Básico | ✅ |
| 4b | Pago mixto (parte efectivo, parte Yape) | No | Básico | ❌ |
| 5 | Comprobantes en PDF (internos, sin SUNAT) | **Facturas y boletas electrónicas reales a SUNAT**, PDF A4 y ticket 58/80 mm | Básico | ✅ (mejor) |
| 6 | Historial y anulación, exportar a Excel | Comprobantes con filtros, anulación con PIN del dueño; registro de ventas en Reportes | Básico | 🟡 falta filtro por turno y Excel desde la lista |
| 7 | Cotizaciones y pedidos → venta | Cotizaciones que se convierten en comprobante | Básico | ✅ |
| 8 | Fiados con **cuotas, interés y adelantos** | Libreta de fiados con abonos y límite de crédito | Básico | 🟡 faltan cuotas e interés |
| 9 | Clientes con DNI, RUC, CE, pasaporte / Cliente General | Sí (consulta DNI/RUC incluida) | Básico | ✅ |
| 10 | Inventario: SKU, precios, costos, lote, **ubicación** | Todo menos "ubicación" (pasillo/estante) | Básico | 🟡 |
| 10b | **Categorías propias** ("tus categorías") | Selector de categorías al crear producto, sugeridas por rubro, sin duplicados; filtros en caja y catálogo | Básico | 🆕 |
| 11 | Venta por peso, **volumen y metros** | Por kilo (balanza y PLU); no litro ni metro | Básico | 🟡 |
| 12 | Kardex valorado, exportar | Web: kardex por producto y exportación; app: no | Básico | 🟡 app |
| 13 | Lotes y vencimientos (semáforo, alertas) | Lotes, semáforo, rebaja sugerida y **módulo de Mermas completo** | Básico / Pro / Empresa | 🆕 (mejor) |
| 14 | Códigos de barras y etiquetas | Web: código interno EAN-13 y etiquetas; app: escanear y varios códigos por producto | Básico | 🟡 etiquetas en la app |
| 15 | Compras y proveedores con estado de pago | Compras con "Por pagar"/"Pagada" y recepción de mercadería | Básico | ✅ |
| 16 | Reportes: día, ticket promedio, método, vendedor, Ingresos y Salidas | Sí; ventas por vendedor y comisiones | Básico / Pro | ✅ |
| 17 | Usuarios, roles, respaldos, importar Excel | Roles con permisos, importación Excel/CSV/SUNAT; respaldo automático en la nube | Básico | ✅ |
| 18 | Todo a tu medida: moneda, impuesto, categorías, textos, logo | Sí | Básico | ✅ |
| 19 | Red local (varias PC) | Nube: celular, tablet y PC con los mismos datos al instante | Básico | ✅ (mejor) |

## Mermas por plan (v3.10)

| Apartado | Qué hace | Plan (llave del Hub) |
|---|---|---|
| Registrar merma | Producto → ¿por qué? (6 motivos con explicación) → ¿cuántos? → lo que se pierde antes de guardar | Básico (`stock`) |
| Resumen | Cuánto perdiste este mes, % de tus ventas con semáforo (meta < 1 %), vs. mes pasado, por motivo, 5 productos que más pierdes | Básico (`stock`) |
| Historial | Todas las mermas con filtros por período, motivo y búsqueda; quién la registró; no se borran | Básico (`stock`) |
| Por vencer | Lotes vencidos y por vencer con rebaja sugerida y "sacar del stock" | Básico (`stock`) |
| Análisis | Últimos 6 meses y por categoría | Pro (`copiloto`) |
| **Plan anti-mermas** | Acciones concretas en soles: retirar lo vencido, rebajar lo que vence, compras de más (con tu velocidad de venta), faltantes repetidos, daños repetidos, consumo alto, mermas sin costo, perecibles sin fecha, plata parada; + rutina diaria | Pro (`copiloto`) |
| Control | Mermas por persona, por día de la semana y "para revisar" (montos altos, de noche, motivo poco claro) | Empresa (`antifraude`) |

Lo que el plan no trae, el dueño lo ve con candado y "Disponible en el plan X"; los demás integrantes no lo ven.
No hizo falta cambiar el Hub: se usan las llaves que ya envía.

## Lo que falta, en orden de impacto (propuesta de plan)

1. **Cobrar al fiado desde la caja** (contado o crédito en el mismo cobro) — Básico.
2. **Pago mixto** (parte efectivo, parte Yape/Plin/tarjeta) — Básico.
3. **Fiados en cuotas** (semanal, quincenal, mensual) con adelantos — Básico; **interés por mora** — Pro.
4. **Venta por litro y por metro** con decimales (unidades SUNAT LTR y MTR) — Básico. Requiere una migración.
5. **Ubicación del producto** (pasillo / estante) en la ficha — Básico. Requiere una migración.
6. **Kardex y etiquetas en la app** (la web ya los tiene) — Básico.
7. **Historial por turno y exportar comprobantes a Excel** — Básico.
8. **Atajos de teclado en la app para PC** (los de la web ya están) — Básico.

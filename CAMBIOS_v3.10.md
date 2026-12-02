# FacturaVoz 3.10 — Mermas completas, categorías, app y web más livianas

## 1. Mermas: un módulo completo y entendible (app y web, mismos apartados)
Antes, "Vencimientos y mermas" solo dejaba registrar una merma si el producto tenía fecha de vencimiento, y no
explicaba qué era. Ahora es **Mermas** con cinco apartados y el botón **Registrar merma** siempre a mano:

- **Resumen** (Básico): cuánto perdiste este mes, qué % de tus ventas es (semáforo: menos de 1 % bien, 1–2 % atención,
  más de 2 % alto), comparación con el mes pasado, ¿por qué se perdió? y los 5 productos que más pierdes.
- **Historial** (Básico): todas las mermas con filtros (período, motivo, búsqueda) y quién las registró. No se borran.
- **Por vencer** (Básico): lotes vencidos y por vencer, rebaja sugerida y "sacar del stock".
- **Plan anti-mermas** (Pro): acciones concretas y en soles hechas con tus ventas, compras, fechas y mermas de 90 días
  (retirar lo vencido, rebajar lo que vence, compras de más según lo que vendes, faltantes y daños que se repiten,
  consumo alto, perecibles sin fecha, plata parada) + la rutina diaria anti-mermas. Además, 6 meses y por categoría.
- **Control** (Empresa): por persona, por día de la semana y las mermas "para revisar".

Registrar: producto → ¿por qué? (6 motivos con su explicación) → ¿cuántos? (con + y −) → se ve cuánto baja el stock y
cuánto dinero se pierde **antes** de guardar.

Planes: se usan las llaves que Solvex Hub ya envía (`stock`, `copiloto`, `antifraude`). **No hay que cambiar nada en el
Hub.** Lo que el plan no trae, el dueño lo ve con candado; el resto del equipo no lo ve.

Lógica: `app/lib/logic/shrink.dart` y `backend/src/lib/erp/shrink.ts`, probadas con los mismos casos.

## 2. Categorías al crear productos (como EasyPOS)
- La ficha empieza por **¿De qué categoría es?**: categorías que ya usas (con cuántos productos), sugeridas para tu rubro
  y "Otra categoría".
- "bebidas", " Bebidas " y "BEBIDAS" son la misma: ya no se duplican.
- Mismo orden en app y web: Qué es → Código y foto → Precio → Stock.
- Productos y caja filtran por categoría (con "Sin categoría"). La tienda en línea solo aparece si el plan la trae.

## 3. Más livianas (mismo diseño)
- **Web:** cada sección del ERP descargaba el código de todas (≈1 MB, 257 KB comprimido). Ahora solo el suyo:
  329 KB (88 KB comprimido), **66 % menos**. El lector de códigos de barras solo se descarga en caja y productos.
- **Web:** Productos se dibuja por páginas de 120 (antes, todos de una vez).
- **App:** el fondo ya no se repinta completo en cada movimiento del scroll; los fondos animados ya no tienen un reloj
  corriendo a 60 cuadros por segundo; la lista de productos solo arma las tarjetas que se ven; las fotos se firman en
  una sola llamada; la caja carga sus datos en paralelo.

## 4. Mensajes que entiende el cliente
La app ya no muestra "ejecuta la migración …sql en Supabase" al cliente final. Ve: "Esta función todavía no está activa
en tu cuenta. Escríbenos por WhatsApp y la activamos." (en modo desarrollo se sigue viendo el detalle técnico).

## 5. Caja web con atajos de teclado
F2 buscar · F4 cobrar · F6 efectivo · F7 Yape · F8 Plin · F9 tarjeta · F10 transferencia.

## Qué instalar
- **Base de datos:** nada nuevo (no hay migraciones en esta versión).
- **Hub:** nada nuevo.
- **Web:** desplegar como siempre.
- **App:** versión 3.10.0 (24).

Comparativa completa con EasyPOS y lo que falta, con su plan: `docs/COMPARATIVA_EASYPOS.md`.

---

# 3.10.1 — «+ Registrar merma» (app y web iguales)
- Botón **+ Registrar merma** arriba a la derecha: en la web junto a «En vivo», en la app en la barra superior.
- Ventana con el diseño de la interfaz (claro u oscuro) y cuatro campos: **Producto** (buscador por nombre o código,
  muestra el stock), **Cantidad** (no deja pasar más que el stock disponible), **Motivo** (Vencido, Roto / Dañado,
  Robo / Extravío, Consumo interno) y **Observación / nota** opcional. Antes de guardar dice cuánto baja el stock y la
  pérdida en soles.
- Al guardar, la base descuenta el stock y registra la fecha y el costo unitario del producto en un solo paso (sin
  duplicar si se reintenta). «Merma de este mes» y «Últimas mermas» se actualizan al instante.

# 3.10.2 — Boleta y factura según SUNAT (app y web, A4 y ticket)
Revisado contra la representación impresa que exige SUNAT; las cuatro plantillas (PDF A4 de la app, ticket térmico
de la app, A4 y ticket de la web) usan las mismas reglas (`app/lib/logic/sunat_print.dart` y
`backend/src/lib/fiscal/representation.ts`) y una lista de verificación probada.
- **Corregido:** en la web, la nota de crédito se imprimía como «BOLETA DE VENTA ELECTRÓNICA» y sin el documento que
  modifica. Ahora: «NOTA DE CRÉDITO ELECTRÓNICA», «Documento que modifica: Factura F001-00000012 · Motivo (01): …».
- **Corregido:** en la app (PDF y ticket) faltaba el **ICBPER** (impuesto a las bolsas): Gravada + IGV no sumaba el
  total impreso.
- Fecha **y hora** de emisión; unidad de medida en palabras (UNIDAD, KILOGRAMO, SERVICIO); valor unitario **y**
  precio unitario en el A4; moneda en el ticket; dirección del cliente.
- Factura a crédito: **monto neto pendiente de pago** y cada **cuota con su fecha de vencimiento**.
- Importe en letras con «SON:», QR de 10 campos con valor resumen, leyenda «Representación impresa de la …» según el
  tipo de comprobante.

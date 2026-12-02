import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../access.dart';
import '../app_state.dart';
import '../errors.dart';
import '../models.dart';
import '../growth.dart';
import '../services/growth_repo.dart';
import '../services/pro_repo.dart';
import '../services/repo.dart';
import '../services/live.dart';
import '../ui/motion.dart';
import '../ui/widgets.dart';
import '../ui/retail_visual.dart';
import '../ui/retail_layout.dart';
import '../ui/demo_pos_gallery.dart';
import '../ui/inventory_product_card.dart';
import '../ui/glass_widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'retail_purchases.dart';
import 'stock_lots.dart';
import '../services/product_codes.dart';
import 'product_codes_sheet.dart';
import '../services/v2_repo.dart';
import '../services/v2_api.dart';
import '../ui/barcode_scanner.dart';
import '../ui/category_picker.dart';
import '../logic/categories.dart';
import 'client_profile.dart' show StorageImage;

/// Detects the actual image format; never label a WebP as JPEG when restoring.
String productPhotoExtension(Uint8List bytes) {
  if (bytes.length >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50 &&
      bytes[2] == 0x4e && bytes[3] == 0x47) { return 'png'; }
  if (bytes.length >= 12 && bytes[0] == 0x52 && bytes[1] == 0x49 &&
      bytes[2] == 0x46 && bytes[3] == 0x46 &&
      bytes[8] == 0x57 && bytes[9] == 0x45 &&
      bytes[10] == 0x42 && bytes[11] == 0x50) { return 'webp'; }
  return 'jpg';
}

/// Elige un producto del catálogo (solo activos). Devuelve null si se cierra sin elegir.
Future<Product?> pickProduct(BuildContext context, String currency) {
  return showModalBottomSheet<Product>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _ProductPicker(currency: currency),
  );
}

class _ProductPicker extends StatefulWidget {
  const _ProductPicker({required this.currency});
  final String currency;

  @override
  State<_ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends State<_ProductPicker> {
  List<Product>? _all;
  String? _error;
  String _q = '';

  @override
  void initState() {
    super.initState();
    Repo.listProducts(activeOnly: true).then((r) {
      if (mounted) setState(() => _all = r);
    }).catchError((Object e) {
      if (mounted) setState(() => _error = friendly(e));
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final q = _q.trim().toLowerCase();
    final list = (_all ?? const <Product>[]).where((p) => q.isEmpty || p.name.toLowerCase().contains(q)).toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * .7,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 12 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Del catálogo', style: t.textTheme.titleLarge),
          const SizedBox(height: 12),
          TextField(
            onChanged: (v) => setState(() => _q = v),
            decoration: const InputDecoration(hintText: 'Buscar producto o servicio', prefixIcon: Icon(Icons.search_rounded), isDense: true),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _error != null
                ? Center(child: Text(_error!, textAlign: TextAlign.center))
                : _all == null
                    ? const SingleChildScrollView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, child: SkeletonList(count: 4))
                    : _all!.isEmpty
                        ? const EmptyState(title: 'Tu catálogo está vacío', body: 'Agrega productos y servicios en Ajustes → Productos y servicios.')
                        : ListView.builder(
                            itemCount: list.length,
                            itemBuilder: (_, i) {
                              final p = list[i];
                              return ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: CircleAvatar(
                                  backgroundColor: t.colorScheme.primary.withValues(alpha: .12),
                                  child: Icon(p.isService ? Icons.handyman_rounded : Icons.inventory_2_rounded, size: 20, color: t.colorScheme.primary),
                                ),
                                title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                                trailing: Money(money(round2(p.unitPrice * (1 + (AppState.instance.profile?.taxRate ?? 18) / 100)), widget.currency), size: 14),
                                onTap: () => Navigator.pop(context, p),
                              );
                            },
                          ),
          ),
        ]),
      ),
    );
  }
}

/// Catálogo de la empresa activa: crear, editar, archivar y borrar.
class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> with LiveReload<ProductsScreen> {
  List<Product>? _all;
  Map<String, Map<String, dynamic>> _catalogExtras = const {};
  String? _error;
  String _q = '';
  String _cat = '';
  final TextEditingController _search = TextEditingController();
  String? _activeOrg;
  int _loadGeneration = 0;

  /// A stock viewer must not see editing, deletion or stock mutation controls.
  /// The database remains the final authority for every write.
  bool get _canManageProducts =>
      Access.instance.licenseReady &&
      Access.instance.can('products_edit') &&
      (Access.instance.rubro != 'bodega' || Access.instance.has('stock'));

  @override
  List<String> get liveTables => const ['products'];

  @override
  Future<void> reloadLive() => _load();

  @override
  void initState() {
    super.initState();
    _activeOrg = Repo.activeOrgId;
    _all = LiveCache.get<List<Product>>('products.all');
    AppState.instance.addListener(_onCompanyChange);
    _load();
    startLive(); // tiempo real
  }

  void _onCompanyChange() {
    final org = Repo.activeOrgId;
    if (!mounted || _activeOrg == org) return;
    _activeOrg = org;
    _loadGeneration++;
    _search.clear();
    setState(() {
      _all = null;
      _catalogExtras = const {};
      _error = null;
      _q = '';
      _cat = '';
    });
    LiveHub.instance.start();
    _load();
  }

  @override
  void dispose() {
    AppState.instance.removeListener(_onCompanyChange);
    _search.dispose();
    stopLive();
    super.dispose();
  }

  Future<void> _load() async {
    final orgAtStart = Repo.activeOrgId;
    final generation = ++_loadGeneration;
    setState(() => _error = null);
    try {
      final r = await Repo.listProducts();
      final extras = await V2Repo.productExtras();
      if (!mounted || orgAtStart != Repo.activeOrgId ||
          generation != _loadGeneration) {
        return;
      }
      LiveCache.put('products.all', r);
      // Todas las fotos se firman en UNA sola llamada (antes: una por producto al hacer scroll).
      unawaited(V2Repo.prefetchSignedUrls([for (final e in extras.values) (e['image_path'] ?? '').toString()]));
      setState(() { _all = r; _catalogExtras = extras; });
    } catch (e) {
      if (mounted && orgAtStart == Repo.activeOrgId &&
          generation == _loadGeneration) {
        setState(() => _error = friendly(e));
      }
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _edit([Product? p]) async {
    if (!_canManageProducts) return;
    final name = TextEditingController(text: p?.name ?? '');
    // v3.8: se escribe el precio de venta CON IGV (lo que paga el cliente); en la base se guarda sin IGV para SUNAT.
    final taxRate = AppState.instance.profile?.taxRate ?? 18;
    double gross(double net) => round2(net * (1 + taxRate / 100));
    double net(double g) => round2(g / (1 + taxRate / 100));
    final price = TextEditingController(text: p == null || p.unitPrice == 0 ? '' : qtyText(gross(p.unitPrice)));
    final guided = p == null && Access.instance.rubro == 'bodega';
    var wizardStep = 0;
    // v3.10: el mismo orden que la ficha de la web. Primero la categoría, como en un POS de escritorio.
    const steps = ['Qué es', 'Código y foto', 'Precio', 'Stock', 'Revisar y guardar'];
    const lastStep = 4;
    var unit = p?.unit ?? (guided ? 'NIU' : 'ZZ');
    var isBag = p?.icbper ?? false;
    var track = p?.tracksStock ?? guided;
    final stock = TextEditingController(text: p?.stock == null ? '' : qtyText(p!.stock!));
    final reorder = TextEditingController(text: p?.reorderPoint == null ? '' : qtyText(p!.reorderPoint!));
    final cost = TextEditingController(text: p?.unitCost == null ? '' : qtyText(p!.unitCost!));
    var inStore = p?.inStore ?? false;
    // La tienda en línea es de otro plan: si el plan no la trae, no se pregunta.
    final hasStore = Access.instance.has('tienda');
    var err = '';
    // v2.0: código de barras, foto, categoría, descripción y precio por mayor.
    final extra = p == null ? null : await V2Repo.productExtra(p.id);
    if (!mounted) return;
    final counts = categoryCounts(_catalogExtras.values.map((e) => e['category'] as String?));
    String? category = cleanCategory(extra?['category'] as String?, counts.keys);
    final barcode = TextEditingController(text: (extra?['barcode'] ?? '') as String);
    final description = TextEditingController(text: (extra?['description'] ?? '') as String);
    final wholesale = TextEditingController(text: extra?['wholesale_price'] == null ? '' : qtyText(gross((extra!['wholesale_price'] as num).toDouble())));
    final wholesaleMin = TextEditingController(text: extra?['wholesale_min_qty'] == null ? '' : qtyText((extra!['wholesale_min_qty'] as num).toDouble()));
    final oldImage = extra?['image_path'] as String?;
    Uint8List? newImage;
    Uint8List? originalImage;
    var imageExt = 'jpg';
    var aiProcessed = false;
    var processingImage = false;
    String? imageError;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: guided ? Theme.of(context).colorScheme.surface : null,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final t = Theme.of(ctx);
          Widget heading(String text) => Padding(
            padding: const EdgeInsets.only(top: 18, bottom: 8),
            child: Text(text, style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          );
          // Los servicios no llevan stock: el asistente salta ese paso.
          int nextStep(int from, int dir) {
            final s = from + dir;
            return s == 3 && unit == 'ZZ' ? s + dir : s;
          }
          List<Widget> section(int i) => switch (i) {
            0 => [
              heading('¿De qué categoría es?'),
              CategoryPicker(
                counts: counts,
                rubro: Access.instance.rubro,
                value: category,
                onChanged: (c) => setS(() => category = c),
              ),
              const SizedBox(height: 14),
              TextField(controller: name, autofocus: p == null && !guided, maxLength: 200, textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Nombre', hintText: 'Ej.: Inca Kola 500 ml', counterText: '')),
              const SizedBox(height: 10),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'NIU', label: Text('Por unidad'), icon: Icon(Icons.inventory_2_rounded)),
                  ButtonSegment(value: 'KGM', label: Text('Por kilo'), icon: Icon(Icons.scale_rounded)),
                  ButtonSegment(value: 'ZZ', label: Text('Servicio'), icon: Icon(Icons.handyman_rounded)),
                ],
                selected: {unit},
                onSelectionChanged: (s) => setS(() { unit = s.first; if (unit == 'ZZ') track = false; }),
              ),
            ],
            1 => [
              if (guided) heading('Foto y código de barras'),
              // ── Foto (se comprime en el teléfono antes de subirla; se guarda en Storage privado) ──
              Row(children: [
                SizedBox(
                  width: 74,
                  height: 74,
                  child: newImage != null
                      ? ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.memory(newImage!, fit: aiProcessed ? BoxFit.contain : BoxFit.cover, cacheWidth: 222))
                      : (oldImage != null && oldImage.isNotEmpty
                          ? StorageImage(path: oldImage, fit: BoxFit.contain)
                          : Container(
                              decoration: BoxDecoration(color: t.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(14)),
                              child: const Icon(Icons.add_a_photo_rounded),
                            )),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Wrap(spacing: 8, runSpacing: 6, children: [
                    for (final src in const [ImageSource.camera, ImageSource.gallery])
                      OutlinedButton.icon(
                        onPressed: () async {
                          final x = await ImagePicker().pickImage(source: src, maxWidth: 1200, imageQuality: 75);
                          if (x == null) return;
                          final b = await x.readAsBytes();
                          if (!ctx.mounted) return;
                          setS(() {
                            newImage = b;
                            originalImage = b;
                            imageExt = productPhotoExtension(b);
                            aiProcessed = false;
                            imageError = null;
                          });
                        },
                        icon: Icon(src == ImageSource.camera ? Icons.photo_camera_rounded : Icons.photo_library_rounded, size: 18),
                        label: Text(src == ImageSource.camera ? 'Foto' : 'Galería'),
                      ),
                  ]),
                ),
              ]),
              if (newImage != null || (oldImage != null && oldImage.isNotEmpty)) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  OutlinedButton.icon(
                    onPressed: processingImage ? null : () async {
                      setS(() { processingImage = true; imageError = null; });
                      try {
                        final source = originalImage ?? newImage ?? await V2Repo.download(oldImage);
                        if (source == null || source.isEmpty) throw AppException('No se pudo recuperar la foto original.');
                        final imageFormat = productPhotoExtension(source);
                        final mime = imageFormat == 'png' ? 'image/png'
                            : imageFormat == 'webp' ? 'image/webp' : 'image/jpeg';
                        final png = await V2Api.removeProductBackground(source, mime: mime);
                        if (!ctx.mounted) return;
                        setS(() {
                          originalImage = source;
                          newImage = png;
                          imageExt = 'png';
                          aiProcessed = true;
                          imageError = null;
                        });
                      } catch (e) {
                        if (ctx.mounted) setS(() => imageError = friendly(e));
                      } finally {
                        if (ctx.mounted) setS(() => processingImage = false);
                      }
                    },
                    icon: processingImage
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.auto_fix_high_rounded),
                    label: Text(processingImage ? 'Quitando fondo…' : 'Quitar fondo con IA'),
                  ),
                  if (aiProcessed && originalImage != null)
                    TextButton.icon(
                      onPressed: processingImage ? null : () => setS(() {
                        newImage = originalImage;
                        imageExt = productPhotoExtension(originalImage!);
                        aiProcessed = false;
                        imageError = null;
                      }),
                      icon: const Icon(Icons.undo_rounded),
                      label: const Text('Usar foto original'),
                    ),
                ]),
                if (imageError != null) Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(imageError!, style: TextStyle(color: t.colorScheme.error)),
                ),
                if (aiProcessed) const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('Foto sin fondo lista. Se guarda al guardar el producto.'),
                ),
              ],
              if (unit != 'ZZ') ...[
                const SizedBox(height: 10),
                TextField(
                  controller: barcode,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Código de barras',
                    helperText: 'Escanéalo o usa tu lector (pistola) con el cursor aquí.',
                    suffixIcon: IconButton(
                      tooltip: 'Escanear con la cámara',
                      onPressed: () async {
                        final c = await scanBarcode(ctx);
                        if (c != null) setS(() => barcode.text = c);
                      },
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                    ),
                  ),
                ),
              ],
              if (hasStore) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: inStore,
                  onChanged: (v) => setS(() => inStore = v),
                  title: const Text('Mostrar en mi tienda en línea'),
                  subtitle: inStore ? Text(unit != 'ZZ' ? 'Para publicarlo necesita foto y código de barras.' : 'Para publicarlo necesita una foto.') : null,
                ),
                if (inStore) TextField(controller: description, maxLines: 2, maxLength: 400, decoration: const InputDecoration(labelText: 'Descripción para la tienda (opcional)', counterText: '')),
              ],
            ],
            2 => [
              if (guided) heading('¿A cuánto lo vendes?'),
              TextField(
                controller: price,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                decoration: InputDecoration(
                  labelText: taxRate > 0 ? 'Precio de venta (con IGV)' : 'Precio de venta',
                  helperText: taxRate > 0 ? 'Lo que paga tu cliente. Para SUNAT guardamos ${net(parseDecimal(price.text) ?? 0).toStringAsFixed(2)} sin IGV.' : 'Lo que paga tu cliente.',
                  prefixIcon: const Icon(Icons.payments_outlined),
                ),
                onChanged: (_) => setS(() {}),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: cost,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                onChanged: (_) => setS(() {}),
                decoration: const InputDecoration(labelText: 'Costo de compra (opcional)', helperText: 'Lo que te cuesta a ti. Así ves cuánto ganas.', prefixIcon: Icon(Icons.price_change_outlined)),
              ),
              Builder(builder: (_) {
                final c = parseDecimal(cost.text);
                final pr = net(parseDecimal(price.text) ?? 0);
                final m = marginOf(price: pr, cost: c);
                if (c == null || c <= 0) return const SizedBox.shrink();
                final color = m == null ? Colors.grey : (m < 0.15 ? const Color(0xFFD94A5E) : (m < 0.3 ? const Color(0xFFC57A12) : const Color(0xFF23956F)));
                return Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (m != null)
                      Text(
                        m < 0 ? 'Estás vendiendo a pérdida (${(m * 100).round()} %).' : 'Ganas ${(pr - c).toStringAsFixed(2)} por unidad (margen ${(m * 100).round()} %)',
                        style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, color: color),
                      ),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final target in const [0.2, 0.3, 0.4])
                        ActionChip(
                          label: Text('Precio para ganar ${(target * 100).round()} %: ${gross(priceForMargin(cost: c, margin: target)).toStringAsFixed(2)}'),
                          onPressed: () => setS(() => price.text = qtyText(gross(priceForMargin(cost: c, margin: target)))),
                        ),
                    ]),
                  ]),
                );
              }),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: wholesale,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: taxRate > 0 ? 'Precio por mayor con IGV (opcional)' : 'Precio por mayor (opcional)'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: wholesaleMin,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Desde cuántas unidades'),
                  ),
                ),
              ]),
              if (unit == 'NIU') SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: isBag,
                onChanged: (v) => setS(() => isBag = v),
                title: const Text('Es bolsa plástica'),
                subtitle: const Text('El comprobante declara el impuesto a la bolsa (S/ 0.50 c/u) dentro de su precio.'),
              ),
            ],
            3 => unit == 'ZZ' ? const <Widget>[] : [
              if (guided) heading('¿Cuántos tienes?'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: track,
                onChanged: (v) => setS(() => track = v),
                title: const Text('Controlar stock'),
                subtitle: const Text('Se descuenta al vender y te avisa cuando se acaba.'),
              ),
              if (track)
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: stock,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,-]'))],
                      decoration: InputDecoration(labelText: p == null ? 'Stock inicial' : 'Stock actual'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: reorder,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                      decoration: const InputDecoration(labelText: 'Avisarme cuando queden'),
                    ),
                  ),
                ]),
            ],
            _ => [
              heading('Revisa antes de guardar'),
              Text('Categoría: ${category ?? 'Sin categoría'}'),
              Text('Producto: ${name.text.trim()}'),
              if (unit != 'ZZ') Text('Código: ${barcode.text.trim().isEmpty ? 'Sin código' : barcode.text.trim()}'),
              Text('Precio de venta: S/ ${price.text.trim().isEmpty ? '0.00' : price.text.trim()}${taxRate > 0 ? ' (con IGV)' : ''}'),
              if (unit != 'ZZ') Text('Stock inicial: ${track ? (stock.text.trim().isEmpty ? '0' : stock.text.trim()) : 'Sin control'}'),
            ],
          };
          const sectionTitles = ['Qué es', 'Código y foto', 'Precio y costo', 'Stock'];
          return Padding(
          padding: EdgeInsets.fromLTRB(24, 4, 24, 24 + MediaQuery.of(ctx).viewInsets.bottom),
          child: SingleChildScrollView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (guided)
                Container(
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    color: t.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: t.colorScheme.outlineVariant),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(Icons.inventory_2_rounded, color: t.colorScheme.onPrimaryContainer, size: 27),
                      const SizedBox(width: 10),
                      Expanded(child: Text('Agregar producto a tu tienda',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: t.colorScheme.onPrimaryContainer))),
                    ]),
                    const SizedBox(height: 6),
                    Text('PASO ${wizardStep + 1} DE ${steps.length} · ${steps[wizardStep]}',
                      style: TextStyle(color: t.colorScheme.onPrimaryContainer, fontWeight: FontWeight.w800, fontSize: 12)),
                    const SizedBox(height: 12),
                    Row(children: [
                      for (var i = 0; i < steps.length; i++) ...[
                        if (i != 0) const SizedBox(width: 5),
                        Expanded(child: Container(
                          height: 7,
                          decoration: BoxDecoration(
                            color: i <= wizardStep ? t.colorScheme.primary : t.colorScheme.outlineVariant,
                            borderRadius: BorderRadius.circular(9),
                          ),
                        )),
                      ],
                    ]),
                  ]),
                )
              else
                Text(p == null ? 'Nuevo producto o servicio' : 'Editar ${p.name}', style: t.textTheme.titleLarge),
              if (guided)
                ...section(wizardStep)
              else
                for (var i = 0; i < sectionTitles.length; i++)
                  if (section(i).isNotEmpty) ...[
                    if (i > 0) heading(sectionTitles[i]),
                    ...section(i),
                  ],
              if (err.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(err, style: const TextStyle(color: Color(0xFFD94A5E)))),
              const SizedBox(height: 16),
              if (guided && wizardStep > 0)
                TextButton.icon(
                  onPressed: processingImage ? null : () => setS(() { wizardStep = nextStep(wizardStep, -1); err = ''; }),
                  icon: const Icon(Icons.arrow_back_rounded),
                  label: const Text('Anterior'),
                ),
              GradientButton(
                label: guided && wizardStep < lastStep ? 'Siguiente' : 'Guardar producto',
                icon: guided && wizardStep < lastStep ? Icons.arrow_forward_rounded : Icons.check_rounded,
                onPressed: processingImage ? null : () async {
                  if (guided && wizardStep < lastStep) {
                    if (wizardStep == 0 && name.text.trim().isEmpty) {
                      setS(() => err = 'Escribe el nombre del producto.');
                    } else if (wizardStep == 2 && (parseDecimal(price.text) == null ||
                        parseDecimal(price.text)! < 0)) {
                      setS(() => err = 'Escribe un precio válido para continuar.');
                    } else {
                      setS(() { wizardStep = nextStep(wizardStep, 1); err = ''; });
                    }
                    return;
                  }
                  final v = price.text.trim().isEmpty ? 0.0 : parseDecimal(price.text);
                  final hasImage = newImage != null || (oldImage != null && oldImage.isNotEmpty);
                  if (name.text.trim().isEmpty) {
                    setS(() => err = 'El nombre es obligatorio');
                  } else if (v == null || v < 0 || v > 10000000) {
                    setS(() => err = 'Escribe un precio válido');
                  } else if (inStore && !hasImage) {
                    setS(() => err = 'Para mostrarlo en la tienda agrega una foto (o apaga "Mostrar en mi tienda").');
                  } else if (inStore && unit != 'ZZ' && barcode.text.trim().isEmpty) {
                    setS(() => err = 'Para mostrarlo en la tienda agrega su código de barras (o apaga "Mostrar en mi tienda").');
                  } else if (wholesale.text.trim().isNotEmpty && (parseDecimal(wholesale.text) == null || parseDecimal(wholesaleMin.text) == null)) {
                    setS(() => err = 'Para el precio por mayor indica también desde cuántas unidades.');
                  } else {
                    // Un código de barras solo puede ser de un producto: se avisa ANTES de guardar nada.
                    final code = barcode.text.trim();
                    if (code.isNotEmpty) {
                      setS(() => err = 'Revisando el código de barras…');
                      CodeOwner? taken;
                      try {
                        taken = await ProductCodes.owner(code, except: p?.id);
                      } catch (_) {}
                      if (taken != null) {
                        setS(() => err = codeTakenMessage(code, taken!.name));
                        return;
                      }
                      setS(() => err = '');
                    }
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  }
                },
              ),
            ]),
          ),
        );
        },
      ),
    );
    final values = (name.text, price.text.trim().isEmpty ? 0.0 : net(parseDecimal(price.text) ?? 0.0), unit);
    final stockValue = track && unit != 'ZZ' ? (parseDecimal(stock.text) ?? 0.0) : null;
    final reorderValue = track && unit != 'ZZ' ? parseDecimal(reorder.text) : null;
    final stockChanged = stockValue != p?.stock || reorderValue != p?.reorderPoint;
    final costValue = parseDecimal(cost.text);
    final growthChanged = costValue != p?.unitCost || inStore != (p?.inStore ?? true);
    final extraFields = <String, dynamic>{
      if (unit == 'NIU') 'icbper': isBag,
      'barcode': barcode.text.trim().isEmpty ? null : barcode.text.trim(),
      'category': cleanCategory(category, counts.keys),
      'description': description.text.trim().isEmpty ? null : description.text.trim(),
      'wholesale_price': parseDecimal(wholesale.text) == null ? null : net(parseDecimal(wholesale.text)!),
      'wholesale_min_qty': parseDecimal(wholesale.text) == null ? null : parseDecimal(wholesaleMin.text),
    };
    final imageToUpload = newImage;
    final originalToUpload = aiProcessed ? originalImage : null;
    final imageUploadExt = imageExt;
    final wasProcessed = aiProcessed;
    disposeAfterClose([name, price, stock, reorder, cost, barcode, description, wholesale, wholesaleMin]);
    if (ok != true) return;
    try {
      final id = await Repo.saveProduct(id: p?.id, name: values.$1, unitPrice: values.$2, unit: values.$3);
      try {
        String? originPath;
        if (originalToUpload != null) {
          originPath = await V2Repo.upload('productos-originales', originalToUpload,
              ext: productPhotoExtension(originalToUpload));
        }
        if (imageToUpload != null) {
          extraFields['image_path'] = await V2Repo.upload('productos', imageToUpload, ext: imageUploadExt);
        }
        await V2Repo.saveProductExtra(id, extraFields);
        // Metadata is optional for deployments that have not installed
        // the additive 20261129 migration. image_path always remains usable.
        if (wasProcessed && originPath != null && extraFields['image_path'] != null) {
          try {
            await V2Repo.saveProductExtra(id, {
              'image_original_path': originPath,
              'image_clean_path': extraFields['image_path'],
            });
          } catch (e) {
            _snack(forUser('Foto guardada.', 'ejecuta 20261129 para conservar la foto original'));
          }
        }
      } catch (e) {
        _snack(e.toString().contains('23505') ? 'Guardado sin el código de barras: ese código ya lo tiene otro producto.' : 'Guardado. ${V2Repo.missingHint(e)}');
      }
      if (stockChanged) {
        try {
          await ProRepo.setStockConfig(id, stock: stockValue, reorderPoint: reorderValue);
        } catch (e) {
          if (ProRepo.isMissingMigration(e) || e.toString().contains('stock')) {
            _snack('Guardado, pero el control de stock no está activo en tu cuenta. ${setupMissing('migración 20261101_negocio_pro.sql')}');
            _load();
            return;
          }
          rethrow;
        }
      }
      if (growthChanged) {
        try {
          await GrowthRepo.setCostAndStore(id, unitCost: costValue, inStore: inStore);
        } catch (e) {
          if (ProRepo.isMissingMigration(e) || e.toString().contains('unit_cost') || e.toString().contains('in_store')) {
            _snack('Guardado, pero el costo y la tienda no están activos en tu cuenta. ${setupMissing('migración 20261102_revolucion.sql')}');
            _load();
            return;
          }
          rethrow;
        }
      }
      _snack('Guardado');
      _load();
    } catch (e) {
      _snack('No se pudo guardar. ${friendly(e)}');
    }
  }

  Future<void> _more(Product p) async {
    if (!_canManageProducts) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Editar'), onTap: () => Navigator.pop(ctx, 'edit')),
          if (p.tracksStock)
            ListTile(
              leading: const Icon(Icons.move_down_rounded),
              title: const Text('Registrar entrada de stock'),
              subtitle: Text('Stock actual: ${qtyText(p.stock ?? 0)}'),
              onTap: () => Navigator.pop(ctx, 'stock'),
            ),
          if (p.tracksStock && (p.stock ?? 0) > 0)
            ListTile(
              leading: const Icon(Icons.remove_circle_outline_rounded),
              title: const Text('Registrar merma'),
              subtitle: const Text('Ya no se puede vender: vencido, roto, perdido o lo usaste'),
              onTap: () => Navigator.pop(ctx, 'loss'),
            ),
          if (!p.isService)
            ListTile(
              leading: const Icon(Icons.qr_code_2_rounded),
              title: const Text('Códigos de barras'),
              subtitle: const Text('Agrega los códigos de otras presentaciones escaneando'),
              onTap: () => Navigator.pop(ctx, 'codes'),
            ),
          if (p.tracksStock && Access.instance.has('stock'))
            ListTile(
              leading: const Icon(Icons.event_rounded),
              title: const Text('Anotar fecha de vencimiento'),
              subtitle: const Text('Te avisamos antes de que venza'),
              onTap: () => Navigator.pop(ctx, 'lot'),
            ),
          ListTile(
            leading: Icon(p.active ? Icons.archive_outlined : Icons.unarchive_outlined),
            title: Text(p.active ? 'Archivar (ocultar al facturar)' : 'Reactivar'),
            onTap: () => Navigator.pop(ctx, 'toggle'),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded, color: Color(0xFFD94A5E)),
            title: const Text('Borrar', style: TextStyle(color: Color(0xFFD94A5E))),
            onTap: () => Navigator.pop(ctx, 'delete'),
          ),
        ]),
      ),
    );
    if (!_canManageProducts) return;
    try {
      switch (action) {
        case 'edit':
          await _edit(p);
        case 'stock':
          await _adjust(p);
        case 'loss':
          if (!mounted) return;
          if (await showLossSheet(context, productId: p.id, productName: p.name, stock: p.stock, unitCost: p.unitCost, unit: p.unit) == true) _load();
        case 'codes':
          if (!mounted) return;
          await showProductCodes(context, product: p, mainCode: (_catalogExtras[p.id]?['barcode'] ?? '').toString());
        case 'lot':
          if (!mounted) return;
          await showAddLotSheet(context, productId: p.id, productName: p.name, unit: p.unit);
        case 'toggle':
          await Repo.setProductActive(p.id, !p.active);
          _load();
        case 'delete':
          await Repo.deleteProduct(p.id);
          _snack('Producto borrado');
          _load();
      }
    } catch (e) {
      _snack(friendly(e));
    }
  }

  /// Entrada manual de stock (conteo o reposición sin compra). Las salidas van como merma con motivo
  /// (showLossSheet): una salida sin motivo escondía vencidos, robos y consumo interno.
  Future<void> _adjust(Product p) async {
    if (!_canManageProducts) return;
    final qty = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 24 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(p.name, style: Theme.of(ctx).textTheme.titleLarge),
            Text('Stock actual: ${qtyText(p.stock ?? 0)}', style: Theme.of(ctx).textTheme.bodySmall),
            const SizedBox(height: 14),
            Text('Suma unidades sin registrar una compra. Para lo que sale (vencido, dañado, robo) usa «Registrar merma».',
              style: Theme.of(ctx).textTheme.bodySmall),
            const SizedBox(height: 12),
            TextField(
              controller: qty,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              decoration: const InputDecoration(labelText: 'Cantidad'),
            ),
            const SizedBox(height: 14),
            GradientButton(label: 'Registrar', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, true)),
          ]),
        ),
      ),
    );
    final v = parseDecimal(qty.text);
    disposeAfterClose([qty]);
    if (ok != true || v == null || v <= 0) return;
    try {
      final now = await ProRepo.stockAdjust(p.id, v);
      Haptics.success();
      _snack('Stock actualizado: ${qtyText(now ?? 0)}');
      _load();
    } catch (e) {
      _snack(friendly(e));
    }
  }

  Widget _card(Product p, int i) {
    final photoPath = (_catalogExtras[p.id]?['image_path'] ?? '').toString();
    return Reveal(
      key: ValueKey(p.id),
      index: i < 8 ? i : 8,
      child: FvInventoryProductCard(
        name: p.name,
        price: round2(p.unitPrice * (1 + (AppState.instance.profile?.taxRate ?? 18) / 100)).toStringAsFixed(2),
        isService: p.isService,
        active: p.active,
        category: (_catalogExtras[p.id]?['category'] ?? '').toString(),
        barcode: (_catalogExtras[p.id]?['barcode'] ?? '').toString(),
        stockLabel: p.tracksStock
            ? (p.stock != null && p.stock! < 0
                ? 'Regularizar ${qtyText(-p.stock!)}'
                : 'Stock ${qtyText(p.stock ?? 0)}')
            : null,
        lowStock: p.lowStock,
        stockIsCritical: p.stock != null && p.stock! < 0,
        marginLabel: p.margin == null ? null : 'Margen ${(p.margin! * 100).round()} %',
        photo: photoPath.isNotEmpty
            ? IgnorePointer(child: StorageImage(
                path: photoPath,
                fit: BoxFit.contain,
                placeholder: FvProductPhotoFallback(name: p.name),
              ))
            : null,
        onOpen: _canManageProducts ? () => _more(p) : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final all = _all;
    final q = _q.trim().toLowerCase();
    String catOf(Product p) => (_catalogExtras[p.id]?['category'] ?? '').toString();
    final counts = categoryCounts([for (final p in all ?? const <Product>[]) catOf(p)]);
    final cats = categoryOptions(counts, null).used;
    final uncategorized = (all ?? const <Product>[]).where((p) => catOf(p).trim().isEmpty).length;
    // Busca por nombre, categoría o código de barras, como en la caja.
    final list = (all ?? const <Product>[]).where((p) => inCategory(catOf(p), _cat) && (q.isEmpty ||
        p.name.toLowerCase().contains(q) || catOf(p).toLowerCase().contains(q) ||
        (_catalogExtras[p.id]?['barcode'] ?? '').toString().contains(q))).toList();
    return Scaffold(
      backgroundColor: widget.embedded && Access.instance.rubro == 'bodega'
          ? Colors.transparent : null,
      appBar: widget.embedded ? null : AppBar(title: LayoutBuilder(builder: (context, bounds) =>
        Text(bounds.maxWidth < MediaQuery.textScalerOf(context).scale(198)
            ? 'Productos' : 'Productos y servicios', semanticsLabel: 'Productos y servicios')), actions: [
        if (Access.instance.has('stock') && Access.instance.can('products_edit'))
          IconButton(
            tooltip: 'Compras y recepción', icon: const Icon(Icons.local_shipping_outlined),
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RetailPurchasesScreen()));
              _load();
            },
          ),
      ]),
      floatingActionButton: !widget.embedded && Access.instance.rubro != 'bodega' && _canManageProducts
          ? FloatingActionButton.extended(
              onPressed: () => _edit(),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Nuevo'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: _load,
        child: RetailResponsiveFrame(maxWidth: 1160, child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [SliverPadding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), sliver: SliverList.list(children: [
            if (Access.instance.rubro == 'bodega') ...[
              RetailVisual.hero(
                chapter: RetailChapter.inventory,
                context: context,
                eyebrow: 'Inventario · Bodega / Tienda',
                title: 'Tus productos',
                subtitle: 'Consulta existencias, precios y movimientos desde un único catálogo.',
                icon: Icons.inventory_2_rounded,
                footer: Row(children: [
                  Expanded(child: RetailVisual.microStat('Productos activos',
                      all == null ? '—' : '${all.where((p) => p.active).length}')),
                  const SizedBox(width: 12),
                  Expanded(child: RetailVisual.microStat('Stock bajo',
                      all == null ? '—' : '${all.where((p) => p.active && p.tracksStock && p.lowStock).length}')),
                ]),
              ),
              if (_canManageProducts || (Access.instance.has('stock') && Access.instance.can('products_edit'))) ...[
                const SizedBox(height: 14),
                Wrap(spacing: 9, runSpacing: 9, children: [
                  if (_canManageProducts)
                    FilledButton.icon(
                      key: const ValueKey('bodega-new-product'),
                      onPressed: () => _edit(),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Agregar producto'),
                    ),
                  if (Access.instance.has('stock') && Access.instance.can('products_edit'))
                    OutlinedButton.icon(
                      key: const ValueKey('bodega-open-purchases'),
                      onPressed: () async {
                        await Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => const RetailPurchasesScreen(),
                        ));
                        _load();
                      },
                      icon: const Icon(Icons.local_shipping_outlined),
                      label: const Text('Registrar compra'),
                    ),
                ]),
              ],
            ] else ...[
              SectorPhotoBanner(rubro: Access.instance.rubro,
                title: 'Tu catálogo, con identidad',
                subtitle: 'Organiza productos, servicios, precios y fotos reales.',
                height: 136),
            ],
            const SizedBox(height: 16),
            if (all != null && Access.instance.isAdmin &&
                Access.instance.has('stock') &&
                all.any((p) => p.stock != null && p.stock! < 0))
              SoftCard(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Hay productos por regularizar',
                      style: t.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                    '${all.where((p) => p.stock != null && p.stock! < 0).length} '
                    'artículo(s) vendidos con stock insuficiente. '
                    'La venta queda registrada: repón mercadería o revisa el conteo.',
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => const RetailPurchasesScreen(),
                      ));
                      _load();
                    },
                    icon: const Icon(Icons.local_shipping_outlined),
                    label: const Text('Registrar recepción'),
                  ),
                ],
              )),
            TextField(
              controller: _search,
              onChanged: (v) => setState(() => _q = v),
              decoration: const InputDecoration(hintText: 'Buscar por nombre, categoría o código', prefixIcon: Icon(Icons.search_rounded), isDense: true),
            ),
            // Categorías (v3.10): las mismas que en la caja y en la web.
            if (cats.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 44,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text('Todas · ${all?.length ?? 0}'), selected: _cat.isEmpty, onSelected: (_) => setState(() => _cat = ''))),
                  for (final c in cats)
                    Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text('$c · ${counts[c]}'), selected: _cat.isNotEmpty && categoryKey(_cat) == categoryKey(c), onSelected: (_) => setState(() => _cat = c))),
                  if (uncategorized > 0)
                    Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text('Sin categoría · $uncategorized'), selected: _cat == noCategory, onSelected: (_) => setState(() => _cat = noCategory))),
                ]),
              ),
            ],
            const SizedBox(height: 14),
            if (_error != null)
              SoftCard(
                child: Column(children: [
                  Text(_error!, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: const Text('Reintentar')),
                ]),
              )
            else if (all == null)
              const SkeletonList()
            else if (all.isEmpty && Access.instance.rubro == 'bodega')
              const FvDemoInventoryGallery()
            else if (all.isEmpty)
              const EmptyState(title: 'Tu catálogo está vacío', body: 'Guarda tus productos y servicios con su precio y elígelos al facturar, sin dictar el precio cada vez.')
            else if (list.isEmpty)
              Padding(padding: const EdgeInsets.only(top: 40), child: Text('Nada coincide con tu búsqueda.', textAlign: TextAlign.center, style: t.textTheme.bodyMedium))
          ])),
          if (all != null && _error == null && list.isNotEmpty && !(all.isEmpty && Access.instance.rubro == 'bodega'))
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
              // Solo se construyen las tarjetas que se ven (antes se armaban todas de una vez: lento con cientos).
              sliver: SliverLayoutBuilder(builder: (context, constraints) {
                final columns = retailCardColumnCount(constraints.crossAxisExtent);
                final rows = (list.length + columns - 1) ~/ columns;
                return SliverList.builder(
                  itemCount: rows,
                  itemBuilder: (context, row) => Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      for (var col = 0; col < columns; col++) ...[
                        if (col > 0) const SizedBox(width: 10),
                        Expanded(child: row * columns + col < list.length
                            ? _card(list[row * columns + col], row * columns + col)
                            : const SizedBox.shrink()),
                      ],
                    ]),
                  ),
                );
              }),
            )
          else
            const SliverToBoxAdapter(child: SizedBox(height: 100)),
          ],
        )),
      ),
    );
  }
}

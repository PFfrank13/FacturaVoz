// Selector de categoría (v3.10): toca una categoría que ya usas, una sugerida para tu rubro o escribe otra.
// Mismo comportamiento que la web (components/erp/CategoryPicker.tsx). Sin duplicados: "bebidas" = "Bebidas".
import 'package:flutter/material.dart';

import '../logic/categories.dart';

class CategoryPicker extends StatefulWidget {
  const CategoryPicker({
    super.key,
    required this.counts,
    required this.rubro,
    required this.value,
    required this.onChanged,
  });

  /// Categorías en uso con su número de productos.
  final Map<String, int> counts;
  final String? rubro;

  /// Categoría elegida (null = sin categoría).
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  State<CategoryPicker> createState() => _CategoryPickerState();
}

class _CategoryPickerState extends State<CategoryPicker> {
  final _other = TextEditingController();
  bool _writing = false;

  @override
  void dispose() {
    _other.dispose();
    super.dispose();
  }

  void _pick(String? c) {
    setState(() => _writing = false);
    widget.onChanged(c);
  }

  void _commitOther() {
    final all = [...widget.counts.keys, ...?suggestedCategories[widget.rubro]];
    final c = cleanCategory(_other.text, all);
    if (c == null) return;
    _other.clear();
    _pick(c);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final opts = categoryOptions(widget.counts, widget.rubro);
    final value = widget.value;
    final valueKey = value == null ? null : categoryKey(value);
    // Una categoría recién escrita (aún sin productos) también se ve como elegida.
    final isNew = value != null &&
        !opts.used.any((u) => categoryKey(u) == valueKey) &&
        !opts.suggested.any((s) => categoryKey(s) == valueKey);
    Widget chip(String label, {int? count, bool suggested = false}) {
      final selected = valueKey != null && categoryKey(label) == valueKey;
      return ChoiceChip(
        label: Text(count == null ? label : '$label · $count'),
        selected: selected,
        avatar: suggested && !selected ? const Icon(Icons.add_rounded, size: 16) : null,
        onSelected: (_) => _pick(selected ? null : label),
      );
    }

    return Semantics(
      container: true,
      label: 'Categoría del producto',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final u in opts.used) chip(u, count: widget.counts[u]),
          if (isNew) chip(value),
          for (final s in opts.suggested) chip(s, suggested: true),
          ActionChip(
            avatar: const Icon(Icons.edit_rounded, size: 16),
            label: const Text('Otra categoría'),
            onPressed: () => setState(() => _writing = true),
          ),
        ]),
        if (_writing) ...[
          const SizedBox(height: 10),
          TextField(
            controller: _other,
            autofocus: true,
            maxLength: categoryMaxLength,
            textCapitalization: TextCapitalization.sentences,
            onSubmitted: (_) => _commitOther(),
            decoration: InputDecoration(
              labelText: 'Nombre de la categoría',
              hintText: 'Ej.: Mascotas',
              counterText: '',
              suffixIcon: IconButton(tooltip: 'Usar esta categoría', onPressed: _commitOther, icon: const Icon(Icons.check_rounded)),
            ),
          ),
        ],
        const SizedBox(height: 6),
        Text(
          value == null ? 'Sin categoría: puedes elegirla después.' : 'Se verá en la caja dentro de «$value».',
          style: t.textTheme.bodySmall,
        ),
      ]),
    );
  }
}

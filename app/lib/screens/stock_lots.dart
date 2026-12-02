// Mermas y vencimientos (v3.6, rediseño v3.10): qué es una merma, cuánto se perdió este mes, registrar cualquier merma
// en tres toques y lo que vence pronto.
// Misma base que el ERP web (Inventario). Investigación: docs/INVESTIGACION_RETAIL.md, filas 3 y 4.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../access.dart';
import '../app_state.dart';
import '../errors.dart';
import '../models.dart';
import '../services/live.dart';
import '../services/repo.dart';
import '../services/stock_lots.dart';
import '../logic/shrink.dart';
import '../models_pro.dart' show ProductVelocity;
import '../services/pro_repo.dart';
import '../services/v2_repo.dart';
import 'license_gate.dart' show PlanScreen;
import '../ui/ds.dart';
import '../ui/motion.dart';
import '../ui/retail_layout.dart';
import '../ui/retail_visual.dart';
import '../ui/widgets.dart';

String get _cur => AppState.instance.profile?.currency.isNotEmpty == true ? AppState.instance.profile!.currency : 'PEN';
const _months = ['ene.', 'feb.', 'mar.', 'abr.', 'may.', 'jun.', 'jul.', 'ago.', 'set.', 'oct.', 'nov.', 'dic.'];

/// «27 nov. 2026».
String dayMonthYear(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';
/// 'AAAA-MM-DD'.
String isoDay(DateTime d) => isoDate(d);

String daysText(int d) => d < 0
    ? (d == -1 ? 'venció ayer' : 'venció hace ${-d} días')
    : d == 0 ? 'vence hoy' : d == 1 ? 'vence mañana' : 'vence en $d días';

Color bucketColor(String bucket) => switch (bucket) {
      'vencido' => const Color(0xFFE5484D),
      'semana' => const Color(0xFFF5A524),
      'mes' => const Color(0xFF5B9BFF),
      _ => const Color(0xFF2FBF8F),
    };

/// Ícono de cada motivo de merma (las tarjetas grandes del formulario).
IconData lossReasonIcon(String reason) => switch (reason) {
      'vencido' => Icons.event_busy_rounded,
      'danado' => Icons.broken_image_rounded,
      'robo' => Icons.person_search_rounded,
      'consumo' => Icons.local_cafe_rounded,
      'canje' => Icons.assignment_return_rounded,
      _ => Icons.more_horiz_rounded,
    };

/// Mermas (v3.10): un módulo completo, en apartados que se entienden solos.
///   Resumen · Historial · Por vencer (Básico, función «stock») · Plan anti-mermas (Pro, «copiloto») ·
///   Control (Empresa, «antifraude»). Lo que el plan no trae lo ve el dueño con candado y «Disponible en el plan X».
/// El botón «Registrar merma» está siempre a mano.
class StockLotsScreen extends StatefulWidget {
  const StockLotsScreen({super.key, this.embedded = false});
  final bool embedded;

  @override
  State<StockLotsScreen> createState() => _StockLotsScreenState();
}

class _StockLotsScreenState extends State<StockLotsScreen> with LiveReload<StockLotsScreen> {
  List<LotStatus>? _lots;
  List<ShrinkRow> _rows = const [];
  double? _salesThis;
  double? _salesLast;
  Map<String, double> _perDay = const {};
  List<PlanProduct> _products = const [];
  String? _error;
  String? _activeOrg;
  int _gen = 0;

  bool get _canEdit => Access.instance.can('products_edit');
  bool get _hasPlan => Access.instance.has('copiloto');
  bool get _hasControl => Access.instance.has('antifraude');
  bool get _owner => Access.instance.isAdmin;

  @override
  List<String> get liveTables => const ['product_lots', 'stock_losses', 'products'];

  @override
  Future<void> reloadLive() => _load();

  void _onCompanyChange() {
    final org = Repo.activeOrgId;
    if (!mounted || org == _activeOrg) return;
    _activeOrg = org;
    _gen++;
    setState(() { _lots = null; _rows = const []; _error = null; });
    _load();
  }

  @override
  void initState() {
    super.initState();
    _activeOrg = Repo.activeOrgId;
    AppState.instance.addListener(_onCompanyChange);
    _load();
    startLive();
  }

  @override
  void dispose() {
    AppState.instance.removeListener(_onCompanyChange);
    stopLive();
    super.dispose();
  }

  Future<void> _load() async {
    final org = Repo.activeOrgId;
    final gen = ++_gen;
    final now = DateTime.now().toUtc();
    final months = lastMonths(now, 6);
    final since = '${months.first}-01T05:00:00Z';
    String first(String ym) => '$ym-01';
    String next(String ym) {
      final y = int.parse(ym.substring(0, 4)), m = int.parse(ym.substring(5, 7));
      final d = DateTime.utc(y, m + 1, 1);
      return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-01';
    }
    final cur = AppState.instance.profile?.currency.isNotEmpty == true ? AppState.instance.profile!.currency : 'PEN';
    final finance = Access.instance.can('finance');
    try {
      // Todo en paralelo; lo opcional no tumba la pantalla si falla.
      final res = await Future.wait<Object?>([
        StockLotsRepo.status(),
        StockLotsRepo.shrinkRows(sinceIso: since).catchError((Object _) => const <ShrinkRow>[]),
        finance ? V2Repo.salesSummary(first(months[5]), next(months[5]), cur) : Future<Object?>.value(null),
        finance ? V2Repo.salesSummary(first(months[4]), next(months[4]), cur) : Future<Object?>.value(null),
        _hasPlan ? ProRepo.productVelocity(days: 30).catchError((Object _) => const <ProductVelocity>[]) : Future<Object?>.value(const <ProductVelocity>[]),
        _hasPlan ? Repo.listProducts(activeOnly: true).catchError((Object _) => const <Product>[]) : Future<Object?>.value(const <Product>[]),
        _hasPlan ? V2Repo.productExtras().catchError((Object _) => const <String, Map<String, dynamic>>{}) : Future<Object?>.value(const <String, Map<String, dynamic>>{}),
      ]);
      if (!mounted || org != Repo.activeOrgId || gen != _gen) return;
      double? total(Object? s) => s is Map ? ((s['sales_total'] as num?) ?? 0).toDouble() : null;
      final extras = res[6] as Map<String, Map<String, dynamic>>;
      setState(() {
        _lots = res[0] as List<LotStatus>;
        _rows = res[1] as List<ShrinkRow>;
        _salesThis = total(res[2]);
        _salesLast = total(res[3]);
        _perDay = {for (final v in res[4] as List<ProductVelocity>) v.id: v.perDay};
        _products = [
          for (final p in res[5] as List<Product>)
            if (p.tracksStock) PlanProduct(id: p.id, name: p.name, category: extras[p.id]?['category'] as String?, stock: p.stock, unitCost: p.unitCost),
        ];
        _error = null;
      });
    } catch (e) {
      if (mounted && org == Repo.activeOrgId && gen == _gen) setState(() => _error = friendly(e));
    }
  }

  /// «+ Registrar merma»: la merma aparece al instante en «Merma de este mes» y «Últimas mermas»; luego se confirma
  /// con los datos del servidor.
  Future<void> _register() async => _added(await showRegisterLoss(context));

  Future<void> _added(ShrinkRow? row) async {
    if (row == null || !mounted) return;
    setState(() => _rows = [row, ..._rows]);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final tabs = <(String, Widget)>[
      ('Resumen', _SummaryTab(state: this)),
      ('Historial', _HistoryTab(rows: _rows)),
      ('Por vencer', _ExpiryTab(lots: _lots ?? const [], canEdit: _canEdit, onChanged: _load)),
      if (_hasPlan || _owner) ('Plan anti-mermas', _hasPlan ? _PlanTab(state: this) : const _LockedTab(plan: 'Pro', what: _planPitch)),
      if (_owner) ('Control', _hasControl ? _ControlTab(rows: _rows) : const _LockedTab(plan: 'Empresa', what: _controlPitch)),
    ];
    final body = _error != null
        ? Center(child: DsStateView.error(message: _error!, onRetry: _load))
        : _lots == null
            ? const SkeletonList()
            : Column(children: [
                TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [for (final t in tabs) Tab(text: t.$1)]),
                Expanded(child: TabBarView(children: [
                  for (final t in tabs) RefreshIndicator(onRefresh: _load, child: RetailResponsiveFrame(maxWidth: 1040, child: t.$2)),
                ])),
              ]);
    // «+ Registrar merma» arriba a la derecha (como en la web, junto a «En vivo»).
    final register = _canEdit
        ? Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton.icon(key: const ValueKey('register-loss'), onPressed: _register, icon: const Icon(Icons.add_rounded), label: const Text('Registrar merma')),
          )
        : null;
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        backgroundColor: widget.embedded ? Colors.transparent : null,
        appBar: widget.embedded ? null : AppBar(title: const Text('Mermas'), actions: [
          if (register != null) register,
        ]),
        body: widget.embedded && register != null
            ? Column(children: [Align(alignment: Alignment.centerRight, child: Padding(padding: const EdgeInsets.fromLTRB(16, 8, 8, 0), child: register)), Expanded(child: body)])
            : body,
      ),
    );
  }
}

const _planPitch = 'Tu plan anti-mermas: qué hacer esta semana, producto por producto y en soles — lo que vence y cuánto rebajarlo, '
    'qué estás comprando de más, qué falta seguido y qué no se vende. Además, el análisis de 6 meses y por categoría.';
const _controlPitch = 'Control de mermas: quién registra cuánto, en qué días y horarios, y las mermas que conviene revisar '
    '(montos altos, fuera de horario o sin motivo claro).';

Widget _section(BuildContext context, String title, [String? subtitle]) {
  final t = Theme.of(context);
  return Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
      if (subtitle != null) Text(subtitle, style: t.textTheme.bodySmall),
    ]),
  );
}

/// Barra horizontal simple: etiqueta, valor y su parte del total.
class _Bar extends StatelessWidget {
  const _Bar({required this.label, required this.value, required this.fraction, this.icon, this.color});
  final String label;
  final String value;
  final double fraction;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = color ?? t.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          if (icon != null) ...[Icon(icon, size: 18, color: c), const SizedBox(width: 8)],
          Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
        ]),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(value: fraction.clamp(0, 1).toDouble(), minHeight: 6, color: c, backgroundColor: c.withValues(alpha: .12)),
        ),
      ]),
    );
  }
}

Color _levelColor(String? level) => switch (level) {
      'ok' => const Color(0xFF23956F),
      'atencion' => const Color(0xFFC57A12),
      'alto' => const Color(0xFFD94A5E),
      _ => const Color(0xFF5B6B8C),
    };

// ───────────── Resumen ─────────────
class _SummaryTab extends StatelessWidget {
  const _SummaryTab({required this.state});
  final _StockLotsScreenState state;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final o = shrinkOverview(state._rows, DateTime.now().toUtc(), salesThisMonth: state._salesThis, salesLastMonth: state._salesLast);
    final lots = activeLots(state._lots ?? const []);
    final expired = lots.where((l) => l.daysLeft < 0).length;
    final week = lots.where((l) => l.daysLeft >= 0 && l.daysLeft <= 7).length;
    final maxReason = o.byReason.isEmpty ? 1.0 : o.byReason.first.value.clamp(0.01, double.infinity).toDouble();
    final maxProduct = o.topProducts.isEmpty ? 1.0 : o.topProducts.first.value.clamp(0.01, double.infinity).toDouble();
    final change = o.change;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: [
      RetailVisual.hero(
        context: context,
        chapter: RetailChapter.inventory,
        eyebrow: 'Merma de este mes · ${monthLabel(o.month)}',
        title: money(o.total, _cur),
        subtitle: o.level != null
            ? '${levelText[o.level]}: es el ${o.share!.toStringAsFixed(1)} % de lo que vendiste.'
            : o.count == 0
                ? 'Sin mermas este mes. Registra todo lo que se pierde: así sabes cuánto dinero se va y dónde frenarlo.'
                : o.total == 0 ? 'Hay mermas sin costo: pon el costo de compra de esos productos.' : 'Lo que se perdió este mes, al costo.',
        icon: Icons.remove_shopping_cart_rounded,
        footer: Row(children: [
          Expanded(child: RetailVisual.microStat('Mermas del mes', '${o.count}')),
          const SizedBox(width: 10),
          Expanded(child: RetailVisual.microStat('Vs. mes pasado', change == null ? '—' : '${change > 0 ? '▲' : change < 0 ? '▼' : ''} ${change.abs()} %')),
          const SizedBox(width: 10),
          Expanded(child: RetailVisual.microStat('Vencidos / 7 días', '$expired / $week')),
        ]),
      ),
      if (o.level != null) ...[
        const SizedBox(height: 12),
        SoftCard(child: Row(children: [
          Icon(Icons.speed_rounded, color: _levelColor(o.level)),
          const SizedBox(width: 10),
          Expanded(child: Text('Meta: menos de 1 % de tus ventas. Hoy vas en ${o.share!.toStringAsFixed(1)} %'
              '${o.lastShare != null ? ' (el mes pasado ${o.lastShare!.toStringAsFixed(1)} %)' : ''}.',
            style: TextStyle(fontWeight: FontWeight.w700, color: _levelColor(o.level)))),
        ])),
      ],
      _section(context, 'Últimas mermas', 'Lo último que se registró este mes'),
      _RecentLosses(rows: state._rows.where((r) => limaMonth(r.createdAt) == o.month).take(10).toList()),
      _section(context, '¿Qué es una merma?'),
      SoftCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text(lossExplainer),
        const SizedBox(height: 8),
        Text('¿Qué es normal? En una bodega bien cuidada la merma es menos del 1 % de lo que vendes. Entre 1 y 2 %, atención. '
            'Más de 2 %, se está yendo plata.', style: t.textTheme.bodySmall),
      ])),
      _section(context, '¿Por qué se perdió?', 'Este mes, por motivo'),
      if (o.byReason.isEmpty)
        Text('Nada registrado este mes.', style: t.textTheme.bodyMedium)
      else
        SoftCard(child: Column(children: [
          for (final r in o.byReason)
            _Bar(icon: lossReasonIcon(r.key), label: '${r.name} · ${r.count}', value: money(r.value, _cur), fraction: r.value / maxReason),
          if (o.uncosted > 0)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('${o.uncosted} sin costo: pon el costo de compra en la ficha del producto para saber cuánto pierdes.', style: t.textTheme.bodySmall)),
        ])),
      _section(context, 'Lo que más pierdes', 'Los 5 productos que más plata te hicieron perder este mes'),
      if (o.topProducts.isEmpty)
        Text('Nada registrado este mes.', style: t.textTheme.bodyMedium)
      else
        SoftCard(child: Column(children: [
          for (final p in o.topProducts)
            _Bar(label: '${p.name} · ${qtyText(p.quantity)} u.', value: money(p.value, _cur), fraction: p.value / maxProduct, color: t.colorScheme.error),
        ])),
      if (state._hasPlan) ...[
        _section(context, 'Por categoría', 'Dónde se concentra la pérdida'),
        if (o.byCategory.isEmpty)
          Text('Nada registrado este mes.', style: t.textTheme.bodyMedium)
        else
          SoftCard(child: Column(children: [
            for (final c in o.byCategory)
              _Bar(label: '${c.name} · ${c.count}', value: money(c.value, _cur), fraction: c.value / o.byCategory.first.value.clamp(0.01, double.infinity)),
          ])),
        _section(context, 'Últimos 6 meses', '¿Está bajando o subiendo?'),
        SoftCard(child: _TrendBars(trend: o.trend)),
      ] else if (state._owner) ...[
        const SizedBox(height: 16),
        const _LockedCard(plan: 'Pro', what: _planPitch),
      ],
    ]);
  }
}

/// «Últimas mermas»: el historial visible en el Resumen; la recién registrada aparece arriba al instante.
class _RecentLosses extends StatelessWidget {
  const _RecentLosses({required this.rows});
  final List<ShrinkRow> rows;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (rows.isEmpty) {
      return Text('Aún no hay mermas registradas este mes. Usa «+ Registrar merma» arriba a la derecha.', style: t.textTheme.bodyMedium);
    }
    return SoftCard(padding: const EdgeInsets.fromLTRB(16, 6, 12, 6), child: Column(children: [
      for (final r in rows)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(backgroundColor: t.colorScheme.errorContainer, child: Icon(lossReasonIcon(r.reason), size: 20, color: t.colorScheme.onErrorContainer)),
          title: Text(r.productName, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${lossReasons[r.reason] ?? r.reason} · ${dayMonthYear(r.createdAt.toLocal())} '
              '${r.createdAt.toLocal().hour.toString().padLeft(2, '0')}:${r.createdAt.toLocal().minute.toString().padLeft(2, '0')}'
              '${r.note == null ? '' : ' · ${r.note}'}', maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('−${qtyText(r.quantity)}', style: TextStyle(fontWeight: FontWeight.w800, color: t.colorScheme.error)),
            Text(r.unitCost == null ? 'sin costo' : money(lossValue(r), _cur), style: t.textTheme.bodySmall),
          ]),
        ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(onPressed: () => DefaultTabController.of(context).animateTo(1), child: const Text('Ver todo el historial')),
      ),
    ]));
  }
}

class _TrendBars extends StatelessWidget {
  const _TrendBars({required this.trend});
  final List<({String month, String label, double total, int count})> trend;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final max = trend.fold(0.0, (a, x) => x.total > a ? x.total : a);
    return SizedBox(
      height: 150,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (final x in trend)
          Expanded(child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
              Text(x.total == 0 ? '—' : x.total.toStringAsFixed(0), style: t.textTheme.labelSmall),
              const SizedBox(height: 4),
              Container(
                height: max == 0 ? 4 : (x.total / max * 96).clamp(4, 96).toDouble(),
                decoration: BoxDecoration(
                  color: x == trend.last ? t.colorScheme.primary : t.colorScheme.primary.withValues(alpha: .35),
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              const SizedBox(height: 6),
              Text(x.label, style: t.textTheme.labelSmall, maxLines: 1),
            ]),
          )),
      ]),
    );
  }
}

// ───────────── Historial ─────────────
class _HistoryTab extends StatefulWidget {
  const _HistoryTab({required this.rows});
  final List<ShrinkRow> rows;

  @override
  State<_HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<_HistoryTab> {
  String _period = 'mes';
  String _reason = '';
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final now = DateTime.now().toUtc();
    final months = lastMonths(now, 6);
    bool inPeriod(ShrinkRow r) => switch (_period) {
          'mes' => limaMonth(r.createdAt) == months[5],
          'pasado' => limaMonth(r.createdAt) == months[4],
          '3m' => months.sublist(3).contains(limaMonth(r.createdAt)),
          _ => true,
        };
    final q = _q.trim().toLowerCase();
    final list = widget.rows.where((r) => inPeriod(r) && (_reason.isEmpty || r.reason == _reason) &&
        (q.isEmpty || r.productName.toLowerCase().contains(q) || (r.note ?? '').toLowerCase().contains(q) || (r.userName ?? '').toLowerCase().contains(q))).toList();
    final total = list.fold(0.0, (a, r) => a + lossValue(r));
    Widget chip(String label, bool on, VoidCallback tap) => Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(label), selected: on, onSelected: (_) => tap()));
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
      itemCount: list.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              onChanged: (v) => setState(() => _q = v),
              decoration: const InputDecoration(hintText: 'Buscar producto, nota o persona', prefixIcon: Icon(Icons.search_rounded), isDense: true),
            ),
            const SizedBox(height: 10),
            // Los períodos siempre a la vista (en celulares angostos bajan a otra línea).
            Wrap(runSpacing: 4, children: [
              chip('Este mes', _period == 'mes', () => setState(() => _period = 'mes')),
              chip('Mes pasado', _period == 'pasado', () => setState(() => _period = 'pasado')),
              chip('3 meses', _period == '3m', () => setState(() => _period = '3m')),
              chip('6 meses', _period == '6m', () => setState(() => _period = '6m')),
            ]),
            Wrap(runSpacing: 4, children: [
              chip('Todos los motivos', _reason.isEmpty, () => setState(() => _reason = '')),
              for (final e in lossReasons.entries) chip(e.value, _reason == e.key, () => setState(() => _reason = e.key)),
            ]),
            const SizedBox(height: 8),
            Text('${list.length} ${list.length == 1 ? 'merma' : 'mermas'} · ${money(total, _cur)}', style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            Text('Las mermas no se borran ni se editan: quedan como constancia de quién, cuánto y por qué.', style: t.textTheme.bodySmall),
            if (list.isEmpty) Padding(padding: const EdgeInsets.only(top: 30), child: Text('No hay mermas con estos filtros.', textAlign: TextAlign.center, style: t.textTheme.bodyMedium)),
            const SizedBox(height: 6),
          ]);
        }
        final r = list[i - 1];
        final local = r.createdAt.toLocal();
        final v = lossValue(r);
        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(
            backgroundColor: t.colorScheme.errorContainer,
            child: Icon(lossReasonIcon(r.reason), size: 20, color: t.colorScheme.onErrorContainer),
          ),
          title: Text(r.productName, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${lossReasons[r.reason] ?? r.reason} · ${dayMonthYear(local)} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}'
            '${r.userName == null || r.userName!.isEmpty ? '' : ' · ${r.userName}'}${r.note == null ? '' : '\n${r.note}'}',
            maxLines: 3, overflow: TextOverflow.ellipsis),
          trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('−${qtyText(r.quantity)}', style: TextStyle(fontWeight: FontWeight.w800, color: t.colorScheme.error)),
            Text(r.unitCost == null ? 'sin costo' : money(v, _cur), style: t.textTheme.bodySmall),
          ]),
        );
      },
    );
  }
}

// ───────────── Por vencer ─────────────
class _ExpiryTab extends StatelessWidget {
  const _ExpiryTab({required this.lots, required this.canEdit, required this.onChanged});
  final List<LotStatus> lots;
  final bool canEdit;
  final Future<void> Function() onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final active = activeLots(lots);
    final urgent = active.where((l) => l.daysLeft <= 30).toList();
    final expired = active.where((l) => l.daysLeft < 0).toList();
    final week = active.where((l) => l.daysLeft >= 0 && l.daysLeft <= 7).toList();
    final atRisk = [...expired, ...week].fold<double>(0, (a, l) => a + l.remaining * (l.unitCost ?? l.unitPrice ?? 0));
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: [
      SoftCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(expired.isNotEmpty ? 'Retira lo vencido' : week.isNotEmpty ? 'Vende primero lo que vence' : 'Nada por vencer esta semana',
          style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text('${expired.length} vencidos con stock · ${week.length} vencen en 7 días · ${money(atRisk, _cur)} en riesgo', style: t.textTheme.bodyMedium),
        const SizedBox(height: 6),
        Text('Se calcula con tus compras: se asume que vendes primero lo que vence antes. Rebaja a tiempo y pon adelante lo que vence primero.',
          style: t.textTheme.bodySmall),
      ])),
      const SizedBox(height: 12),
      if (urgent.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Text(
            lots.isEmpty
                ? 'Aún no hay fechas de vencimiento. Anótalas al registrar una compra o en la ficha de cada producto («Anotar fecha de vencimiento»).'
                : 'Nada vence en los próximos 30 días.',
            textAlign: TextAlign.center, style: t.textTheme.bodyMedium,
          ),
        ),
      for (final l in urgent) _LotTile(lot: l, canEdit: canEdit, onChanged: onChanged),
    ]);
  }
}

// ───────────── Plan anti-mermas (Pro) ─────────────
IconData _planIcon(String kind) => switch (kind) {
      'vencido' => Icons.delete_sweep_rounded,
      'vence' => Icons.local_offer_rounded,
      'sobrecompra' => Icons.shopping_cart_checkout_rounded,
      'faltantes' => Icons.visibility_rounded,
      'danados' => Icons.inventory_rounded,
      'consumo' => Icons.local_cafe_rounded,
      'sincosto' => Icons.price_change_rounded,
      'sinfechas' => Icons.event_rounded,
      _ => Icons.hourglass_bottom_rounded,
    };

class _PlanTab extends StatelessWidget {
  const _PlanTab({required this.state});
  final _StockLotsScreenState state;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final now = DateTime.now().toUtc();
    final since = now.subtract(const Duration(days: 90));
    final lots = state._lots ?? const <LotStatus>[];
    final plan = antiShrinkPlan(
      losses: state._rows.where((r) => r.createdAt.isAfter(since)).toList(),
      lots: lots,
      perDay: state._perDay,
      products: state._products,
      withLots: {for (final l in lots) if (l.remaining > 0) l.productId},
    );
    final atStake = plan.where((a) => a.kind != 'sincosto').fold(0.0, (a, x) => a + x.impact);
    final groups = [(1, 'Hoy', 'Lo urgente: plata que se pierde si no actúas ya'), (2, 'Esta semana', 'Cambios que frenan la merma'), (3, 'Cuando puedas', 'Para que no vuelva a pasar')];
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: [
      RetailVisual.hero(
        context: context,
        chapter: RetailChapter.inventory,
        eyebrow: 'Copiloto · Plan anti-mermas',
        title: plan.isEmpty ? 'Todo en orden por ahora' : '${plan.length} ${plan.length == 1 ? 'acción' : 'acciones'} para dejar de perder plata',
        subtitle: 'Hecho con tus ventas, compras, fechas de vencimiento y mermas de los últimos 90 días. Se actualiza solo.',
        icon: Icons.shield_moon_rounded,
        footer: Row(children: [
          Expanded(child: RetailVisual.microStat('En juego', money(atStake, _cur))),
          const SizedBox(width: 10),
          Expanded(child: RetailVisual.microStat('Urgentes', '${plan.where((a) => a.priority == 1).length}')),
        ]),
      ),
      for (final (p, title, sub) in groups)
        if (plan.any((a) => a.priority == p)) ...[
          _section(context, title, sub),
          for (final a in plan.where((a) => a.priority == p)) _PlanCard(action: a, state: state),
        ],
      if (plan.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Text('No encontramos nada urgente. Sigue registrando cada merma y anotando las fechas de vencimiento: el plan se arma con eso.',
            textAlign: TextAlign.center, style: t.textTheme.bodyMedium),
        ),
      _section(context, 'Tu rutina diaria anti-mermas', 'Cinco momentos del día que evitan casi todas las pérdidas'),
      SoftCard(child: Column(children: [
        for (final (i, r) in shrinkRoutine.indexed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(radius: 14, child: Text('${i + 1}', style: const TextStyle(fontWeight: FontWeight.w800))),
            title: Text(r.when, style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(r.what),
          ),
      ])),
    ]);
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.action, required this.state});
  final PlanAction action;
  final _StockLotsScreenState state;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final a = action;
    final color = a.priority == 1 ? t.colorScheme.error : a.priority == 2 ? const Color(0xFFC57A12) : t.colorScheme.primary;
    final lot = a.kind == 'vencido' ? (state._lots ?? const <LotStatus>[]).where((l) => 'vencido-${l.lotId}' == a.id).firstOrNull : null;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(radius: 18, backgroundColor: color.withValues(alpha: .14), child: Icon(_planIcon(a.kind), size: 20, color: color)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(a.title, style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(a.detail, style: t.textTheme.bodyMedium),
            ])),
          ]),
          if (a.impact > 0 || (lot != null && state._canEdit))
            Padding(
              padding: const EdgeInsets.only(left: 48, top: 8),
              child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (a.impact > 0) Chip(label: Text('${money(a.impact, _cur)} en juego'), visualDensity: VisualDensity.compact),
              if (lot != null && state._canEdit)
                FilledButton.icon(
                  icon: const Icon(Icons.delete_sweep_rounded),
                  label: const Text('Sacar del stock'),
                  onPressed: () async {
                    if (await showLossSheet(context, productId: lot.productId, productName: lot.productName, stock: null, lots: [lot], reason: 'vencido', quantity: lot.remaining, lotId: lot.lotId, unitCost: lot.unitCost, unit: lot.unit) == true) await state._load();
                  },
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}

// ───────────── Control (Empresa) ─────────────
class _ControlTab extends StatelessWidget {
  const _ControlTab({required this.rows});
  final List<ShrinkRow> rows;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final since = DateTime.now().toUtc().subtract(const Duration(days: 90));
    final recent = rows.where((r) => r.createdAt.isAfter(since)).toList();
    final c = shrinkControl(recent);
    final maxPerson = c.people.isEmpty ? 1.0 : c.people.first.total.clamp(0.01, double.infinity).toDouble();
    final maxDay = c.byWeekday.fold(0.01, (a, v) => v > a ? v : a);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: [
      SoftCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Control de mermas · últimos 90 días', style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text('Esto no acusa a nadie: te muestra dónde mirar. Las mermas no se pueden borrar ni editar.', style: t.textTheme.bodySmall),
      ])),
      _section(context, '¿Quién registra las mermas?'),
      if (c.people.isEmpty)
        Text('Sin mermas en 90 días.', style: t.textTheme.bodyMedium)
      else
        SoftCard(child: Column(children: [
          for (final p in c.people)
            _Bar(label: '${p.name} · ${p.count}${p.robo > 0 ? ' · ${p.robo} faltantes' : ''}', value: money(p.total, _cur), fraction: p.total / maxPerson),
        ])),
      _section(context, '¿Qué días se pierde más?'),
      SoftCard(child: Column(children: [
        for (final (i, v) in c.byWeekday.indexed) _Bar(label: weekdayNames[i], value: money(v, _cur), fraction: v / maxDay),
      ])),
      _section(context, 'Para revisar', 'Montos altos (desde ${money(c.bigThreshold, _cur)}), de noche o sin motivo claro'),
      if (c.flagged.isEmpty)
        Text('Nada fuera de lo normal.', style: t.textTheme.bodyMedium)
      else
        for (final f in c.flagged)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(lossReasonIcon(f.row.reason), color: t.colorScheme.error),
              title: Text('${f.row.productName} · −${qtyText(f.row.quantity)}'),
              subtitle: Text('${f.why.join(' · ')}\n${lossReasons[f.row.reason] ?? f.row.reason} · ${dayMonthYear(f.row.createdAt.toLocal())}'
                  '${f.row.userName == null || f.row.userName!.isEmpty ? '' : ' · ${f.row.userName}'}'),
              isThreeLine: true,
            ),
          ),
    ]);
  }
}

// ───────────── Candado (lo que el plan no trae; solo lo ve el dueño) ─────────────
class _LockedCard extends StatelessWidget {
  const _LockedCard({required this.plan, required this.what});
  final String plan;
  final String what;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return SoftCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.lock_rounded, color: t.colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(child: Text('Disponible en el plan $plan', style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
      ]),
      const SizedBox(height: 6),
      Text(what),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        icon: const Icon(Icons.workspace_premium_rounded),
        label: const Text('Ver mi plan'),
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PlanScreen())),
      ),
    ]));
  }
}

class _LockedTab extends StatelessWidget {
  const _LockedTab({required this.plan, required this.what});
  final String plan;
  final String what;

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: [_LockedCard(plan: plan, what: what)]);
}

class _LotTile extends StatelessWidget {
  const _LotTile({required this.lot, required this.canEdit, required this.onChanged});
  final LotStatus lot;
  final bool canEdit;
  final Future<void> Function() onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final bucket = expiryBucket(lot.daysLeft);
    final offer = suggestedPrice(lot.unitPrice, lot.unitCost, lot.daysLeft);
    final unit = lot.unit == 'KGM' ? 'kg' : 'u.';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 10, height: 10, margin: const EdgeInsets.only(top: 6, right: 10),
              decoration: BoxDecoration(color: bucketColor(bucket), shape: BoxShape.circle)),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(lot.productName, style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text('${qtyText(lot.remaining)} $unit · ${daysText(lot.daysLeft)} (${dayMonthYear(lot.expiresOn)})${lot.lotCode == null ? '' : ' · lote ${lot.lotCode}'}',
                style: t.textTheme.bodySmall),
              if (offer != null) Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Rebájalo a ${money(offer, _cur)} para venderlo antes de que venza.',
                  style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.primary, fontWeight: FontWeight.w700)),
              ),
            ])),
          ]),
          if (canEdit) Align(
            alignment: Alignment.centerRight,
            child: bucket == 'vencido'
                ? FilledButton.icon(
                    icon: const Icon(Icons.delete_sweep_rounded), label: const Text('Sacar del stock (vencido)'),
                    onPressed: () async { if (await showLossSheet(context, productId: lot.productId, productName: lot.productName, stock: null, lots: [lot], reason: 'vencido', quantity: lot.remaining, lotId: lot.lotId, unitCost: lot.unitCost, unit: lot.unit) == true) await onChanged(); },
                  )
                : TextButton.icon(
                    icon: const Icon(Icons.remove_circle_outline_rounded), label: const Text('Registrar merma'),
                    onPressed: () async { if (await showLossSheet(context, productId: lot.productId, productName: lot.productName, stock: null, lots: [lot], reason: 'danado', lotId: lot.lotId, unitCost: lot.unitCost, unit: lot.unit) == true) await onChanged(); },
                  ),
          ),
        ]),
      ),
    );
  }
}

/// «+ Registrar merma» (v3.10.1), el mismo formulario que la web:
///   1. Producto (buscador por nombre o código, con su stock) · 2. Cantidad (nunca más que el stock)
///   3. Motivo (Vencido, Roto / Dañado, Robo / Extravío, Consumo interno) · 4. Observación / nota (opcional).
/// Al guardar, la base descuenta el stock y registra la fecha y el costo unitario en un solo paso.
/// Devuelve la merma registrada (para mostrarla al instante) o null si se cerró sin guardar.
Future<ShrinkRow?> showRegisterLoss(BuildContext context, {
  String? productId, String? productName, double? stock, double? unitCost, String unit = 'NIU',
  List<LotStatus> lots = const [], String reason = 'vencido', double? quantity, String? lotId,
}) {
  return showDialog<ShrinkRow>(
    context: context,
    builder: (_) => _LossDialog(
      preset: productId == null ? null : (id: productId, name: productName ?? 'Producto', stock: stock, unitCost: unitCost, unit: unit),
      lots: lots, reason: registrableReasons.contains(reason) ? reason : 'vencido', quantity: quantity, lotId: lotId,
    ),
  );
}

/// Compatibilidad: true si se registró.
Future<bool?> showLossSheet(BuildContext context, {
  required String productId, required String productName, required double? stock, List<LotStatus> lots = const [],
  String reason = 'vencido', double? quantity, String? lotId, double? unitCost, String unit = 'NIU',
}) async =>
    (await showRegisterLoss(context, productId: productId, productName: productName, stock: stock, unitCost: unitCost, unit: unit,
        lots: lots, reason: reason, quantity: quantity, lotId: lotId)) != null;

typedef _Pick = ({String id, String name, double? stock, double? unitCost, String unit});

class _LossDialog extends StatefulWidget {
  const _LossDialog({this.preset, required this.lots, required this.reason, this.quantity, this.lotId});
  final _Pick? preset;
  final List<LotStatus> lots;
  final String reason;
  final double? quantity;
  final String? lotId;

  @override
  State<_LossDialog> createState() => _LossDialogState();
}

class _LossDialogState extends State<_LossDialog> {
  late final _qty = TextEditingController(text: widget.quantity == null ? '' : qtyText(widget.quantity!));
  final _note = TextEditingController();
  final _search = TextEditingController();
  late String _reason = widget.reason;
  late String? _lot = widget.lotId;
  late _Pick? _product = widget.preset;
  List<_Pick>? _products;
  Map<String, String> _codes = const {};
  String? _loadError;
  final String _requestId = Repo.newRequestId(); // el mismo id en reintentos: nunca descuenta dos veces
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.preset == null) _loadProducts();
  }

  Future<void> _loadProducts() async {
    try {
      final res = await Future.wait<Object>([
        Repo.listProducts(activeOnly: true),
        V2Repo.productExtras().catchError((Object _) => const <String, Map<String, dynamic>>{}),
      ]);
      final extras = res[1] as Map<String, Map<String, dynamic>>;
      if (!mounted) return;
      setState(() {
        _products = [
          for (final p in res[0] as List<Product>)
            if (p.tracksStock && (p.stock ?? 0) > 0) (id: p.id, name: p.name, stock: p.stock, unitCost: p.unitCost, unit: p.unit),
        ];
        _codes = {for (final e in extras.entries) e.key: (e.value['barcode'] ?? '').toString()};
      });
    } catch (e) {
      if (mounted) setState(() => _loadError = friendly(e));
    }
  }

  @override
  void dispose() {
    _qty.dispose();
    _note.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Tope: el stock del producto o, si viene de un lote, lo que queda de ese lote. null = lo valida el servidor.
  double? get _limit => _product?.stock ?? widget.lots.where((l) => l.lotId == _lot).map((l) => l.remaining).firstOrNull;

  Future<void> _save() async {
    if (_busy) return;
    final p = _product;
    if (p == null) return setState(() => _error = 'Elige el producto.');
    final q = parseDecimal(_qty.text);
    final problem = lossProblem(q, _reason, _note.text, _limit ?? 1e9);
    if (problem != null) return setState(() => _error = problem);
    setState(() { _busy = true; _error = null; });
    try {
      final left = await StockLotsRepo.recordLoss(requestId: _requestId, productId: p.id, quantity: q!, reason: _reason, lotId: _lot, note: _note.text);
      Haptics.success();
      LiveCache.clear();
      AppState.instance.bump();
      if (!mounted) return;
      final lost = p.unitCost == null ? '' : ' · pérdida ${money(q * p.unitCost!, _cur)}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Merma registrada: −${qtyText(q)} ${p.name}$lost. Quedan ${qtyText(left)} en stock.')));
      Navigator.pop(context, ShrinkRow(
        id: 'local-$_requestId', productId: p.id, productName: p.name, quantity: q, reason: _reason, unitCost: p.unitCost,
        createdAt: DateTime.now().toUtc(), userId: null, userName: Access.instance.displayName, note: _note.text.trim().isEmpty ? null : _note.text.trim(),
      ));
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = friendly(e); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final p = _product;
    final q = parseDecimal(_qty.text);
    final limit = _limit;
    final tooMuch = q != null && limit != null && q > limit;
    final u = p?.unit == 'KGM' ? 'kg' : 'u.';
    final lost = p?.unitCost == null || q == null || q <= 0 || tooMuch ? null : q * p!.unitCost!;
    final query = _search.text.trim().toLowerCase();
    final found = (_products ?? const <_Pick>[])
        .where((x) => query.isEmpty || x.name.toLowerCase().contains(query) || (_codes[x.id] ?? '').contains(query))
        .take(8).toList();
    Widget label(String text) => Padding(padding: const EdgeInsets.only(top: 14, bottom: 6), child: Text(text, style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)));
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text('Registrar merma', style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
              IconButton(tooltip: 'Cerrar', onPressed: _busy ? null : () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
            ]),
            label('1 · Producto'),
            if (p != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: t.colorScheme.primaryContainer.withValues(alpha: .5),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: t.colorScheme.primary),
                ),
                child: Row(children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                    Text(p.stock == null ? 'Stock del lote: ${limit == null ? '—' : qtyText(limit)} $u'
                        : 'Stock disponible: ${qtyText(p.stock!)} $u${p.unitCost == null ? ' · sin costo' : ' · costo ${money(p.unitCost!, _cur)}'}',
                      style: t.textTheme.bodySmall),
                  ])),
                  if (widget.preset == null)
                    TextButton(onPressed: _busy ? null : () => setState(() { _product = null; _qty.clear(); _error = null; }), child: const Text('Cambiar')),
                ]),
              )
            else ...[
              TextField(
                controller: _search,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) { if (found.isNotEmpty) setState(() { _product = found.first; _error = null; }); },
                decoration: const InputDecoration(hintText: 'Busca por nombre o código de barras', prefixIcon: Icon(Icons.search_rounded), isDense: true),
              ),
              const SizedBox(height: 6),
              if (_loadError != null)
                Text(_loadError!, style: TextStyle(color: t.colorScheme.error))
              else if (_products == null)
                const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()))
              else if (found.isEmpty)
                Padding(padding: const EdgeInsets.all(8), child: Text(_products!.isEmpty ? 'No hay productos con stock para dar de baja.' : 'Ningún producto con stock coincide.', style: t.textTheme.bodyMedium))
              else
                for (final x in found)
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    title: Text(x.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Text('Stock: ${qtyText(x.stock ?? 0)} ${x.unit == 'KGM' ? 'kg' : 'u.'}', style: t.textTheme.bodySmall),
                    onTap: () => setState(() { _product = x; _error = null; }),
                  ),
            ],
            label('2 · Cantidad'),
            TextField(
              controller: _qty,
              enabled: p != null && !_busy,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              onChanged: (_) => setState(() => _error = null),
              decoration: InputDecoration(
                hintText: p == null ? 'Primero elige el producto' : limit == null ? 'Cantidad' : 'Máximo ${qtyText(limit)}',
                suffixText: u,
                errorText: tooMuch ? 'No puede ser mayor al stock disponible (${qtyText(limit)}).' : null,
              ),
            ),
            if (widget.lots.isNotEmpty) ...[
              const SizedBox(height: 10),
              DropdownButtonFormField<String?>(
                initialValue: _lot,
                decoration: const InputDecoration(labelText: '¿De qué lote? (fecha de vencimiento)'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('No sé / sin lote')),
                  for (final l in widget.lots)
                    DropdownMenuItem<String?>(value: l.lotId, child: Text('${dayMonthYear(l.expiresOn)}${l.lotCode == null ? '' : ' · ${l.lotCode}'}')),
                ],
                onChanged: _busy ? null : (v) => setState(() => _lot = v),
              ),
            ],
            label('3 · Motivo'),
            DropdownButtonFormField<String>(
              initialValue: _reason,
              items: [
                for (final k in registrableReasons)
                  DropdownMenuItem(value: k, child: Row(children: [Icon(lossReasonIcon(k), size: 18), const SizedBox(width: 8), Text(lossReasons[k]!)])),
              ],
              onChanged: _busy ? null : (v) => setState(() => _reason = v ?? 'vencido'),
            ),
            label('4 · Observación / nota (opcional)'),
            TextField(
              controller: _note, maxLength: 200, maxLines: 2, enabled: !_busy,
              decoration: InputDecoration(hintText: _reason == 'robo' ? 'Qué faltó y cuándo lo notaste' : 'Detalles, si quieres'),
            ),
            if (p != null && q != null && q > 0 && !tooMuch)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: t.colorScheme.errorContainer.withValues(alpha: .55), borderRadius: BorderRadius.circular(14)),
                child: Text(
                  'Se descontarán ${qtyText(q)} $u del stock${limit != null ? ' (quedan ${qtyText((limit - q).clamp(0, double.infinity).toDouble())})' : ''}.'
                  '${lost != null ? ' Pérdida: ${money(lost, _cur)}.' : ' Este producto no tiene costo: pon su costo de compra para saber cuánto pierdes.'}',
                  style: TextStyle(color: t.colorScheme.onErrorContainer, fontWeight: FontWeight.w700),
                ),
              ),
            if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!, style: TextStyle(color: t.colorScheme.error))),
            Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 8, children: [
              TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
              FilledButton.icon(
                onPressed: _busy || p == null || q == null || q <= 0 || tooMuch ? null : _save,
                icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_rounded),
                label: const Text('Registrar merma'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Hoja para anotar la fecha de vencimiento de mercadería que ya está en el anaquel.
Future<bool?> showAddLotSheet(BuildContext context, {required String productId, required String productName, required String unit}) async {
  DateTime? date;
  final qty = TextEditingController();
  final code = TextEditingController();
  final ok = await showModalBottomSheet<bool>(
    context: context, isScrollControlled: true, showDragHandle: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setS) => Padding(
      padding: EdgeInsets.fromLTRB(24, 0, 24, 24 + MediaQuery.of(ctx).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Fecha de vencimiento: $productName', style: Theme.of(ctx).textTheme.titleLarge),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.event_rounded),
          label: Text(date == null ? 'Elegir fecha' : 'Vence el ${dayMonthYear(date!)}'),
          onPressed: () async {
            final now = DateTime.now();
            final p = await showDatePicker(context: ctx, initialDate: date ?? now.add(const Duration(days: 30)), firstDate: now.subtract(const Duration(days: 365)), lastDate: DateTime(now.year + 10));
            if (p != null) setS(() => date = p);
          },
        ),
        const SizedBox(height: 12),
        TextField(controller: qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'Cantidad que vence ese día (${unit == 'KGM' ? 'kg' : 'unidades'})')),
        const SizedBox(height: 12),
        TextField(controller: code, maxLength: 40, decoration: const InputDecoration(labelText: 'Lote (opcional)')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar')),
      ]),
    )),
  );
  final q = parseDecimal(qty.text);
  final c = code.text;
  disposeAfterClose([qty, code]);
  if (ok != true || !context.mounted) return null;
  if (date == null || q == null || q <= 0) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Elige la fecha y la cantidad.')));
    return false;
  }
  try {
    await StockLotsRepo.addLot(productId: productId, expiresOn: date!, quantity: q, code: c);
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Fecha de vencimiento guardada.')));
    return true;
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendly(e))));
    return false;
  }
}

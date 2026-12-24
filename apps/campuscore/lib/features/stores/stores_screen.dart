import 'package:material_ui/material_ui.dart';

import 'stores_models.dart';
import 'stores_repository.dart';

/// Stores, uniform and canteen screen (FAM-11: M-01, M-02, M-05, M-06).
///
/// Stock and counter sales, pre-orders, canteen menu with allergy guard and the
/// ledger-derived canteen wallet. Every change queues offline under a stable
/// operation id and replays on retry. It handles loading, empty, error/retry,
/// offline pending, conflict, read-only and Urdu/RTL states.
class StoresScreen extends StatefulWidget {
  const StoresScreen({
    super.key,
    required this.repository,
    this.canWrite = true,
    this.canSell = true,
    this.canWallet = true,
    this.canOverride = true,
    this.forceUrdu,
  });

  final StoresRepository repository;
  final bool canWrite;
  final bool canSell;
  final bool canWallet;
  final bool canOverride;
  final bool? forceUrdu;

  @override
  State<StoresScreen> createState() => _StoresScreenState();
}

class _StoresScreenState extends State<StoresScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _permissionDenied = false;
  bool _conflict = false;
  bool _override = false;
  String? _error;
  String? _notice;
  String? _actionError;
  int _pendingCount = 0;
  StoresOverview _overview = const StoresOverview();

  final Map<String, String> _ops = <String, String>{};
  late final Map<String, TextEditingController> _f;

  static const List<String> _fieldNames = <String>[
    'supplierName', 'supplierContact',
    'itemBarcode', 'itemName', 'itemCategory', 'itemPrice', 'itemCost', 'itemReorder', 'itemSupplier',
    'mvItem', 'mvBarcode', 'mvKind', 'mvQty', 'mvReason',
    'saleItem', 'saleBarcode', 'saleQty', 'saleCounter', 'saleOverrideReason',
    'preStudent', 'preGuardian', 'preItem', 'preSize', 'preSlot', 'preQty',
    'canStudent', 'canGuardian', 'canItem', 'canMenu', 'canSlot', 'canQty',
    'collectOrder',
    'menuDay', 'menuItem', 'menuAllergens',
    'allergyStudent', 'allergyGuardian', 'allergyName',
    'walletStudent', 'walletAmount', 'walletReason', 'walletLimit',
  ];

  static const Map<String, String> _defaults = <String, String>{
    'itemCategory': 'uniform', 'mvKind': 'receipt', 'saleQty': '1', 'saleCounter': 'C1',
    'preSlot': 'homeroom', 'preQty': '1', 'canSlot': 'lunch', 'canQty': '1',
    'menuDay': 'monday', 'mvQty': '1',
  };

  @override
  void initState() {
    super.initState();
    _f = <String, TextEditingController>{
      for (final name in _fieldNames) name: TextEditingController(text: _defaults[name] ?? ''),
    };
    _pendingCount = widget.repository.pending().pendingCount;
    _load();
  }

  @override
  void dispose() {
    for (final controller in _f.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctl(String name) => _f[name]!;

  bool _urdu(BuildContext context) => widget.forceUrdu ?? (Localizations.maybeLocaleOf(context)?.languageCode == 'ur');

  String _t(BuildContext context, String en, String ur) => _urdu(context) ? ur : en;

  String _opId(String kind) => _ops.putIfAbsent(kind, () => '$kind-${DateTime.now().microsecondsSinceEpoch}');

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
        _permissionDenied = false;
        _actionError = null;
        _conflict = false;
      });
    }
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _pendingCount = widget.repository.pending().pendingCount;
        _loading = false;
        _error = null;
        _permissionDenied = false;
      });
    } on StoresRepositoryException catch (error) {
      if (!mounted) return;
      if (silent) {
        setState(() => _pendingCount = widget.repository.pending().pendingCount);
        return;
      }
      setState(() {
        _loading = false;
        _permissionDenied = error.isPermissionDenied;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = error.isOffline
            ? _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔')
            : error.message;
      });
    } catch (_) {
      if (!mounted) return;
      if (silent) {
        setState(() => _pendingCount = widget.repository.pending().pendingCount);
        return;
      }
      setState(() {
        _loading = false;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = _t(context, 'Stores records did not load. Check the connection and try again.', 'اسٹور کا ریکارڈ لوڈ نہیں ہوا۔ دوبارہ کوشش کریں۔');
      });
    }
  }

  Future<void> _sync() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    StoresFlushResult result;
    try {
      result = await widget.repository.flush();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pendingCount = widget.repository.pending().pendingCount;
      });
      _setError(error);
      return;
    }
    if (result.sent > 0) {
      _ops.clear();
      await _load(silent: true);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pendingCount = result.pending;
      _conflict = result.hasConflict;
      _actionError = result.lastErrorCode == 'offline'
          ? _t(context, 'Queued changes did not sync. Check the connection and retry.', 'قطار میں موجود تبدیلیاں مطابقت پذیر نہیں ہوئیں۔ دوبارہ کوشش کریں۔')
          : result.lastError;
      if (result.lastError == null && result.sent > 0) {
        _notice = _t(context, 'Queued stores changes synced.', 'قطار میں موجود اسٹور تبدیلیاں مطابقت پذیر ہو گئیں۔');
      } else if (result.lastError != null && result.sent > 0) {
        _notice = _t(context, '${result.sent} queued change(s) synced. Some changes need review.', '${result.sent} تبدیلیاں مطابقت پذیر ہوئیں۔ کچھ کا جائزہ ضروری ہے۔');
      }
    });
  }

  void _setNotice(String message) => setState(() {
        _notice = message;
        _actionError = null;
        _conflict = false;
      });

  void _setError(Object error) {
    final storesError = error is StoresRepositoryException ? error : null;
    setState(() {
      if (storesError?.isOffline ?? false) {
        _actionError = _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔');
      } else {
        _actionError = storesError?.message ?? _t(context, 'The stores action failed. Try again.', 'اسٹور کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      }
      _conflict = storesError?.isRuleConflict ?? false;
      _pendingCount = widget.repository.pending().pendingCount;
    });
  }

  Future<void> _run(Future<void> Function() action, String successEn, String successUr) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      await action();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pendingCount = widget.repository.pending().pendingCount;
      });
      _setNotice(_t(context, successEn, successUr));
      await _load(silent: true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

  int _number(String name, {int fallback = 0}) {
    final raw = _ctl(name).text.trim().replaceAll(',', '');
    if (raw.isEmpty) return fallback;
    final value = int.tryParse(raw);
    if (value == null || value < 0) {
      throw const StoresRepositoryException('invalid_request', 'Enter whole numbers for counts and paisa.');
    }
    return value;
  }

  List<String> _csv(String name) => <String>[
        for (final part in _ctl(name).text.split(','))
          if (part.trim().isNotEmpty) part.trim(),
      ];

  Widget _field(String key, String controllerName, String label) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: Key(key),
          controller: _ctl(controllerName),
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );

  Widget _section(String title, List<Widget> children) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  Widget _banner(String key, String text, {bool error = false}) => Container(
        key: Key(key),
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: error ? Theme.of(context).colorScheme.errorContainer : Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(text),
      );

  String _money(int paisa) => 'PKR ${(paisa ~/ 100)}.${(paisa % 100).abs().toString().padLeft(2, '0')}';

  String _itemName(String id) {
    for (final item in _overview.items) {
      if (item.id == id) return item.name;
    }
    return id;
  }

  Widget _stockSection(BuildContext context) {
    return _section(_t(context, 'Stock, suppliers and reorder suggestions', 'اسٹاک، سپلائرز اور دوبارہ آرڈر تجاویز'), <Widget>[
      if (_overview.items.isEmpty) Text(_t(context, 'No stock items yet.', 'ابھی کوئی اسٹاک آئٹم نہیں۔')),
      for (final item in _overview.items)
        SizedBox(
          width: double.infinity,
          child: Card(
            key: Key('stores-item-card-${item.id}'),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('${item.name} · ${item.barcode} · ${_t(context, item.category, item.category)}'),
                  Text('${_money(item.unitPricePaisa)} · ${_t(context, 'stock', 'اسٹاک')}: ${item.stockQty} · ${_t(context, 'reserved', 'مخصوص')}: ${item.reservedQty} · ${_t(context, 'available', 'دستیاب')}: ${item.availableQty}'),
                  if (item.reorderLevel > 0)
                    Text('${_t(context, 'Reorder level', 'دوبارہ آرڈر سطح')}: ${item.reorderLevel}'),
                ],
              ),
            ),
          ),
        ),
      if (_overview.suppliers.isNotEmpty) ...<Widget>[
        const SizedBox(height: 4),
        Wrap(spacing: 8, runSpacing: 4, children: <Widget>[
          for (final supplier in _overview.suppliers)
            Chip(label: Text(supplier.contact.isEmpty ? supplier.name : '${supplier.name} · ${supplier.contact}')),
        ]),
      ],
      if (_overview.reorders.isNotEmpty) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Reorder suggestions', 'دوبارہ آرڈر تجاویز'), style: Theme.of(context).textTheme.titleSmall),
        for (final suggestion in _overview.reorders)
          Row(
            key: Key('stores-reorder-${suggestion.id}'),
            children: <Widget>[
              Expanded(
                child: Text(
                  '${_itemName(suggestion.itemId)} · ${_t(context, 'suggested qty', 'تجویز کردہ تعداد')}: ${suggestion.suggestedQty} · ${_t(context, suggestion.status, suggestion.status)}',
                ),
              ),
              if (widget.canWrite && suggestion.isOpen) ...<Widget>[
                TextButton(
                  key: Key('stores-reorder-ordered-${suggestion.id}'),
                  onPressed: _busy
                      ? null
                      : () => _run(
                            () async {
                              final op = _opId('stores-reorder-${suggestion.id}');
                              await widget.repository.resolveReorder(suggestion.id, 'ordered', op);
                              _ops.remove('stores-reorder-${suggestion.id}');
                            },
                            'Reorder suggestion marked as ordered.',
                            'دوبارہ آرڈر تجویز کو آرڈر شدہ نشان زد کیا گیا۔',
                          ),
                  child: Text(_t(context, 'Ordered', 'آرڈر ہو گیا')),
                ),
                TextButton(
                  key: Key('stores-reorder-dismissed-${suggestion.id}'),
                  onPressed: _busy
                      ? null
                      : () => _run(
                            () async {
                              final op = _opId('stores-reorder-dismissed-${suggestion.id}');
                              await widget.repository.resolveReorder(suggestion.id, 'dismissed', op);
                              _ops.remove('stores-reorder-dismissed-${suggestion.id}');
                            },
                            'Reorder suggestion dismissed.',
                            'دوبارہ آرڈر تجویز مسترد کر دی گئی۔',
                          ),
                  child: Text(_t(context, 'Dismiss', 'مسترد کریں')),
                ),
              ],
            ],
          ),
      ],
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Add supplier', 'سپلائر شامل کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('stores-supplier-name', 'supplierName', _t(context, 'Supplier name', 'سپلائر کا نام'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-supplier-contact', 'supplierContact', _t(context, 'Contact (optional)', 'رابطہ (اختیاری)'))),
        ]),
        FilledButton(
          key: const Key('stores-supplier-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('stores-supplier');
                      await widget.repository.addSupplier(
                        operationId: op,
                        name: _ctl('supplierName').text.trim(),
                        contact: _ctl('supplierContact').text.trim(),
                      );
                      _ops.remove('stores-supplier');
                    },
                    'Supplier saved.',
                    'سپلائر محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save supplier', 'سپلائر محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Add item', 'آئٹم شامل کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('stores-item-barcode', 'itemBarcode', _t(context, 'Barcode', 'بارکوڈ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-item-name', 'itemName', _t(context, 'Item name', 'آئٹم کا نام'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-item-category', 'itemCategory', _t(context, 'Category: book, uniform, stationery, canteen', 'قسم: book، uniform، stationery، canteen'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('stores-item-price', 'itemPrice', _t(context, 'Price (paisa)', 'قیمت (پیسے)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-item-cost', 'itemCost', _t(context, 'Cost (paisa)', 'لاگت (پیسے)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-item-reorder', 'itemReorder', _t(context, 'Reorder level', 'دوبارہ آرڈر سطح'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-item-supplier', 'itemSupplier', _t(context, 'Supplier id (optional)', 'سپلائر آئی ڈی (اختیاری)'))),
        ]),
        FilledButton(
          key: const Key('stores-item-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('stores-item');
                      await widget.repository.addItem(
                        operationId: op,
                        barcode: _ctl('itemBarcode').text.trim(),
                        name: _ctl('itemName').text.trim(),
                        category: _ctl('itemCategory').text.trim().toLowerCase(),
                        unitPricePaisa: _number('itemPrice'),
                        costPaisa: _number('itemCost'),
                        reorderLevel: _number('itemReorder'),
                        supplierId: _ctl('itemSupplier').text.trim(),
                      );
                      _ops.remove('stores-item');
                    },
                    'Item saved.',
                    'آئٹم محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save item', 'آئٹم محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Record stock movement', 'اسٹاک حرکت درج کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('stores-movement-item', 'mvItem', _t(context, 'Item id', 'آئٹم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-movement-barcode', 'mvBarcode', _t(context, 'or barcode', 'یا بارکوڈ'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('stores-movement-kind', 'mvKind', _t(context, 'Kind: receipt, issue, adjustment, count', 'قسم: receipt، issue، adjustment، count'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-movement-qty', 'mvQty', _t(context, 'Quantity', 'مقدار'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-movement-reason', 'mvReason', _t(context, 'Reason (optional)', 'وجہ (اختیاری)'))),
        ]),
        FilledButton(
          key: const Key('stores-movement-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('stores-movement');
                      await widget.repository.recordMovement(
                        operationId: op,
                        itemId: _ctl('mvItem').text.trim(),
                        barcode: _ctl('mvBarcode').text.trim(),
                        kind: _ctl('mvKind').text.trim().toLowerCase(),
                        qty: _number('mvQty'),
                        reason: _ctl('mvReason').text.trim(),
                      );
                      _ops.remove('stores-movement');
                    },
                    'Stock movement saved.',
                    'اسٹاک حرکت محفوظ ہو گئی۔',
                  ),
          child: Text(_t(context, 'Save movement', 'حرکت محفوظ کریں')),
        ),
      ],
    ]);
  }

  Widget _salesSection(BuildContext context) {
    return _section(_t(context, 'Counter sales and pre-orders', 'کاؤنٹر فروخت اور پیشگی آرڈر'), <Widget>[
      if (_overview.sales.isEmpty) Text(_t(context, 'No counter sales yet.', 'ابھی کوئی کاؤنٹر فروخت نہیں۔')),
      for (final sale in _overview.sales)
        Text('${_itemName(sale.itemId)} · ${sale.qty} × ${_money(sale.unitPricePaisa)} = ${_money(sale.totalPaisa)} · ${sale.counterCode}'
            '${sale.override ? ' · ${_t(context, 'override', 'اجازت')}: ${sale.overrideReason}' : ''}'),
      if (widget.canSell) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Record counter sale', 'کاؤنٹر فروخت درج کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('stores-sale-item', 'saleItem', _t(context, 'Item id', 'آئٹم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-sale-barcode', 'saleBarcode', _t(context, 'or barcode', 'یا بارکوڈ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-sale-qty', 'saleQty', _t(context, 'Quantity', 'مقدار'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-sale-counter', 'saleCounter', _t(context, 'Counter code', 'کاؤنٹر کوڈ'))),
        ]),
        if (widget.canOverride) ...<Widget>[
          CheckboxListTile(
            key: const Key('stores-sale-override'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _override,
            onChanged: (value) => setState(() => _override = value ?? false),
            title: Text(_t(context, 'Approve negative stock override', 'منفی اسٹاک اجازت دیں')),
          ),
          if (_override)
            _field('stores-sale-override-reason', 'saleOverrideReason', _t(context, 'Override reason (required)', 'اجازت کی وجہ (لازمی)')),
        ],
        FilledButton(
          key: const Key('stores-sale-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('stores-sale');
                      await widget.repository.recordSale(
                        operationId: op,
                        itemId: _ctl('saleItem').text.trim(),
                        barcode: _ctl('saleBarcode').text.trim(),
                        qty: _number('saleQty'),
                        counterCode: _ctl('saleCounter').text.trim(),
                        override: _override,
                        overrideReason: _ctl('saleOverrideReason').text.trim(),
                      );
                      _ops.remove('stores-sale');
                      _override = false;
                    },
                    'Counter sale recorded.',
                    'کاؤنٹر فروخت درج ہو گئی۔',
                  ),
          child: Text(_t(context, 'Save sale', 'فروخت محفوظ کریں')),
        ),
        const Divider(),
        Text(_t(context, 'Uniform or book pre-order', 'یونیفارم یا کتاب پیشگی آرڈر'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('stores-pre-student', 'preStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-pre-guardian', 'preGuardian', _t(context, 'Guardian id', 'سرپرست آئی ڈی'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('stores-pre-item', 'preItem', _t(context, 'Item id', 'آئٹم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-pre-size', 'preSize', _t(context, 'Size', 'سائز'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-pre-slot', 'preSlot', _t(context, 'Pickup slot', 'وصولی کا وقت'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-pre-qty', 'preQty', _t(context, 'Quantity', 'مقدار'))),
        ]),
        FilledButton(
          key: const Key('stores-pre-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('stores-preorder');
                      await widget.repository.createPreOrder(
                        operationId: op,
                        studentId: _ctl('preStudent').text.trim(),
                        guardianId: _ctl('preGuardian').text.trim(),
                        itemId: _ctl('preItem').text.trim(),
                        size: _ctl('preSize').text.trim(),
                        slot: _ctl('preSlot').text.trim(),
                        qty: _number('preQty', fallback: 1),
                      );
                      _ops.remove('stores-preorder');
                    },
                    'Pre-order reserved.',
                    'پیشگی آرڈر مخصوص ہو گیا۔',
                  ),
          child: Text(_t(context, 'Reserve pre-order', 'پیشگی آرڈر مخصوص کریں')),
        ),
        const Divider(),
        Text(_t(context, 'Collect reserved order', 'مخصوص آرڈر وصول کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('stores-collect-order', 'collectOrder', _t(context, 'Order id', 'آرڈر آئی ڈی'))),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const Key('stores-collect-run'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final orderId = _ctl('collectOrder').text.trim();
                        final op = _opId('stores-collect-$orderId');
                        await widget.repository.collectOrder(orderId, op);
                        _ops.remove('stores-collect-$orderId');
                      },
                      'Order collected.',
                      'آرڈر وصول ہو گیا۔',
                    ),
            child: Text(_t(context, 'Collect order', 'آرڈر وصول کریں')),
          ),
        ]),
      ],
    ]);
  }

  Widget _canteenSection(BuildContext context) {
    final openOrders = _overview.orders.where((order) => order.isReserved).toList();
    return _section(_t(context, 'Canteen menu, allergies and pre-orders', 'کینٹین مینو، الرجی اور پیشگی آرڈر'), <Widget>[
      if (_overview.menu.isEmpty) Text(_t(context, 'No canteen menu yet.', 'ابھی کوئی کینٹین مینو نہیں۔')),
      for (final entry in _overview.menu)
        Text('${entry.day} · ${_itemName(entry.itemId)} · ${_t(context, 'allergens', 'الرجی')}: ${entry.allergens.isEmpty ? '—' : entry.allergens.join(', ')}'),
      if (_overview.allergies.isNotEmpty) ...<Widget>[
        const SizedBox(height: 4),
        Text(_t(context, 'Parent-declared allergies', 'والدین کی بتائی ہوئی الرجی'), style: Theme.of(context).textTheme.titleSmall),
        for (final allergy in _overview.allergies) Text('${allergy.studentId} · ${allergy.allergen}'),
      ],
      if (widget.canSell) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Canteen pre-order', 'کینٹین پیشگی آرڈر'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('stores-canteen-student', 'canStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-canteen-guardian', 'canGuardian', _t(context, 'Guardian id', 'سرپرست آئی ڈی'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('stores-canteen-menu', 'canMenu', _t(context, 'Menu entry id', 'مینو اندراج آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-canteen-item', 'canItem', _t(context, 'Item id (optional)', 'آئٹم آئی ڈی (اختیاری)'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('stores-canteen-slot', 'canSlot', _t(context, 'Pickup slot', 'وصولی کا وقت'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-canteen-qty', 'canQty', _t(context, 'Quantity', 'مقدار'))),
        ]),
        FilledButton(
          key: const Key('stores-canteen-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('stores-canteen-order');
                      await widget.repository.createCanteenOrder(
                        operationId: op,
                        studentId: _ctl('canStudent').text.trim(),
                        guardianId: _ctl('canGuardian').text.trim(),
                        itemId: _ctl('canItem').text.trim(),
                        menuEntryId: _ctl('canMenu').text.trim(),
                        slot: _ctl('canSlot').text.trim(),
                        qty: _number('canQty', fallback: 1),
                      );
                      _ops.remove('stores-canteen-order');
                    },
                    'Canteen order reserved.',
                    'کینٹین آرڈر مخصوص ہو گیا۔',
                  ),
          child: Text(_t(context, 'Reserve canteen order', 'کینٹین آرڈر مخصوص کریں')),
        ),
      ],
      if (openOrders.isNotEmpty) ...<Widget>[
        const SizedBox(height: 6),
        Text(_t(context, 'Reserved orders', 'مخصوص آرڈرز'), style: Theme.of(context).textTheme.titleSmall),
        for (final order in openOrders)
          Text('${order.id} · ${order.kind} · ${order.size.isEmpty ? '' : '${order.size} · '}${order.qty} × ${_money(order.unitPricePaisa)} · ${order.slot}'),
      ],
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Add canteen menu entry', 'کینٹین مینو اندراج شامل کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('stores-menu-day', 'menuDay', _t(context, 'Day (monday to sunday)', 'دن (monday تا sunday)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-menu-item', 'menuItem', _t(context, 'Canteen item id', 'کینٹین آئٹم آئی ڈی'))),
        ]),
        _field('stores-menu-allergens', 'menuAllergens', _t(context, 'Allergens (comma separated)', 'الرجی (کاما سے الگ)')),
        FilledButton(
          key: const Key('stores-menu-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('stores-menu');
                      await widget.repository.addMenuEntry(
                        operationId: op,
                        day: _ctl('menuDay').text.trim(),
                        itemId: _ctl('menuItem').text.trim(),
                        allergens: _csv('menuAllergens'),
                      );
                      _ops.remove('stores-menu');
                    },
                    'Menu entry saved.',
                    'مینو اندراج محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save menu entry', 'مینو اندراج محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Declare allergy', 'الرجی درج کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('stores-allergy-student', 'allergyStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-allergy-guardian', 'allergyGuardian', _t(context, 'Guardian id', 'سرپرست آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-allergy-name', 'allergyName', _t(context, 'Allergen', 'الرجی'))),
        ]),
        FilledButton(
          key: const Key('stores-allergy-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('stores-allergy');
                      await widget.repository.declareAllergy(
                        operationId: op,
                        studentId: _ctl('allergyStudent').text.trim(),
                        guardianId: _ctl('allergyGuardian').text.trim(),
                        allergen: _ctl('allergyName').text.trim(),
                      );
                      _ops.remove('stores-allergy');
                    },
                    'Allergy declared.',
                    'الرجی درج ہو گئی۔',
                  ),
          child: Text(_t(context, 'Save allergy', 'الرجی محفوظ کریں')),
        ),
      ],
    ]);
  }

  Widget _walletSection(BuildContext context) {
    return _section(_t(context, 'Canteen wallet (ledger-derived)', 'کینٹین والٹ (لیجر سے ماخوذ)'), <Widget>[
      if (_overview.accounts.isEmpty) Text(_t(context, 'No canteen wallet accounts yet.', 'ابھی کوئی کینٹین والٹ اکاؤنٹ نہیں۔')),
      for (final account in _overview.accounts)
        Text(
          '${account.studentId} · ${_t(context, 'balance', 'بیلنس')}: ${_money(account.balancePaisa)} · '
          '${_t(context, 'limit', 'حد')}: ${_money(account.dailyLimitPaisa)} · ${_t(context, 'spent today', 'آج خرچ')}: ${_money(account.spentTodayPaisa)}',
          key: Key('stores-wallet-account-${account.studentId}'),
        ),
      if (_overview.wallet.isNotEmpty) ...<Widget>[
        const SizedBox(height: 4),
        for (final entry in _overview.wallet.take(8))
          Text('${entry.studentId} · ${entry.kind} · ${_money(entry.amountPaisa)}${entry.reason.isEmpty ? '' : ' · ${entry.reason}'}'),
      ],
      if (widget.canWallet) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Wallet operation', 'والٹ کارروائی'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('stores-wallet-student', 'walletStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-wallet-amount', 'walletAmount', _t(context, 'Amount (paisa)', 'رقم (پیسے)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('stores-wallet-reason', 'walletReason', _t(context, 'Reason (optional)', 'وجہ (اختیاری)'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('stores-wallet-limit', 'walletLimit', _t(context, 'Daily limit (paisa)', 'روزانہ حد (پیسے)'))),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const Key('stores-wallet-limit-save'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final op = _opId('stores-wallet-limit');
                        await widget.repository.setWalletLimit(
                          operationId: op,
                          studentId: _ctl('walletStudent').text.trim(),
                          dailyLimitPaisa: _number('walletLimit'),
                        );
                        _ops.remove('stores-wallet-limit');
                      },
                      'Wallet limit saved.',
                      'والٹ حد محفوظ ہو گئی۔',
                    ),
            child: Text(_t(context, 'Save limit', 'حد محفوظ کریں')),
          ),
        ]),
        Wrap(spacing: 8, runSpacing: 4, children: <Widget>[
          FilledButton(
            key: const Key('stores-wallet-topup'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final op = _opId('stores-wallet-topup');
                        await widget.repository.walletTopUp(
                          operationId: op,
                          studentId: _ctl('walletStudent').text.trim(),
                          amountPaisa: _number('walletAmount'),
                          reason: _ctl('walletReason').text.trim(),
                        );
                        _ops.remove('stores-wallet-topup');
                      },
                      'Wallet top-up saved.',
                      'والٹ میں رقم جمع ہو گئی۔',
                    ),
            child: Text(_t(context, 'Top up', 'رقم جمع کریں')),
          ),
          FilledButton(
            key: const Key('stores-wallet-spend'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final op = _opId('stores-wallet-spend');
                        await widget.repository.walletSpend(
                          operationId: op,
                          studentId: _ctl('walletStudent').text.trim(),
                          amountPaisa: _number('walletAmount'),
                          reason: _ctl('walletReason').text.trim(),
                        );
                        _ops.remove('stores-wallet-spend');
                      },
                      'Wallet spend saved.',
                      'والٹ خرچ درج ہو گیا۔',
                    ),
            child: Text(_t(context, 'Spend', 'خرچ کریں')),
          ),
          OutlinedButton(
            key: const Key('stores-wallet-refund'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final op = _opId('stores-wallet-refund');
                        await widget.repository.walletRefund(
                          operationId: op,
                          studentId: _ctl('walletStudent').text.trim(),
                          reason: _ctl('walletReason').text.trim(),
                        );
                        _ops.remove('stores-wallet-refund');
                      },
                      'Wallet balance refunded on exit.',
                      'اختتام پر والٹ بیلنس واپس کر دیا گیا۔',
                    ),
            child: Text(_t(context, 'Refund balance', 'بیلنس واپس کریں')),
          ),
        ]),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final readOnly = !widget.canWrite && !widget.canSell && !widget.canWallet;
    final body = _loading
        ? const Center(child: CircularProgressIndicator())
        : _permissionDenied
            ? Center(
                child: Text(
                  _t(context, 'You do not have access to stores records.', 'آپ کو اسٹور کے ریکارڈ تک رسائی نہیں۔'),
                  key: const Key('stores-denied'),
                ),
              )
            : _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(_error!, key: const Key('stores-error')),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          key: const Key('stores-retry'),
                          onPressed: () => _load(),
                          child: Text(_t(context, 'Try again', 'دوبارہ کوشش کریں')),
                        ),
                      ],
                    ),
                  )
                : SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _stockSection(context),
                        _salesSection(context),
                        _canteenSection(context),
                        _walletSection(context),
                      ],
                    ),
                  );
    return Material(
      type: MaterialType.transparency,
      child: Directionality(
        textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      _t(context, 'Stores, uniform and canteen', 'اسٹورز، یونیفارم اور کینٹین'),
                      key: const Key('stores-title'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  OutlinedButton(
                    key: const Key('stores-sync'),
                    onPressed: _busy || _pendingCount == 0 ? null : _sync,
                    child: Text(_t(context, 'Sync ($_pendingCount)', 'ہم وقت ($_pendingCount)')),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (readOnly)
                _banner('stores-read-only', _t(context, 'Read-only: your role can view stores but not change them.', 'صرف پڑھنے کے لیے: آپ کا کردار اسٹور دیکھ سکتا ہے، بدل نہیں سکتا۔')),
              if (_pendingCount > 0)
                _banner('stores-pending-banner', _t(context, '$_pendingCount stores change(s) queued offline. Retry uses the same operation id.', '$_pendingCount اسٹور تبدیلیاں آف لائن قطار میں ہیں۔ دوبارہ کوشش وہی آپریشن آئی ڈی استعمال کرے گی۔')),
              if (_notice != null) _banner('stores-notice', _notice!),
              if (_actionError != null) _banner('stores-action-error', _actionError!, error: true),
              if (_conflict) _banner('stores-conflict', _t(context, 'A rule or conflict stopped that change. Review the record and try again.', 'کسی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔'), error: true),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}

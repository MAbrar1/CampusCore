import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'public_models.dart';
import 'public_repository.dart';

/// Public website and result lookup (FAM-16: Q-01, Q-02, Q-03, Q-04).
///
/// Shows the public site profile with publish and unpublish, versioned
/// bilingual pages, online admission leads with their spam flags, versioned fee
/// disclosures tied to an approved fee change, published results and public QR
/// verification credentials. Publishing is online-only: an offline screen shows
/// the saved snapshot marked as not live and never pretends a publish happened.
class PublicScreen extends StatefulWidget {
  const PublicScreen({
    super.key,
    required this.repository,
    this.canWrite = true,
    this.forceUrdu,
    this.verifyTenant = '',
    this.verifyBranch = '',
    this.verifySerial = '',
    this.verifyToken = '',
  });

  final PublicRepository repository;
  final bool canWrite;
  final bool? forceUrdu;

  /// Certificate link values from a deep link. When [verifyToken] is set, the
  /// screen checks the token and shows only a minimal valid or invalid status.
  final String verifyTenant;
  final String verifyBranch;
  final String verifySerial;
  final String verifyToken;

  @override
  State<PublicScreen> createState() => _PublicScreenState();
}

class _PublicScreenState extends State<PublicScreen> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _notice;
  String? _actionError;
  bool _conflict = false;
  bool _cached = false;
  bool _verifyBusy = false;
  bool? _verifyValid;
  String? _verifyError;
  int _verifyRequest = 0;
  PublicOverview _overview = const PublicOverview();

  final Map<String, String> _ops = <String, String>{};
  late final Map<String, TextEditingController> _f;

  static const List<String> _fieldNames = <String>[
    'sNameEn', 'sNameUr', 'sTagEn', 'sTagUr', 'sReason',
    'pSlug', 'pTitleEn', 'pTitleUr', 'pBodyEn', 'pBodyUr', 'pId', 'pReason',
    'fDate', 'fCurrency', 'fApproval', 'fRows', 'fId',
    'rsRoll', 'rsDob', 'rsName', 'rsTerm', 'rsClass', 'rsSubjects',
    'cRef', 'cKind', 'cDays', 'cId', 'cReason',
  ];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now().toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final today = '${now.year}-${two(now.month)}-${two(now.day)}';
    final defaults = <String, String>{
      'fDate': today, 'fCurrency': 'PKR', 'cKind': 'student_card', 'cDays': '365',
    };
    _f = <String, TextEditingController>{
      for (final name in _fieldNames) name: TextEditingController(text: defaults[name] ?? ''),
    };
    _load();
    if (widget.verifyToken.trim().isNotEmpty) {
      unawaited(_verifyLinkedCertificate());
    }
  }

  Future<void> _verifyLinkedCertificate() async {
    final request = ++_verifyRequest;
    setState(() {
      _verifyBusy = true;
      _verifyValid = null;
      _verifyError = null;
    });
    try {
      final valid = await widget.repository.verifyCredential(
        tenantId: widget.verifyTenant,
        branchId: widget.verifyBranch,
        token: widget.verifyToken,
      );
      if (!mounted || request != _verifyRequest) return;
      setState(() {
        _verifyValid = valid;
        _verifyBusy = false;
      });
    } on PublicRepositoryException catch (error) {
      if (!mounted || request != _verifyRequest) return;
      setState(() {
        _verifyBusy = false;
        _verifyError = error.isOffline
            ? _t(context, 'This device is offline. Certificate verification needs a connection.', 'یہ ڈیوائس آف لائن ہے۔ سند کی تصدیق کے لیے کنکشن درکار ہے۔')
            : _t(context, 'The certificate could not be verified. Try again.', 'سند کی تصدیق نہیں ہو سکی۔ دوبارہ کوشش کریں۔');
      });
    } catch (_) {
      if (!mounted || request != _verifyRequest) return;
      setState(() {
        _verifyBusy = false;
        _verifyError = _t(context, 'The certificate could not be verified. Try again.', 'سند کی تصدیق نہیں ہو سکی۔ دوبارہ کوشش کریں۔');
      });
    }
  }

  @override
  void didUpdateWidget(covariant PublicScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.verifyTenant == oldWidget.verifyTenant &&
        widget.verifyBranch == oldWidget.verifyBranch &&
        widget.verifyToken == oldWidget.verifyToken) {
      return;
    }
    _verifyBusy = false;
    _verifyValid = null;
    _verifyError = null;
    if (widget.verifyToken.trim().isNotEmpty) {
      unawaited(_verifyLinkedCertificate());
    } else {
      _verifyRequest++;
    }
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

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _actionError = null;
      _conflict = false;
    });
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _cached = widget.repository.servedFromCache;
        _loading = false;
        _error = null;
      });
    } on PublicRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.isOffline
            ? _t(context, 'This device is offline and no saved snapshot is available. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے اور کوئی محفوظ اسنیپ شاٹ موجود نہیں۔ دوبارہ کوشش کریں۔')
            : error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _t(context, 'Website records did not load. Check the connection and try again.', 'ویب سائٹ ریکارڈ لوڈ نہیں ہوئے۔ دوبارہ کوشش کریں۔');
      });
    }
  }

  void _setNotice(String message) => setState(() {
        _notice = message;
        _actionError = null;
        _conflict = false;
      });

  void _setError(Object error) {
    final dashError = error is PublicRepositoryException ? error : null;
    setState(() {
      if (dashError?.isOffline ?? false) {
        _actionError = _t(
          context,
          'This device is offline. Nothing was sent; connect and try again.',
          'یہ ڈیوائس آف لائن ہے۔ کچھ نہیں بھیجا گیا؛ جڑ کر دوبارہ کوشش کریں۔',
        );
      } else {
        _actionError = dashError?.message ?? _t(context, 'The website action failed. Try again.', 'ویب سائٹ کی کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      }
      _conflict = dashError?.isRuleConflict ?? false;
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
      setState(() => _busy = false);
      _setNotice(_t(context, successEn, successUr));
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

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

  String _percentLabel(int value) {
    final raw = value.toString().padLeft(3, '0');
    return '${raw.substring(0, raw.length - 2)}.${raw.substring(raw.length - 2)}%';
  }

  List<Map<String, Object?>> _parseFeeRows(String raw) {
    final rows = <Map<String, Object?>>[];
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final parts = trimmed.split('|');
      if (parts.length != 2 || parts[0].trim().isEmpty) {
        throw const PublicRepositoryException('invalid_request', 'Fee rows must look like: Class name|Head=amount;Head=amount');
      }
      final items = <Map<String, Object?>>[];
      for (final item in parts[1].split(';')) {
        final pair = item.split('=');
        final amount = pair.length == 2 ? int.tryParse(pair[1].trim()) : null;
        if (pair.length != 2 || pair[0].trim().isEmpty || amount == null) {
          throw const PublicRepositoryException('invalid_request', 'Fee rows must look like: Class name|Head=amount;Head=amount');
        }
        items.add(<String, Object?>{'head': pair[0].trim(), 'amountMinor': amount});
      }
      rows.add(<String, Object?>{'className': parts[0].trim(), 'items': items});
    }
    if (rows.isEmpty) {
      throw const PublicRepositoryException('invalid_request', 'Fee rows must look like: Class name|Head=amount;Head=amount');
    }
    return rows;
  }

  List<Map<String, Object?>> _parseSubjects(String raw) {
    final subjects = <Map<String, Object?>>[];
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final parts = trimmed.split('=');
      final marks = parts.length == 2 ? parts[1].split('/') : const <String>[];
      final got = marks.length == 2 ? int.tryParse(marks[0].trim()) : null;
      final max = marks.length == 2 ? int.tryParse(marks[1].trim()) : null;
      if (parts.length != 2 || parts[0].trim().isEmpty || got == null || max == null) {
        throw const PublicRepositoryException('invalid_request', 'Subjects must look like: Subject=marksX100/maxMarksX100');
      }
      subjects.add(<String, Object?>{'name': parts[0].trim(), 'marksX100': got, 'maxMarksX100': max});
    }
    if (subjects.isEmpty) {
      throw const PublicRepositoryException('invalid_request', 'Subjects must look like: Subject=marksX100/maxMarksX100');
    }
    return subjects;
  }

  Widget _siteSection(BuildContext context) {
    final site = _overview.site;
    return _section(_t(context, 'Public site', 'عوامی ویب سائٹ'), <Widget>[
      Text(
        site.published
            ? _t(context, 'Published: the site is live. Cache window ${site.cacheTtlSeconds} seconds.', 'شائع شدہ: سائٹ براہ راست ہے۔ کیش ونڈو ${site.cacheTtlSeconds} سیکنڈ۔')
            : _t(context, 'Unpublished: the site is hidden from the public page and from caches within ${site.cacheTtlSeconds} seconds.', 'غیر شائع: سائٹ ${site.cacheTtlSeconds} سیکنڈ میں عوامی صفحے اور کیش سے غائب ہے۔'),
        key: const Key('public-site-status'),
      ),
      if (site.published) ...<Widget>[
        Text('${site.nameEn} / ${site.nameUr}'),
        Text(site.taglineEn.isEmpty ? site.taglineUr : '${site.taglineEn} · ${site.taglineUr}'),
        Text('${_t(context, 'Published at', 'اشاعت کا وقت')}: ${site.publishedAt}'),
      ],
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Publish or update the site profile', 'سائٹ پروفائل شائع یا اپ ڈیٹ کریں'), style: Theme.of(context).textTheme.titleSmall),
        _field('public-s-name-en', 'sNameEn', _t(context, 'School name (English, approved public)', 'اسکول کا نام (انگریزی)')),
        _field('public-s-name-ur', 'sNameUr', _t(context, 'School name (Urdu)', 'اسکول کا نام (اردو)')),
        _field('public-s-tagline-en', 'sTagEn', _t(context, 'Tagline (English)', 'ٹیگ لائن (انگریزی)')),
        _field('public-s-tagline-ur', 'sTagUr', _t(context, 'Tagline (Urdu)', 'ٹیگ لائن (اردو)')),
        FilledButton(
          key: const Key('public-site-publish'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('public-site-publish');
                      await widget.repository.publishSite(
                        operationId: op,
                        nameEn: _ctl('sNameEn').text,
                        nameUr: _ctl('sNameUr').text,
                        taglineEn: _ctl('sTagEn').text,
                        taglineUr: _ctl('sTagUr').text,
                      );
                      _ops.remove('public-site-publish');
                    },
                    'Public site published.',
                    'عوامی سائٹ شائع ہو گئی۔',
                  ),
          child: Text(_t(context, 'Publish site', 'سائٹ شائع کریں')),
        ),
        const SizedBox(height: 8),
        Row(children: <Widget>[
          Expanded(child: _field('public-s-reason', 'sReason', _t(context, 'Unpublish reason', 'غیر اشاعت کی وجہ'))),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const Key('public-site-unpublish'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final op = _opId('public-site-unpublish');
                        await widget.repository.unpublishSite(operationId: op, reason: _ctl('sReason').text);
                        _ops.remove('public-site-unpublish');
                      },
                      'Public site unpublished.',
                      'عوامی سائٹ غیر شائع ہو گئی۔',
                    ),
            child: Text(_t(context, 'Unpublish site', 'سائٹ غیر شائع کریں')),
          ),
        ]),
      ],
    ]);
  }

  Widget _pagesSection(BuildContext context) {
    return _section(_t(context, 'Pages', 'صفحات'), <Widget>[
      if (_overview.pages.isEmpty) Text(_t(context, 'No site pages yet.', 'ابھی کوئی صفحہ نہیں۔')),
      for (final page in _overview.pages)
        Text(
          '· ${page.slug} v${page.version} · ${page.status} · ${page.titleEn} / ${page.titleUr}',
          key: Key('public-page-${page.id}'),
        ),
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Create a draft page version', 'مسودہ صفحہ ورژن بنائیں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('public-p-slug', 'pSlug', _t(context, 'Slug (e.g. admissions)', 'سلگ'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('public-p-title-en', 'pTitleEn', _t(context, 'Title (English)', 'عنوان (انگریزی)'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('public-p-title-ur', 'pTitleUr', _t(context, 'Title (Urdu)', 'عنوان (اردو)'))),
        ]),
        _field('public-p-body-en', 'pBodyEn', _t(context, 'Body (English)', 'متن (انگریزی)')),
        _field('public-p-body-ur', 'pBodyUr', _t(context, 'Body (Urdu)', 'متن (اردو)')),
        FilledButton(
          key: const Key('public-page-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('public-page-save');
                      await widget.repository.createPage(
                        operationId: op,
                        slug: _ctl('pSlug').text,
                        titleEn: _ctl('pTitleEn').text,
                        titleUr: _ctl('pTitleUr').text,
                        bodyEn: _ctl('pBodyEn').text,
                        bodyUr: _ctl('pBodyUr').text,
                      );
                      _ops.remove('public-page-save');
                    },
                    'Draft page saved.',
                    'مسودہ صفحہ محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save draft page', 'مسودہ محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Row(children: <Widget>[
          Expanded(child: _field('public-p-id', 'pId', _t(context, 'Page id', 'صفحہ آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('public-p-reason', 'pReason', _t(context, 'Unpublish reason', 'غیر اشاعت کی وجہ'))),
        ]),
        Row(children: <Widget>[
          FilledButton(
            key: const Key('public-page-publish'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final op = _opId('public-page-publish');
                        await widget.repository.publishPage(operationId: op, pageId: _ctl('pId').text);
                        _ops.remove('public-page-publish');
                      },
                      'Page published.',
                      'صفحہ شائع ہو گیا۔',
                    ),
            child: Text(_t(context, 'Publish page', 'صفحہ شائع کریں')),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const Key('public-page-unpublish'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final op = _opId('public-page-unpublish');
                        await widget.repository.unpublishPage(
                          operationId: op,
                          pageId: _ctl('pId').text,
                          reason: _ctl('pReason').text,
                        );
                        _ops.remove('public-page-unpublish');
                      },
                      'Page unpublished.',
                      'صفحہ غیر شائع ہو گیا۔',
                    ),
            child: Text(_t(context, 'Unpublish page', 'صفحہ غیر شائع کریں')),
          ),
        ]),
      ],
    ]);
  }

  Widget _leadsSection(BuildContext context) {
    return _section(_t(context, 'Online admission leads', 'آن لائن داخلے کی درخواستیں'), <Widget>[
      if (_overview.leads.isEmpty) Text(_t(context, 'No online admission leads yet.', 'ابھی کوئی آن لائن درخواست نہیں۔')),
      for (final lead in _overview.leads)
        Card(
          key: Key('public-lead-${lead.id}'),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${lead.reference} · ${lead.studentName} · ${lead.classApplied} · ${lead.stage}'),
                Text('${_t(context, 'Guardian', 'سرپرست')}: ${lead.guardianName} · ${lead.guardianPhone}'),
                if (lead.documents.isNotEmpty)
                  Text('${_t(context, 'Documents', 'دستاویزات')}: ${lead.documents.map((doc) => doc.name).join(', ')}'),
                if (lead.flagged)
                  Text('${_t(context, 'Flagged by spam guard', 'اسپام گارڈ نے نشان زد کیا')}: ${lead.flagReason}'),
              ],
            ),
          ),
        ),
    ]);
  }

  Widget _feesSection(BuildContext context) {
    return _section(_t(context, 'Public fee disclosure', 'عوامی فیس تفصیل'), <Widget>[
      if (_overview.disclosures.isEmpty) Text(_t(context, 'No fee disclosure versions yet.', 'ابھی کوئی فیس ورژن نہیں۔')),
      for (final item in _overview.disclosures)
        Text(
          '· v${item.version} · ${item.status} · ${item.effectiveFrom} · ${item.currency} · ${item.approvalRef} · ${item.rows.map((row) => '${row.className}: ${row.totalMinor}').join('; ')}',
          key: Key('public-fee-${item.id}'),
        ),
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Draft a fee disclosure version', 'فیس تفصیل کا مسودہ بنائیں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('public-f-date', 'fDate', _t(context, 'Effective from (YYYY-MM-DD)', 'نافذ تاریخ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('public-f-currency', 'fCurrency', _t(context, 'Currency code', 'کرنسی'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('public-f-approval', 'fApproval', _t(context, 'Approved fee-change reference', 'منظور شدہ فیس ریفرنس'))),
        ]),
        _field('public-f-rows', 'fRows', _t(context, 'Rows: Class|Head=amountMinor;Head=amountMinor', 'قطاریں: کلاس|مد=رقم')),
        FilledButton(
          key: const Key('public-fee-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('public-fee-save');
                      await widget.repository.createFeeDisclosure(
                        operationId: op,
                        effectiveFrom: _ctl('fDate').text,
                        currency: _ctl('fCurrency').text,
                        approvalRef: _ctl('fApproval').text,
                        rows: _parseFeeRows(_ctl('fRows').text),
                      );
                      _ops.remove('public-fee-save');
                    },
                    'Fee disclosure draft saved.',
                    'فیس تفصیل کا مسودہ محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save fee draft', 'مسودہ محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Row(children: <Widget>[
          Expanded(child: _field('public-f-id', 'fId', _t(context, 'Fee disclosure id', 'فیس آئی ڈی'))),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('public-fee-publish'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final op = _opId('public-fee-publish');
                        await widget.repository.publishFeeDisclosure(operationId: op, disclosureId: _ctl('fId').text);
                        _ops.remove('public-fee-publish');
                      },
                      'Fee disclosure published.',
                      'فیس تفصیل شائع ہو گئی۔',
                    ),
            child: Text(_t(context, 'Publish fee disclosure', 'فیس تفصیل شائع کریں')),
          ),
        ]),
      ],
    ]);
  }

  Widget _resultsSection(BuildContext context) {
    return _section(_t(context, 'Result lookup', 'نتیجہ تلاش'), <Widget>[
      if (_overview.results.isEmpty) Text(_t(context, 'No results published for lookup yet.', 'ابھی کوئی نتیجہ شائع نہیں ہوا۔')),
      for (final result in _overview.results)
        Text(
          '· ${result.rollNumber} · ${result.studentName} · ${result.term} · ${result.grade} ${_percentLabel(result.percentageX100)}',
          key: Key('public-result-${result.rollNumber}-${result.term}'),
        ),
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Publish a result sheet', 'نتیجہ شیٹ شائع کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('public-rs-roll', 'rsRoll', _t(context, 'Roll number', 'رول نمبر'))),
          const SizedBox(width: 8),
          Expanded(child: _field('public-rs-dob', 'rsDob', _t(context, 'Date of birth (YYYY-MM-DD)', 'تاریخ پیدائش'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('public-rs-name', 'rsName', _t(context, 'Student name', 'طالب علم کا نام'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('public-rs-term', 'rsTerm', _t(context, 'Term', 'ٹرم'))),
          const SizedBox(width: 8),
          Expanded(child: _field('public-rs-class', 'rsClass', _t(context, 'Class', 'کلاس'))),
        ]),
        _field('public-rs-subjects', 'rsSubjects', _t(context, 'Subjects: Name=marksX100/maxMarksX100', 'مضامین: نام=نمبر/کل')),
        FilledButton(
          key: const Key('public-result-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('public-result-save');
                      await widget.repository.publishResult(
                        operationId: op,
                        rollNumber: _ctl('rsRoll').text,
                        dateOfBirth: _ctl('rsDob').text,
                        studentName: _ctl('rsName').text,
                        term: _ctl('rsTerm').text,
                        classLabel: _ctl('rsClass').text,
                        subjects: _parseSubjects(_ctl('rsSubjects').text),
                      );
                      _ops.remove('public-result-save');
                    },
                    'Result sheet published for lookup.',
                    'نتیجہ شیٹ تلاش کے لیے شائع ہو گئی۔',
                  ),
          child: Text(_t(context, 'Publish result', 'نتیجہ شائع کریں')),
        ),
      ],
    ]);
  }

  Widget _credentialsSection(BuildContext context) {
    return _section(_t(context, 'QR verification credentials', 'کیو آر تصدیقی اسناد'), <Widget>[
      if (_overview.credentials.isEmpty) Text(_t(context, 'No verification credentials issued yet.', 'ابھی کوئی تصدیقی سند جاری نہیں۔')),
      for (final cred in _overview.credentials)
        Text(
          '· ${cred.credRef} · ${cred.kind} · ${cred.status} · ${cred.expiresAt}${cred.revokeReason.isEmpty ? '' : ' · ${cred.revokeReason}'}',
          key: Key('public-credential-${cred.id}'),
        ),
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Issue a verification token', 'تصدیقی ٹوکن جاری کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(flex: 2, child: _field('public-c-ref', 'cRef', _t(context, 'Credential reference', 'سند کا حوالہ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('public-c-kind', 'cKind', _t(context, 'Kind (student_card/staff_card/certificate/other)', 'قسم'))),
          const SizedBox(width: 8),
          Expanded(child: _field('public-c-days', 'cDays', _t(context, 'Valid days', 'دن'))),
        ]),
        FilledButton(
          key: const Key('public-credential-save'),
          onPressed: _busy
              ? null
              : () => _issueCredential(context),
          child: Text(_t(context, 'Issue credential', 'سند جاری کریں')),
        ),
        const SizedBox(height: 8),
        Row(children: <Widget>[
          Expanded(child: _field('public-c-id', 'cId', _t(context, 'Credential id', 'سند آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('public-c-reason', 'cReason', _t(context, 'Revoke reason', 'منسوخی کی وجہ'))),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const Key('public-credential-revoke'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final op = _opId('public-credential-revoke');
                        await widget.repository.revokeCredential(
                          operationId: op,
                          credentialId: _ctl('cId').text,
                          reason: _ctl('cReason').text,
                        );
                        _ops.remove('public-credential-revoke');
                      },
                      'Credential revoked. The verify page now shows only an invalid status.',
                      'سند منسوخ ہو گئی۔ تصدیقی صفحہ اب صرف غلط حالت دکھاتا ہے۔',
                    ),
            child: Text(_t(context, 'Revoke', 'منسوخ کریں')),
          ),
        ]),
      ],
    ]);
  }

  Future<void> _issueCredential(BuildContext context) async {
    String? verifyToken;
    await _run(
      () async {
        final op = _opId('public-credential-save');
        final issued = await widget.repository.issueCredential(
          operationId: op,
          credRef: _ctl('cRef').text,
          kind: _ctl('cKind').text,
          expiresInDays: int.tryParse(_ctl('cDays').text.trim()) ?? 0,
        );
        _ops.remove('public-credential-save');
        verifyToken = issued.verifyToken;
      },
      'Verification credential issued.',
      'تصدیقی سند جاری ہو گئی۔',
    );
    if (!mounted || verifyToken == null) return;
    setState(() {
      _notice = '${_t(context, 'Verify token (shown once)', 'تصدیقی ٹوکن (ایک بار دکھایا گیا)')}: $verifyToken';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            _t(context, 'Public website', 'عوامی ویب سائٹ'),
            key: const Key('public-title'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          if (widget.verifyToken.trim().isNotEmpty)
            Container(
              key: const Key('public-verification-result'),
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _verifyValid == false
                    ? Theme.of(context).colorScheme.errorContainer
                    : Theme.of(context).colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    widget.verifySerial.trim().isEmpty
                        ? _t(context, 'Certificate verification', 'سند کی تصدیق')
                        : _t(context, 'Certificate ${widget.verifySerial.trim()}', 'سند ${widget.verifySerial.trim()}'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  if (_verifyBusy)
                    Text(
                      _t(context, 'Checking the certificate…', 'سند چیک ہو رہی ہے…'),
                      key: const Key('public-verification-busy'),
                    )
                  else if (_verifyValid == true)
                    Text(
                      _t(context, 'Valid certificate', 'درست سند'),
                      key: const Key('public-verification-valid'),
                    )
                  else if (_verifyValid == false)
                    Text(
                      _t(context, 'Invalid or expired certificate', 'غلط یا میعاد ختم شدہ سند'),
                      key: const Key('public-verification-invalid'),
                    )
                  else if (_verifyError != null) ...<Widget>[
                    Text(
                      _verifyError!,
                      key: const Key('public-verification-error'),
                    ),
                    const SizedBox(height: 4),
                    OutlinedButton(
                      key: const Key('public-verification-retry'),
                      onPressed: _verifyLinkedCertificate,
                      child: Text(_t(context, 'Retry', 'دوبارہ کوشش')),
                    ),
                  ],
                ],
              ),
            ),
          if (_cached && !_loading && _error == null)
            _banner(
              'public-cached',
              _t(
                context,
                'Showing the saved snapshot${_overview.generatedAt.isEmpty ? '' : ' from ${_overview.generatedAt}'}. It is not live; publishing needs a connection.',
                'محفوظ اسنیپ شاٹ دکھایا جا رہا ہے۔ یہ براہ راست نہیں؛ اشاعت کے لیے کنکشن درکار ہے۔',
              ),
            ),
          if (!widget.canWrite && !_loading && _error == null)
            _banner(
              'public-read-only',
              _t(context, 'Read-only: your role can view the website records but not publish.', 'صرف پڑھنے کی اجازت: آپ کا کردار ریکارڈ دیکھ سکتا ہے، شائع نہیں کر سکتا۔'),
            ),
          if (_actionError != null) _banner('public-action-error', _actionError!, error: true),
          if (_conflict)
            _banner(
              'public-conflict',
              _t(context, 'A rule or conflict stopped that change. Review the record and try again.', 'کسی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔'),
              error: true,
            ),
          if (_notice != null) _banner('public-notice', _notice!),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(_error!, key: const Key('public-error'), textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('public-retry'),
                      onPressed: _busy ? null : _load,
                      child: Text(_t(context, 'Retry', 'دوبارہ کوشش')),
                    ),
                  ],
                ),
              ),
            )
          else if (!_loading)
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _siteSection(context),
                    _pagesSection(context),
                    _leadsSection(context),
                    _feesSection(context),
                    _resultsSection(context),
                    _credentialsSection(context),
                  ],
                ),
              ),
            )
          else
            const Expanded(child: SizedBox.shrink()),
        ],
      ),
    );
  }
}

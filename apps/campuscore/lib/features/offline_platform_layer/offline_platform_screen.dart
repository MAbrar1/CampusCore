import 'dart:async';

import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:material_ui/material_ui.dart';

import 'offline_platform_repository.dart';
import 'offline_self_test.dart';
import 'offline_tier_registry.dart';
import 'urdu_ocr.dart';
import 'urdu_search.dart';

typedef OcrCapture = Future<List<OcrLine>> Function();

enum _ScreenStatus { loading, ready, offline, error, denied }

/// OF-03, OF-08 and OF-15 screen. The tier registry and search run offline;
/// OCR fields need an explicit human confirmation and the self-test needs real
/// probe results before a report can be saved.
class OfflinePlatformScreen extends StatefulWidget {
  const OfflinePlatformScreen({
    super.key,
    required this.repository,
    this.branchId = '',
    this.selfTest,
    this.captureOcr,
    this.registry,
    this.canRead = true,
    this.canWrite = true,
  });

  final OfflinePlatformRepository repository;
  final String branchId;
  final OfflineSelfTest? selfTest;
  final OcrCapture? captureOcr;
  final OfflineTierRegistry? registry;
  final bool canRead;
  final bool canWrite;

  @override
  State<OfflinePlatformScreen> createState() => _OfflinePlatformScreenState();
}

class _OfflinePlatformScreenState extends State<OfflinePlatformScreen> {
  _ScreenStatus _status = _ScreenStatus.loading;
  Map<String, Object?>? _latest;
  String? _errorMessage;
  String? _notice;
  String? _actionError;
  bool _busy = false;
  int _sequence = 0;

  OfflineTierRegistry get _registry =>
      widget.registry ?? OfflineTierRegistry.catalogue;
  late UrduSearchIndex _tierIndex;
  String _tierQuery = '';
  OcrDocumentKind _ocrKind = OcrDocumentKind.register;
  OcrExtraction? _extraction;
  final Map<String, bool> _confirmations = <String, bool>{};
  final Map<String, TextEditingController> _edits =
      <String, TextEditingController>{};
  OfflineSelfTestReport? _report;

  @override
  void initState() {
    super.initState();
    _buildTierIndex();
    if (!widget.canRead) {
      _status = _ScreenStatus.denied;
      return;
    }
    unawaited(_loadLatest());
  }

  void _buildTierIndex() {
    _tierIndex = UrduSearchIndex(<UrduSearchDocument>[
      for (final entry in _registry.features)
        UrduSearchDocument(
          id: entry.id,
          title: '${entry.name} ${entry.id}',
          subtitle: entry.module,
          keywords: entry.tier.wire.toUpperCase(),
        ),
    ]);
  }

  @override
  void dispose() {
    for (final controller in _edits.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _loadLatest({bool showLoading = true}) async {
    if (!widget.canRead) {
      setState(() => _status = _ScreenStatus.denied);
      return;
    }
    if (showLoading && mounted) {
      setState(() {
        _status = _ScreenStatus.loading;
        _errorMessage = null;
      });
    }
    try {
      final report = await widget.repository.latestSelfTest(widget.branchId);
      if (!mounted) return;
      setState(() {
        _latest = report;
        _status = _ScreenStatus.ready;
        _errorMessage = null;
      });
    } on OfflinePlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        if (error.code == 'permission_denied') {
          _status = _ScreenStatus.denied;
          _errorMessage = error.message;
        } else if (error.isOffline) {
          _status = _ScreenStatus.offline;
          _errorMessage = AppLocalizations.of(context).offlineErrorOffline;
        } else {
          _status = _ScreenStatus.error;
          _errorMessage = error.message;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.error;
        _errorMessage = AppLocalizations.of(context).offlineErrorGeneric;
      });
    }
  }

  String _nextOp(String kind) {
    _sequence++;
    return '$kind-${DateTime.now().microsecondsSinceEpoch}-$_sequence';
  }

  String _fieldLabel(AppLocalizations l10n, String key) => switch (key) {
        'name' => l10n.offlineFieldName,
        'guardian' => l10n.offlineFieldGuardian,
        'admission_no' => l10n.offlineFieldAdmissionNo,
        'class' => l10n.offlineFieldClass,
        'cnic' => l10n.offlineFieldCnic,
        'dob' => l10n.offlineFieldDob,
        'address' => l10n.offlineFieldAddress,
        _ => key,
      };

  String _probeLabel(AppLocalizations l10n, String name) => switch (name) {
        'local_database' => l10n.offlineProbeLocalDatabase,
        'keys' => l10n.offlineProbeKeys,
        'cache_age' => l10n.offlineProbeCacheAge,
        'printer_bridge' => l10n.offlineProbePrinterBridge,
        'queue_capacity' => l10n.offlineProbeQueueCapacity,
        'model_pack_signature' => l10n.offlineProbeModelPackSignature,
        'edge_node' => l10n.offlineProbeEdgeNode,
        'lease_freshness' => l10n.offlineProbeLeaseFreshness,
        _ => name,
      };

  String _statusLabel(AppLocalizations l10n, OfflineProbeStatus status) =>
      switch (status) {
        OfflineProbeStatus.pass => l10n.offlineProbePass,
        OfflineProbeStatus.warn => l10n.offlineProbeWarn,
        OfflineProbeStatus.block => l10n.offlineProbeBlock,
      };

  Future<void> _scanOcr() async {
    final l10n = AppLocalizations.of(context);
    final capture = widget.captureOcr;
    if (capture == null) {
      setState(() {
        _notice = l10n.offlineOcrNoEngine;
        _actionError = null;
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final lines = await capture();
      if (!mounted) return;
      final extraction = UrduOcrParser.parse(_ocrKind, lines);
      for (final controller in _edits.values) {
        controller.dispose();
      }
      _edits.clear();
      _confirmations.clear();
      for (final field in extraction.fields) {
        _confirmations[field.key] = false;
        _edits[field.key] = TextEditingController(text: field.value);
      }
      setState(() {
        _extraction = extraction;
        _busy = false;
        _actionError = null;
        _notice = extraction.isEmpty ? l10n.offlineOcrNoFields : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = l10n.offlineActionFailed;
      });
    }
  }

  Future<void> _confirmOcr() async {
    final l10n = AppLocalizations.of(context);
    final extraction = _extraction;
    if (extraction == null || extraction.isEmpty) return;
    if (!extraction.fields.every((field) => _confirmations[field.key] == true)) {
      setState(() {
        _notice = null;
        _actionError = l10n.offlineOcrConfirmAll;
      });
      return;
    }
    setState(() {
      _busy = true;
      _actionError = null;
      _notice = null;
    });
    try {
      final draft = extraction.confirm(
        confirmations: _confirmations,
        edits: <String, String>{
          for (final entry in _edits.entries) entry.key: entry.value.text,
        },
      );
      final result = await widget.repository.confirmOcr(
        operationId: _nextOp('ocr'),
        branchId: widget.branchId,
        draft: draft,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = result.queued ? l10n.offlineOcrQueued : l10n.offlineOcrSaved;
      });
    } on OcrReviewException {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = l10n.offlineActionFailed;
      });
    } on OfflinePlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = error.message;
      });
    }
  }

  Future<void> _runSelfTest() async {
    final l10n = AppLocalizations.of(context);
    final selfTest = widget.selfTest;
    if (selfTest == null) {
      setState(() {
        _notice = l10n.offlineSelfTestNoProbes;
        _actionError = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _actionError = null;
      _notice = null;
    });
    try {
      final report = await selfTest.run();
      if (!mounted) return;
      setState(() {
        _report = report;
        _busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = l10n.offlineActionFailed;
      });
    }
  }

  Future<void> _submitSelfTest() async {
    final l10n = AppLocalizations.of(context);
    final report = _report;
    if (report == null) return;
    if (!report.allObserved) {
      setState(() {
        _notice = null;
        _actionError = l10n.offlineSelfTestCannotSubmit;
      });
      return;
    }
    setState(() {
      _busy = true;
      _actionError = null;
      _notice = null;
    });
    try {
      final result = await widget.repository.submitSelfTest(
        operationId: _nextOp('self-test'),
        branchId: widget.branchId,
        deviceId: '',
        report: report,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = result.queued ? l10n.offlineSelfTestQueued : l10n.offlineSelfTestSaved;
        _latest = result.data;
      });
    } on OfflinePlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = error.message;
      });
    }
  }

  Future<void> _flush() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final result = await widget.repository.flushQueued();
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (result.queued) {
          _notice = l10n.offlineErrorOffline;
        } else {
          _notice = l10n.offlineSaved;
        }
      });
    } on OfflinePlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_status == _ScreenStatus.denied) {
      return Center(
        child: Text(
          _errorMessage ?? l10n.offlineDenied,
          key: const Key('offline-denied'),
          textAlign: TextAlign.center,
        ),
      );
    }
    if (_status == _ScreenStatus.loading) {
      return const Center(
        child: CircularProgressIndicator(key: Key('offline-loading')),
      );
    }
    if (_status == _ScreenStatus.offline) {
      return _retry(l10n, 'offline-offline', l10n.offlineErrorOffline);
    }
    if (_status == _ScreenStatus.error) {
      return _retry(l10n, 'offline-error', _errorMessage ?? l10n.offlineErrorGeneric);
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Text(l10n.offlinePlatformTitle, key: const Key('offline-title')),
        Text(l10n.offlinePlatformSubtitle),
        if (!widget.canWrite) ...<Widget>[
          const SizedBox(height: 8),
          Text(l10n.offlinePlatformReadOnly, key: const Key('offline-read-only')),
        ],
        if (widget.repository.queuedCount > 0) ...<Widget>[
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Text(
                l10n.offlineQueued(widget.repository.queuedCount),
                key: const Key('offline-queued'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: const Key('offline-flush'),
                onPressed: _busy ? null : _flush,
                child: Text(l10n.offlineFlush),
              ),
            ],
          ),
        ],
        if (_notice != null)
          Text(_notice!, key: const Key('offline-notice')),
        if (_actionError != null)
          Text(_actionError!, key: const Key('offline-action-error')),
        const SizedBox(height: 16),
        Text(l10n.offlineTierRegistryTitle, style: Theme.of(context).textTheme.titleMedium),
        Text(
          l10n.offlineTierCounts(
            _registry.countOf(OfflineTier.t1),
            _registry.countOf(OfflineTier.t2),
            _registry.countOf(OfflineTier.t3),
          ),
          key: const Key('offline-tier-counts'),
        ),
        TextField(
          key: const Key('offline-tier-search'),
          onChanged: (value) => setState(() => _tierQuery = value),
          decoration: InputDecoration(
            labelText: l10n.offlineSearchTitle,
            helperText: l10n.offlineSearchHint,
            hintText: l10n.offlineTierSearchHint,
          ),
        ),
        _tierList(l10n),
        const SizedBox(height: 16),
        Text(l10n.offlineOcrTitle, style: Theme.of(context).textTheme.titleMedium),
        Text(l10n.offlineOcrHelp),
        DropdownButton<OcrDocumentKind>(
          key: const Key('offline-ocr-kind'),
          value: _ocrKind,
          onChanged: _busy
              ? null
              : (value) {
                  if (value != null) setState(() => _ocrKind = value);
                },
          items: <DropdownMenuItem<OcrDocumentKind>>[
            DropdownMenuItem(value: OcrDocumentKind.register, child: Text(l10n.offlineOcrKindRegister)),
            DropdownMenuItem(value: OcrDocumentKind.cnic, child: Text(l10n.offlineOcrKindCnic)),
          ],
        ),
        OutlinedButton(
          key: const Key('offline-ocr-scan'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: _busy ? null : _scanOcr,
          child: Text(l10n.offlineOcrScan),
        ),
        if (_extraction != null && !_extraction!.isEmpty) ..._ocrFields(l10n),
        const SizedBox(height: 16),
        Text(l10n.offlineSelfTestTitle, style: Theme.of(context).textTheme.titleMedium),
        Text(l10n.offlineSelfTestHelp),
        Row(
          children: <Widget>[
            FilledButton(
              key: const Key('offline-selftest-run'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: _busy ? null : _runSelfTest,
              child: Text(l10n.offlineSelfTestRun),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              key: const Key('offline-selftest-submit'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: widget.canWrite && !_busy && _report != null
                  ? _submitSelfTest
                  : null,
              child: Text(l10n.offlineSelfTestSubmit),
            ),
          ],
        ),
        if (_report != null) ..._probeList(l10n, _report!),
        if (_report == null && _latest != null)
          Text(
            '${l10n.offlineSelfTestLatest}: ${_latest!['healthy'] == true ? l10n.offlineSelfTestHealthy : l10n.offlineSelfTestAttention}',
            key: const Key('offline-latest-report'),
          ),
        if (_report == null && _latest == null)
          Text(l10n.offlineSelfTestEmpty, key: const Key('offline-selftest-empty')),
      ],
    );
  }

  Widget _tierList(AppLocalizations l10n) {
    final List<FeatureTierEntry> entries;
    if (_tierQuery.trim().isEmpty) {
      entries = _registry.features.take(80).toList(growable: false);
    } else {
      entries = _tierIndex
          .search(_tierQuery, limit: 80)
          .map((hit) => _registry.entryOf(hit.document.id)!)
          .toList(growable: false);
    }
    if (entries.isEmpty) {
      return Text(l10n.offlineTierEmpty, key: const Key('offline-tier-empty'));
    }
    return Column(
      key: const Key('offline-tier-list'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final entry in entries)
          Padding(
            key: Key('offline-tier-${entry.id}'),
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(
              '${entry.id} · ${entry.name} · ${entry.tier.wire.toUpperCase()}',
            ),
          ),
      ],
    );
  }

  List<Widget> _ocrFields(AppLocalizations l10n) {
    final extraction = _extraction!;
    return <Widget>[
      for (final field in extraction.fields) ...<Widget>[
        Text(
          '${_fieldLabel(l10n, field.key)} · ${l10n.offlineOcrConfidence(field.confidence)}',
          key: Key('offline-ocr-confidence-${field.key}'),
        ),
        if (field.needsReview)
          Text(
            l10n.offlineOcrNeedsReview,
            key: Key('offline-ocr-review-${field.key}'),
          ),
        TextField(
          key: Key('offline-ocr-edit-${field.key}'),
          controller: _edits[field.key],
          enabled: widget.canWrite && !_busy,
          decoration: InputDecoration(labelText: l10n.offlineOcrCorrectValue),
        ),
        CheckboxListTile(
          key: Key('offline-ocr-confirm-${field.key}'),
          value: _confirmations[field.key] == true,
          onChanged: widget.canWrite && !_busy
              ? (value) => setState(() => _confirmations[field.key] = value == true)
              : null,
          title: Text(l10n.offlineOcrConfirmField),
        ),
      ],
      FilledButton(
        key: const Key('offline-ocr-confirm'),
        style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
        onPressed: widget.canWrite && !_busy ? _confirmOcr : null,
        child: Text(l10n.offlineOcrConfirm),
      ),
    ];
  }

  List<Widget> _probeList(AppLocalizations l10n, OfflineSelfTestReport report) {
    final overall = switch (report.overall) {
      OfflineProbeStatus.pass => l10n.offlineSelfTestHealthy,
      OfflineProbeStatus.warn => l10n.offlineSelfTestAttention,
      OfflineProbeStatus.block => l10n.offlineSelfTestBlocked,
    };
    return <Widget>[
      Text(overall, key: const Key('offline-selftest-summary')),
      Text(
        l10n.offlineSelfTestTiers(
          report.tierCounts['T1'] ?? 0,
          report.tierCounts['T2'] ?? 0,
          report.tierCounts['T3'] ?? 0,
        ),
        key: const Key('offline-selftest-tiers'),
      ),
      for (final check in report.checks)
        Padding(
          key: Key('offline-probe-${check.name}'),
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '${_probeLabel(l10n, check.name)} · ${_statusLabel(l10n, check.status)} · ${check.detail}',
              ),
              if (check.remediation.isNotEmpty)
                Text('${l10n.offlineSelfTestRemediation}: ${check.remediation}'),
            ],
          ),
        ),
    ];
  }

  Widget _retry(AppLocalizations l10n, String key, String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(message, key: Key(key), textAlign: TextAlign.center),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('offline-retry'),
              onPressed: _busy ? null : _loadLatest,
              child: Text(l10n.offlineRetry),
            ),
          ],
        ),
      ),
    );
  }
}

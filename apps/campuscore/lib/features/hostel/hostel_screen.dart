import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:material_ui/material_ui.dart';

import 'hostel_models.dart';
import 'hostel_repository.dart';

/// Hostel and boarding workspace (FAM-21: Y-01, Y-02, Y-03): rooms and beds
/// with wardens, resident allocation and transfer history, night roll call and
/// lights-out log with guardian absence alerts, leave-out and visitor passes
/// with guardian approval and OTP check-in, and an auditable movement log.
///
/// States: loading, empty, error with retry, permission denied, read-only,
/// offline saved snapshot and ready. Y-01/Y-02/Y-03 are T1: writes queue
/// offline with a stable operation id and replay in order with the same id.
class HostelScreen extends StatefulWidget {
  const HostelScreen({
    super.key,
    required this.repository,
    this.canRead = true,
    this.canWrite = false,
    this.canApprove = false,
  });

  final HostelRepository repository;
  final bool canRead;
  final bool canWrite;
  final bool canApprove;

  @override
  State<HostelScreen> createState() => _HostelScreenState();
}

class _HostelScreenState extends State<HostelScreen> {
  final Map<String, TextEditingController> _controls =
      <String, TextEditingController>{};
  final Map<String, String> _ops = <String, String>{};
  int _opSeq = 0;

  HostelOverview _overview = const HostelOverview();
  bool _loading = true;
  bool _busy = false;
  bool _cached = false;
  HostelRepositoryException? _error;
  HostelRepositoryException? _actionError;
  bool _conflict = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now().toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final today = '${now.year}-${two(now.month)}-${two(now.day)}';
    _ctl('fRollDate').text = today;
    _ctl('fPassFrom').text = today;
    _load();
  }

  @override
  void dispose() {
    for (final controller in _controls.values) {
      controller.dispose();
    }
    super.dispose();
  }

  AppLocalizations get _l10n => AppLocalizations.of(context);

  /// Keeps a machine value (id, date, time, timestamp) left to right inside
  /// right-to-left Urdu text, so the bidi algorithm does not reorder it.
  String _ltr(Object? value) => '\u2066${value ?? ''}\u2069';

  String _errorText(HostelRepositoryException error) {
    final urdu = Localizations.maybeLocaleOf(context)?.languageCode == 'ur';
    if (!urdu && error.message.trim().isNotEmpty) return error.message;
    if (error.isOffline) return _l10n.hostelErrorOffline;
    if (error.code == 'permission_missing' ||
        error.code == 'permission_denied' ||
        error.code == 'branch_scope' ||
        error.code == 'tenant_scope') {
      return _l10n.hostelErrorPermission;
    }
    if (error.code == 'not_found') return _l10n.hostelErrorNotFound;
    if (error.isRuleConflict) return _l10n.hostelErrorConflict;
    return _l10n.hostelErrorGeneric;
  }

  String _residentStatus(String value) {
    final label = switch (value.trim()) {
      'active' => _l10n.hostelStatusActive,
      'on_leave' => _l10n.hostelStatusOnLeave,
      'checked_out' => _l10n.hostelStatusCheckedOut,
      _ => null,
    };
    return label ?? _ltr(value);
  }

  String _rollLabel(String value) {
    final label = switch (value.trim()) {
      'present' => _l10n.hostelRollPresent,
      'absent' => _l10n.hostelRollAbsent,
      'on_leave' => _l10n.hostelRollOnLeave,
      _ => null,
    };
    return label ?? _ltr(value);
  }

  String _sessionLabel(String value) {
    final label = switch (value.trim()) {
      'evening' => _l10n.hostelSessionEvening,
      'night' => _l10n.hostelSessionNight,
      _ => null,
    };
    return label ?? _ltr(value);
  }

  String _passTypeLabel(String value) {
    final label = switch (value.trim()) {
      'leave' => _l10n.hostelPassLeave,
      'visitor' => _l10n.hostelPassVisitor,
      _ => null,
    };
    return label ?? _ltr(value);
  }

  String _passStatusLabel(String value) {
    final label = switch (value.trim()) {
      'pending_guardian' => _l10n.hostelPassStatusPendingGuardian,
      'approved' => _l10n.hostelPassStatusApproved,
      'checked_out' => _l10n.hostelPassStatusCheckedOut,
      'returned' => _l10n.hostelPassStatusReturned,
      'pending' => _l10n.hostelPassStatusPending,
      'checked_in' => _l10n.hostelPassStatusCheckedIn,
      _ => null,
    };
    return label ?? _ltr(value);
  }

  String _movementLabel(String value) {
    final label = switch (value.trim()) {
      'leave_exit' => _l10n.hostelMoveLeaveExit,
      'leave_return' => _l10n.hostelMoveLeaveReturn,
      'visitor_in' => _l10n.hostelMoveVisitorIn,
      'visitor_out' => _l10n.hostelMoveVisitorOut,
      'bed_transfer' => _l10n.hostelMoveBedTransfer,
      'bed_allocation' => _l10n.hostelMoveBedAllocation,
      _ => null,
    };
    return label ?? _ltr(value);
  }

  TextEditingController _ctl(String key) =>
      _controls.putIfAbsent(key, () => TextEditingController());

  String _opId(String key) => _ops.putIfAbsent(
    key,
    () => '$key-${DateTime.now().microsecondsSinceEpoch}-${_opSeq++}',
  );

  String _text(String key) => _ctl(key).text.trim();

  Future<void> _load() async {
    if (!widget.canRead) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _cached = widget.repository.servedFromCache;
        _loading = false;
      });
    } on HostelRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _refreshQuietly() async {
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _cached = widget.repository.servedFromCache;
      });
    } on HostelRepositoryException catch (_) {
      // The accepted change is already recorded; keep the visible overview.
    }
  }

  Future<void> _perform(
    Future<HostelCommandResult> Function() command,
    String okMessage, {
    String opKey = '',
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final result = await command();
      if (!mounted) return;
      if (result.queued) {
        setState(() {
          _notice = _l10n.hostelNoticeOffline;
        });
      } else {
        final code = '${result.data['code'] ?? ''}'.trim();
        setState(() {
          _notice = code.isNotEmpty ? _l10n.hostelPassCode(code) : okMessage;
        });
        if (opKey.isNotEmpty) _ops.remove(opKey);
        await _refreshQuietly();
      }
    } on HostelRepositoryException catch (error) {
      if (!mounted) return;
      if (!error.isOffline && opKey.isNotEmpty) _ops.remove(opKey);
      setState(() {
        _actionError = error;
        _conflict = error.isRuleConflict;
        if (error.isOffline) {
          _notice = _l10n.hostelNoticeOffline;
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _flush() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final result = await widget.repository.flushQueued();
      if (!mounted) return;
      if (result.queued) {
        setState(() {
          _notice = _l10n.hostelStillOffline;
        });
      } else {
        setState(() {
          _notice = _l10n.hostelQueuedSent;
          _ops.clear();
        });
        await _refreshQuietly();
      }
    } on HostelRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _actionError = error;
        _conflict = error.isRuleConflict;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _saveRoom() {
    final key = 'room';
    final capacity = int.tryParse(_text('fRoomCapacity'));
    if (capacity == null || capacity < 1 || capacity > 200) {
      setState(() {
        _actionError = const HostelRepositoryException(
          'invalid_request',
          'Capacity must be a whole number between 1 and 200.',
        );
        _conflict = false;
      });
      return;
    }
    _perform(
      () => widget.repository.saveRoom(
        operationId: _opId(key),
        roomId: _text('fRoomId'),
        name: _text('fRoomName'),
        capacity: capacity,
        warden: _text('fRoomWarden'),
        wing: _text('fRoomWing'),
      ),
      _l10n.hostelRoomSaved,
      opKey: key,
    );
  }

  void _saveResident() {
    final key = 'resident';
    _perform(
      () => widget.repository.allocateResident(
        operationId: _opId(key),
        studentId: _text('fResidentStudentId'),
        studentReference: _text('fResidentReference'),
        roomId: _text('fResidentRoomId'),
        bedCode: _text('fResidentBedCode'),
        guardianRef: _text('fResidentGuardian'),
        reason: _text('fResidentReason'),
      ),
      _l10n.hostelResidentSaved,
      opKey: key,
    );
  }

  void _recordRollCall() {
    final key = 'roll';
    _perform(
      () => widget.repository.recordRollCall(
        operationId: _opId(key),
        rollDate: _text('fRollDate'),
        session: _text('fRollSession'),
        residentId: _text('fRollResidentId'),
        status: _text('fRollStatus'),
        note: _text('fRollNote'),
        lightsOutAt: _text('fRollLightsOut'),
        notes: _text('fRollNotes'),
      ),
      _l10n.hostelRollSaved,
      opKey: key,
    );
  }

  void _requestPass() {
    final key = 'pass';
    _perform(
      () => widget.repository.requestPass(
        operationId: _opId(key),
        type: _text('fPassType'),
        residentId: _text('fPassResidentId'),
        studentReference: _text('fPassReference'),
        fromDate: _text('fPassFrom'),
        toDate: _text('fPassTo'),
        reason: _text('fPassReason'),
        visitorName: _text('fPassVisitorName'),
        visitorContact: _text('fPassVisitorContact'),
        purpose: _text('fPassPurpose'),
      ),
      _l10n.hostelPassRequested,
      opKey: key,
    );
  }

  Widget _banner(String key, String text, {bool error = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: Key(key),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      color: error ? scheme.errorContainer : scheme.secondaryContainer,
      child: Text(text),
    );
  }

  Widget _field(String key, String controllerKey, String label) {
    return TextField(
      key: Key(key),
      controller: _ctl(controllerKey),
      enabled: widget.canWrite && !_busy,
      decoration: InputDecoration(labelText: label, isDense: true),
    );
  }

  Widget _section(String key, String title, List<Widget> children) {
    return Card(
      key: Key(key),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _button(String key, String label, VoidCallback? onPressed) {
    return FilledButton(
      key: Key(key),
      onPressed: widget.canWrite && !_busy ? onPressed : null,
      child: Text(label),
    );
  }

  Widget _approveButton(String key, String label, VoidCallback? onPressed) {
    return FilledButton(
      key: Key(key),
      onPressed: widget.canApprove && !_busy ? onPressed : null,
      child: Text(label),
    );
  }

  /// Lays form fields in one row on desktop and stacks them on narrow screens,
  /// so long English or Urdu labels stay readable and controls stay usable.
  Widget _formRow(List<Widget> children) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 700) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (var i = 0; i < children.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(height: 8),
                children[i],
              ],
            ],
          );
        }
        return Row(
          children: <Widget>[
            for (var i = 0; i < children.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: children[i]),
            ],
          ],
        );
      },
    );
  }

  String _roomName(String roomId) {
    for (final room in _overview.rooms) {
      if (room.id == roomId) return room.name;
    }
    return roomId;
  }

  List<Widget> _roomSection() {
    final rows = <Widget>[];
    if (_overview.rooms.isEmpty) {
      rows.add(Text(_l10n.hostelNoRooms, key: const Key('hostel-no-rooms')));
    }
    for (final room in _overview.rooms) {
      final occupied = _overview.occupiedIn(room.id);
      rows.add(
        Container(
          key: Key('hostel-room-${room.id}'),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_ltr('${room.name} · ${room.id}')),
              Text(
                _ltr(
                  room.wing.trim().isEmpty
                      ? room.warden
                      : '${room.warden} · ${room.wing}',
                ),
              ),
              Text(_l10n.hostelOccupied(occupied, room.capacity)),
            ],
          ),
        ),
      );
    }
    if (widget.canWrite) {
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field('hostel-room-name', 'fRoomName', _l10n.hostelRoomName),
          _field('hostel-room-id', 'fRoomId', _l10n.hostelRoomId),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field('hostel-room-capacity', 'fRoomCapacity', _l10n.hostelCapacity),
          _field('hostel-room-warden', 'fRoomWarden', _l10n.hostelWarden),
          _field('hostel-room-wing', 'fRoomWing', _l10n.hostelWing),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: _button('hostel-room-save', _l10n.hostelSaveRoom, _saveRoom),
        ),
      );
    }
    return <Widget>[_section('hostel-rooms-section', _l10n.hostelRooms, rows)];
  }

  List<Widget> _residentSection() {
    final rows = <Widget>[];
    if (_overview.residents.isEmpty) {
      rows.add(
        Text(_l10n.hostelNoResidents, key: const Key('hostel-no-residents')),
      );
    }
    for (final resident in _overview.residents) {
      rows.add(
        Container(
          key: Key('hostel-resident-${resident.id}'),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '${_ltr(resident.studentReference)} · ${_residentStatus(resident.status)}',
              ),
              Text(_ltr('${_roomName(resident.roomId)} · ${resident.bedCode}')),
              if (resident.guardianRef.trim().isNotEmpty)
                Text(_ltr(resident.guardianRef)),
              if (resident.history.isNotEmpty) ...<Widget>[
                const SizedBox(height: 4),
                Text(
                  _l10n.hostelHistory,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                for (final item in resident.history)
                  Text(
                    _ltr(
                      '${item.action} · ${_roomName(item.roomId)} · '
                      '${item.bedCode} · ${item.at}',
                    ),
                  ),
              ],
            ],
          ),
        ),
      );
    }
    if (widget.canWrite) {
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field(
            'hostel-resident-student',
            'fResidentStudentId',
            _l10n.hostelStudentId,
          ),
          _field(
            'hostel-resident-reference',
            'fResidentReference',
            _l10n.hostelStudentReference,
          ),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field(
            'hostel-resident-room',
            'fResidentRoomId',
            _l10n.hostelRoomIdField,
          ),
          _field(
            'hostel-resident-bed',
            'fResidentBedCode',
            _l10n.hostelBedCode,
          ),
          _field(
            'hostel-resident-guardian',
            'fResidentGuardian',
            _l10n.hostelGuardianRef,
          ),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field(
            'hostel-resident-reason',
            'fResidentReason',
            _l10n.hostelTransfer,
          ),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: _button(
            'hostel-resident-save',
            _l10n.hostelSaveResident,
            _saveResident,
          ),
        ),
      );
    }
    return <Widget>[
      _section('hostel-residents-section', _l10n.hostelResidents, rows),
    ];
  }

  List<Widget> _rollCallSection() {
    final rows = <Widget>[];
    if (_overview.rollCalls.isEmpty) {
      rows.add(
        Text(_l10n.hostelNoRollCalls, key: const Key('hostel-no-rollcalls')),
      );
    }
    for (final call in _overview.rollCalls) {
      rows.add(
        Container(
          key: Key('hostel-roll-${call.id}'),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '${_ltr(call.rollDate)} · ${_sessionLabel(call.session)} · ${_rollLabel(call.status)}',
              ),
              Text(
                _ltr(
                  '${call.studentReference} · ${_roomName(call.roomId)} · '
                  '${call.bedCode}',
                ),
              ),
              if (call.lightsOutAt.trim().isNotEmpty)
                Text('${_l10n.hostelLightsOut}: ${_ltr(call.lightsOutAt)}'),
              if (call.note.trim().isNotEmpty) Text(_ltr(call.note)),
            ],
          ),
        ),
      );
    }
    if (widget.canWrite) {
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field('hostel-roll-date', 'fRollDate', _l10n.hostelRollDate),
          _field('hostel-roll-session', 'fRollSession', _l10n.hostelSession),
          _field(
            'hostel-roll-resident',
            'fRollResidentId',
            _l10n.hostelResidentId,
          ),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field('hostel-roll-status', 'fRollStatus', _l10n.hostelRollStatus),
          _field('hostel-roll-lights', 'fRollLightsOut', _l10n.hostelLightsOut),
          _field('hostel-roll-note', 'fRollNote', _l10n.hostelNote),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field('hostel-roll-notes', 'fRollNotes', _l10n.hostelNote),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: _button(
            'hostel-roll-save',
            _l10n.hostelRecordRollCall,
            _recordRollCall,
          ),
        ),
      );
    }

    rows.add(const SizedBox(height: 12));
    rows.add(
      Text(_l10n.hostelAlerts, style: Theme.of(context).textTheme.titleSmall),
    );
    if (_overview.alerts.isEmpty) {
      rows.add(Text(_l10n.hostelNoAlerts, key: const Key('hostel-no-alerts')));
    }
    for (final alert in _overview.alerts) {
      rows.add(
        Text(
          _l10n.hostelAlertBody(
            _ltr(alert.studentReference),
            _ltr(alert.message),
          ),
          key: Key('hostel-alert-${alert.id}'),
        ),
      );
    }
    return <Widget>[
      _section('hostel-rollcall-section', _l10n.hostelRollCalls, rows),
    ];
  }

  List<Widget> _passSection() {
    final rows = <Widget>[];
    if (_overview.passes.isEmpty) {
      rows.add(Text(_l10n.hostelNoPasses, key: const Key('hostel-no-passes')));
    }
    for (final pass in _overview.passes) {
      final isLeave = pass.type == 'leave';
      final detail = _ltr(
        isLeave
            ? '${pass.fromDate} - ${pass.toDate}'
            : '${pass.visitorName} · ${pass.purpose}',
      );
      rows.add(
        Container(
          key: Key('hostel-pass-${pass.id}'),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '${_passTypeLabel(pass.type)} · ${_ltr(pass.studentReference)}',
              ),
              Text('${_passStatusLabel(pass.status)} · $detail'),
              if (pass.lateReturn)
                Text(
                  _l10n.hostelLateReturn,
                  key: Key('hostel-pass-late-${pass.id}'),
                ),
              if (_canApprovePass(pass) || _canActOnPass(pass))
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: <Widget>[
                    if (_canApprovePass(pass))
                      _approveButton(
                        'hostel-pass-approve-${pass.id}',
                        _l10n.hostelApprovePass,
                        () => _perform(
                          () => widget.repository.approvePass(
                            operationId: _opId('approve-${pass.id}'),
                            passId: pass.id,
                          ),
                          _l10n.hostelPassApproved,
                          opKey: 'approve-${pass.id}',
                        ),
                      ),
                    if (_canActOnPass(pass))
                      _button(
                        'hostel-pass-action-${pass.id}',
                        _passActionLabel(pass),
                        () => _runPassAction(pass),
                      ),
                  ],
                ),
              if (widget.canWrite &&
                  pass.type == 'visitor' &&
                  pass.status == 'pending')
                _field(
                  'hostel-pass-code',
                  'fPassCode',
                  _l10n.hostelPassCodeField,
                ),
            ],
          ),
        ),
      );
    }
    if (widget.canWrite) {
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field('hostel-pass-type', 'fPassType', _l10n.hostelPassType),
          _field(
            'hostel-pass-resident',
            'fPassResidentId',
            _l10n.hostelResidentId,
          ),
          _field(
            'hostel-pass-reference',
            'fPassReference',
            _l10n.hostelStudentReference,
          ),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field('hostel-pass-from', 'fPassFrom', _l10n.hostelFromDate),
          _field('hostel-pass-to', 'fPassTo', _l10n.hostelToDate),
          _field('hostel-pass-reason', 'fPassReason', _l10n.hostelReason),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field(
            'hostel-pass-visitor-name',
            'fPassVisitorName',
            _l10n.hostelVisitorName,
          ),
          _field(
            'hostel-pass-visitor-contact',
            'fPassVisitorContact',
            _l10n.hostelVisitorContact,
          ),
          _field('hostel-pass-purpose', 'fPassPurpose', _l10n.hostelPurpose),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: _button(
            'hostel-pass-save',
            _l10n.hostelRequestPass,
            _requestPass,
          ),
        ),
      );
    }
    return <Widget>[
      _section('hostel-passes-section', _l10n.hostelPasses, rows),
    ];
  }

  bool _canApprovePass(HostelPass pass) =>
      pass.type == 'leave' &&
      pass.status == 'pending_guardian' &&
      widget.canApprove;

  bool _canActOnPass(HostelPass pass) {
    if (!widget.canWrite) return false;
    if (pass.type == 'leave') {
      return pass.status == 'approved' || pass.status == 'checked_out';
    }
    return pass.status == 'pending' || pass.status == 'checked_in';
  }

  String _passActionLabel(HostelPass pass) {
    if (pass.type == 'leave') {
      return pass.status == 'approved'
          ? _l10n.hostelExitPass
          : _l10n.hostelReturnPass;
    }
    return pass.status == 'pending'
        ? _l10n.hostelVisitorCheckin
        : _l10n.hostelVisitorCheckout;
  }

  void _runPassAction(HostelPass pass) {
    final key = 'action-${pass.id}';
    if (pass.type == 'leave') {
      if (pass.status == 'approved') {
        _perform(
          () => widget.repository.exitPass(
            operationId: _opId(key),
            passId: pass.id,
          ),
          _l10n.hostelPassExited,
          opKey: key,
        );
      } else {
        _perform(
          () => widget.repository.returnPass(
            operationId: _opId(key),
            passId: pass.id,
          ),
          _l10n.hostelPassReturned,
          opKey: key,
        );
      }
      return;
    }
    if (pass.status == 'pending') {
      _perform(
        () => widget.repository.visitorCheckIn(
          operationId: _opId(key),
          passId: pass.id,
          code: _text('fPassCode'),
        ),
        _l10n.hostelVisitorIn,
        opKey: key,
      );
    } else {
      _perform(
        () => widget.repository.visitorCheckOut(
          operationId: _opId(key),
          passId: pass.id,
        ),
        _l10n.hostelVisitorOut,
        opKey: key,
      );
    }
  }

  List<Widget> _movementSection() {
    final rows = <Widget>[];
    if (_overview.movements.isEmpty) {
      rows.add(
        Text(_l10n.hostelNoMovements, key: const Key('hostel-no-movements')),
      );
    }
    for (final move in _overview.movements) {
      rows.add(
        Container(
          key: Key('hostel-move-${move.id}'),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '${_movementLabel(move.kind)} · ${_ltr(move.studentReference)}',
              ),
              Text(
                _ltr(
                  '${_roomName(move.roomId)} · ${move.bedCode} · ${move.at}',
                ),
              ),
              if (move.detail.trim().isNotEmpty) Text(_ltr(move.detail)),
            ],
          ),
        ),
      );
    }
    return <Widget>[
      _section('hostel-movements-section', _l10n.hostelMovements, rows),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.canRead) {
      return Center(
        key: const Key('hostel-denied'),
        child: Text(_l10n.hostelDenied),
      );
    }
    final queued = widget.repository.queuedCount;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            _l10n.hostelTitle,
            key: const Key('hostel-title'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          if (_cached && !_loading && _error == null)
            _banner('hostel-cached', _l10n.hostelCached),
          if (!widget.canWrite &&
              !widget.canApprove &&
              !_loading &&
              _error == null)
            _banner('hostel-read-only', _l10n.hostelReadOnly),
          if (_actionError != null && !_conflict)
            _banner(
              'hostel-action-error',
              _errorText(_actionError!),
              error: true,
            ),
          if (_actionError != null && _conflict)
            _banner('hostel-conflict', _errorText(_actionError!), error: true),
          if (queued > 0) _banner('hostel-queued', _l10n.hostelQueued(queued)),
          if (_notice != null) _banner('hostel-notice', _notice!),
          if (queued > 0 && !_busy && !_loading)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const Key('hostel-flush'),
                onPressed: _flush,
                child: Text(_l10n.hostelFlush),
              ),
            ),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      _errorText(_error!),
                      key: const Key('hostel-error'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('hostel-retry'),
                      onPressed: _load,
                      child: Text(_l10n.hostelRetry),
                    ),
                  ],
                ),
              ),
            )
          else if (!_loading)
            Expanded(
              child: SingleChildScrollView(
                key: const Key('hostel-scroll'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (_overview.empty)
                      Card(
                        key: const Key('hostel-empty'),
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(_l10n.hostelEmpty),
                        ),
                      ),
                    ..._roomSection(),
                    ..._residentSection(),
                    ..._rollCallSection(),
                    ..._passSection(),
                    ..._movementSection(),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'idstudio_canvas.dart';
import 'idstudio_models.dart';
import 'idstudio_preflight.dart';
import 'idstudio_store.dart';

const List<String> _regularBindings = <String>[
  'tenant.identity.name',
  'tenant.identity.logo',
  'subject.photo',
  'subject.full_name',
  'subject.admission_number',
  'subject.employee_number',
  'subject.class',
  'subject.section',
  'subject.role',
  'subject.valid_until',
  'subject.credential_reference',
  'subject.verification_instructions',
  'subject.issue_date',
  'subject.signature_label',
];

/// Visual ID card designer (IDC-03 / IC-01, IC-02, IC-03, IC-20, IC-24).
///
/// The screen renders only generic sample labels. QR is locked to the opaque
/// credential binding. Saving goes through preflight and schema checks.
class IdStudioScreen extends StatefulWidget {
  const IdStudioScreen({
    super.key,
    this.store,
    this.initialSubject = 'student',
    this.initialOrientation = 'landscape',
  });

  final IdStudioTemplateStore? store;
  final String initialSubject;
  final String initialOrientation;

  @override
  State<IdStudioScreen> createState() => _IdStudioScreenState();
}

class _IdStudioScreenState extends State<IdStudioScreen> {
  late final IdStudioTemplateStore _store;
  late final IdStudioHistory _history;
  final FocusNode _canvasFocus = FocusNode();
  final TextEditingController _customName = TextEditingController();
  final TextEditingController _x = TextEditingController();
  final TextEditingController _y = TextEditingController();
  final TextEditingController _width = TextEditingController();
  final TextEditingController _height = TextEditingController();
  final Set<String> _locked = <String>{};

  String _side = 'front';
  String? _selectedIdentity;
  bool _snap = true;
  String? _saveMessage;
  String? _customError;
  IdStudioTemplate? _dragBase;
  IdStudioTemplate? _dragPreview;
  Offset _dragTotalMm = Offset.zero;

  IdStudioTemplate get _template => _history.current;

  @override
  void initState() {
    super.initState();
    _store = widget.store ?? MemoryIdStudioTemplateStore();
    _history = IdStudioHistory(starterIdStudioTemplate(
      subjectType: widget.initialSubject,
      orientation: widget.initialOrientation,
    ));
    _selectInitialField();
  }

  @override
  void dispose() {
    _canvasFocus.dispose();
    _customName.dispose();
    _x.dispose();
    _y.dispose();
    _width.dispose();
    _height.dispose();
    super.dispose();
  }

  void _selectInitialField() {
    final front = _template.fieldsOn('front');
    final preferred = front.where((field) => field.key == 'school_name');
    final chosen = preferred.isNotEmpty ? preferred.first : (front.isNotEmpty ? front.first : null);
    _selectedIdentity = chosen?.identity;
    _syncGeometryControllers();
  }

  IdStudioField? get _selectedField {
    final identity = _selectedIdentity;
    if (identity == null) return null;
    for (final field in _template.fields) {
      if (field.identity == identity) return field;
    }
    return null;
  }

  String _mmText(double value) {
    final fixed = value.toStringAsFixed(2);
    return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  void _syncGeometryControllers() {
    final field = _selectedField;
    if (field == null) {
      _x.text = '';
      _y.text = '';
      _width.text = '';
      _height.text = '';
      return;
    }
    _x.text = _mmText(field.xMm);
    _y.text = _mmText(field.yMm);
    _width.text = _mmText(field.widthMm);
    _height.text = _mmText(field.heightMm);
  }

  double _snapped(double value) => _snap ? (value * 2).round() / 2 : value;

  void _selectField(IdStudioField field) {
    setState(() {
      _selectedIdentity = field.identity;
      _syncGeometryControllers();
    });
    _canvasFocus.requestFocus();
  }

  void _commit(IdStudioTemplate next) {
    setState(() {
      _history.push(next);
      _saveMessage = null;
      _syncGeometryControllers();
    });
  }

  void _undo() {
    if (!_history.canUndo) return;
    setState(() {
      _history.undo();
      _ensureSelection();
      _syncGeometryControllers();
      _saveMessage = null;
    });
  }

  void _redo() {
    if (!_history.canRedo) return;
    setState(() {
      _history.redo();
      _ensureSelection();
      _syncGeometryControllers();
      _saveMessage = null;
    });
  }

  void _ensureSelection() {
    if (_selectedField != null) return;
    final fields = _template.fieldsOn(_side);
    _selectedIdentity =
        fields.isNotEmpty ? fields.first.identity : (_template.fields.isNotEmpty ? _template.fields.first.identity : null);
  }

  void _changeOrientation(String orientation) {
    if (_template.orientation == orientation) return;
    final next = starterIdStudioTemplate(
      subjectType: _template.subjectType,
      orientation: orientation,
      version: _template.version,
    );
    setState(() {
      _side = 'front';
      _locked.clear();
      _history.push(next);
      _ensureSelection();
      _syncGeometryControllers();
      _saveMessage = null;
    });
  }

  void _changeSubject(String? subject) {
    if (subject == null || subject == _template.subjectType) return;
    final next = starterIdStudioTemplate(
      subjectType: subject,
      orientation: _template.orientation,
      version: _template.version,
    );
    setState(() {
      _locked.clear();
      _history.push(next);
      _ensureSelection();
      _syncGeometryControllers();
      _saveMessage = null;
    });
  }

  void _changeSide(String side) {
    if (_side == side) return;
    setState(() {
      _side = side;
      final fields = _template.fieldsOn(side);
      if (fields.isNotEmpty) _selectedIdentity = fields.first.identity;
      _syncGeometryControllers();
    });
  }

  void _replaceSelectedField(IdStudioField updated, {bool history = true}) {
    if (_locked.contains(updated.identity)) return;
    final next = _template.withField(updated);
    if (history) {
      _commit(next);
    } else {
      setState(() {
        _history.replaceCurrent(next);
      });
    }
  }

  void _applyGeometry() {
    final field = _selectedField;
    if (field == null || _locked.contains(field.identity)) return;
    final x = double.tryParse(_x.text.trim().replaceAll(',', '.'));
    final y = double.tryParse(_y.text.trim().replaceAll(',', '.'));
    final width = double.tryParse(_width.text.trim().replaceAll(',', '.'));
    final height = double.tryParse(_height.text.trim().replaceAll(',', '.'));
    if (x == null || y == null || width == null || height == null) {
      setState(() => _saveMessage = 'Geometry values must be numbers in millimetres.');
      return;
    }
    var updated = field.copyWith(
      xMm: _snapped(x),
      yMm: _snapped(y),
      widthMm: _snapped(width),
      heightMm: _snapped(height),
    );
    if (field.isQr) {
      final side = _snapped(width);
      updated = updated.copyWith(widthMm: side, heightMm: side);
    }
    _replaceSelectedField(updated);
  }

  void _nudge(IdStudioField field, double dxMm, double dyMm) {
    if (_locked.contains(field.identity)) return;
    final updated = field.copyWith(
      xMm: _snapped(field.xMm + dxMm),
      yMm: _snapped(field.yMm + dyMm),
    );
    _replaceSelectedField(updated);
  }

  void _onDragStart() {
    _dragBase = _template;
    _dragPreview = null;
    _dragTotalMm = Offset.zero;
  }

  void _onDragUpdate(Offset deltaMm) {
    final field = _selectedField;
    final base = _dragBase;
    if (field == null || base == null || _locked.contains(field.identity)) return;
    _dragTotalMm += deltaMm;
    final updated = field.copyWith(
      xMm: _snapped(field.xMm + _dragTotalMm.dx),
      yMm: _snapped(field.yMm + _dragTotalMm.dy),
    );
    final preview = base.withField(updated);
    _dragPreview = preview;
    setState(() {
      _history.replaceCurrent(preview);
    });
  }

  void _onDragEnd() {
    final base = _dragBase;
    final preview = _dragPreview;
    _dragBase = null;
    _dragPreview = null;
    _dragTotalMm = Offset.zero;
    if (base == null) return;
    setState(() {
      if (preview != null && preview != base) {
        _history.replaceCurrent(base);
        _history.push(preview);
        _saveMessage = null;
      } else {
        _history.replaceCurrent(base);
      }
      _syncGeometryControllers();
    });
  }

  KeyEventResult _handleCanvasKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final field = _selectedField;
    if (field == null || _locked.contains(field.identity)) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _nudge(field, -0.5, 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _nudge(field, 0.5, 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _nudge(field, 0, -0.5);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _nudge(field, 0, 0.5);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _addCustomField() {
    final name = _customName.text.trim().toLowerCase();
    final customCount = _template.customFieldCount;
    if (customCount >= idCardMaxCustomFields) {
      setState(() => _customError = 'At most $idCardMaxCustomFields custom fields are allowed.');
      return;
    }
    if (!RegExp(r'^[a-z0-9_]{1,24}$').hasMatch(name)) {
      setState(() => _customError = 'Custom field name must use a-z, 0-9 and _ (1-24 characters).');
      return;
    }
    final key = 'custom_$name';
    if (_template.fields.any((field) => field.key == key)) {
      setState(() => _customError = 'A field with that name already exists.');
      return;
    }
    final index = customCount;
    final portrait = _template.orientation == 'portrait';
    final double x;
    final double y;
    final double width;
    if (portrait) {
      width = 22;
      x = 4 + (index % 2) * 23;
      y = 66 + (index ~/ 2) * 5;
    } else {
      width = 22;
      x = 4 + (index % 3) * 24;
      y = 39 + (index ~/ 3) * 5;
    }
    final field = IdStudioField(
      key: key,
      side: _side,
      xMm: x,
      yMm: y,
      widthMm: width,
      heightMm: 4,
      fontSizePt: 6.5,
      alignment: 'left',
      binding: 'custom.$name',
      tenantScoped: true,
    );
    _customName.clear();
    setState(() {
      _customError = null;
      _selectedIdentity = field.identity;
      _history.push(_template.copyWith(fields: <IdStudioField>[..._template.fields, field]));
      _saveMessage = null;
      _syncGeometryControllers();
    });
  }

  Future<void> _saveTemplate() async {
    final result = preflightIdStudioTemplate(_template);
    if (!result.valid) {
      setState(() => _saveMessage = 'Template was not saved. Fix the preflight errors.');
      return;
    }
    try {
      final saved = await _store.save(_template);
      if (!mounted) return;
      setState(() {
        _history.reversion(saved.version);
        _saveMessage = 'Saved version ${saved.version}';
        _syncGeometryControllers();
      });
    } on IdStudioSaveException {
      if (!mounted) return;
      setState(() => _saveMessage = 'Template was not saved. Fix the preflight errors.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final preflight = preflightIdStudioTemplate(_template);
    return Padding(
      padding: const EdgeInsets.all(CampusCoreSpacing.x6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const CampusCorePageHeader(
            title: 'ID Studio',
            subtitle: 'Design CR80 cards within trim, bleed and safe guides. QR carries only the opaque credential.',
          ),
          const SizedBox(height: CampusCoreSpacing.x3),
          Wrap(
            spacing: CampusCoreSpacing.x2,
            runSpacing: CampusCoreSpacing.x2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                key: const Key('idstudio-undo'),
                onPressed: _history.canUndo ? _undo : null,
                icon: const Icon(Icons.undo, size: 18),
                label: const Text('Undo'),
              ),
              OutlinedButton.icon(
                key: const Key('idstudio-redo'),
                onPressed: _history.canRedo ? _redo : null,
                icon: const Icon(Icons.redo, size: 18),
                label: const Text('Redo'),
              ),
              FilledButton.icon(
                key: const Key('idstudio-save-button'),
                onPressed: _saveTemplate,
                icon: const Icon(Icons.save_outlined, size: 18),
                label: const Text('Save template'),
              ),
              Text(
                'Version ${_template.version}',
                key: const Key('idstudio-version-label'),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              if (_saveMessage != null)
                Text(
                  _saveMessage!,
                  key: const Key('idstudio-save-message'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
          const SizedBox(height: CampusCoreSpacing.x3),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final canvasCard = _buildCanvasCard(context, preflight);
                final settings = _buildSettingsPanel(context, preflight);
                if (constraints.maxWidth >= 900) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: SingleChildScrollView(child: canvasCard)),
                      const SizedBox(width: CampusCoreSpacing.x4),
                      SizedBox(
                        width: 380,
                        child: SingleChildScrollView(child: settings),
                      ),
                    ],
                  );
                }
                return SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      canvasCard,
                      const SizedBox(height: CampusCoreSpacing.x4),
                      settings,
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCanvasCard(BuildContext context, IdStudioPreflightResult preflight) {
    final theme = Theme.of(context);
    final fields = _template.fieldsOn(_side);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text('Canvas', style: theme.textTheme.titleMedium)),
                ChoiceChip(
                  key: const Key('idstudio-side-front'),
                  label: const Text('Front'),
                  selected: _side == 'front',
                  onSelected: (_) => _changeSide('front'),
                ),
                const SizedBox(width: CampusCoreSpacing.x2),
                ChoiceChip(
                  key: const Key('idstudio-side-back'),
                  label: const Text('Back'),
                  selected: _side == 'back',
                  onSelected: (_) => _changeSide('back'),
                ),
              ],
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            Text(
              'Card ${_mmText(_template.widthMm)} × ${_mmText(_template.heightMm)} mm'
              '${preflight.pixelWidth != null && preflight.pixelHeight != null ? ' · ${preflight.pixelWidth} × ${preflight.pixelHeight} px at 300 dpi' : ''}',
              key: const Key('idstudio-card-size'),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            Focus(
              key: const Key('idstudio-canvas-focus'),
              focusNode: _canvasFocus,
              onKeyEvent: _handleCanvasKey,
              child: IdStudioCanvas(
                template: _template,
                side: _side,
                selectedIdentity: _selectedIdentity,
                lockedIdentities: _locked,
                onSelect: _selectField,
                onDragStart: _onDragStart,
                onDragUpdateMm: _onDragUpdate,
                onDragEnd: _onDragEnd,
                onBackgroundTap: () => _canvasFocus.requestFocus(),
              ),
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            IdStudioGuideLegend(template: _template),
            const SizedBox(height: CampusCoreSpacing.x3),
            Text('Fields on this face', style: theme.textTheme.labelLarge),
            const SizedBox(height: CampusCoreSpacing.x1),
            Wrap(
              spacing: CampusCoreSpacing.x2,
              runSpacing: CampusCoreSpacing.x1,
              children: [
                for (final field in fields)
                  FilterChip(
                    key: Key('idstudio-layer-${field.side}-${field.key}'),
                    avatar: _locked.contains(field.identity)
                        ? const Icon(Icons.lock, size: 14)
                        : null,
                    label: Text(field.key),
                    selected: _selectedIdentity == field.identity,
                    onSelected: (_) => _selectField(field),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSettingsPanel(BuildContext context, IdStudioPreflightResult preflight) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Template', style: theme.textTheme.titleMedium),
                const SizedBox(height: CampusCoreSpacing.x2),
                DropdownButtonFormField<String>(
                  key: const Key('idstudio-subject-dropdown'),
                  initialValue: _template.subjectType,
                  decoration: const InputDecoration(labelText: 'Card subject'),
                  items: const [
                    DropdownMenuItem(value: 'student', child: Text('Student')),
                    DropdownMenuItem(value: 'staff', child: Text('Staff')),
                  ],
                  onChanged: _changeSubject,
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                Text('Orientation', style: theme.textTheme.labelLarge),
                const SizedBox(height: CampusCoreSpacing.x1),
                Wrap(
                  spacing: CampusCoreSpacing.x2,
                  children: [
                    ChoiceChip(
                      key: const Key('idstudio-orientation-landscape'),
                      label: const Text('Landscape'),
                      selected: _template.orientation == 'landscape',
                      onSelected: (_) => _changeOrientation('landscape'),
                    ),
                    ChoiceChip(
                      key: const Key('idstudio-orientation-portrait'),
                      label: const Text('Portrait'),
                      selected: _template.orientation == 'portrait',
                      onSelected: (_) => _changeOrientation('portrait'),
                    ),
                  ],
                ),
                SwitchListTile(
                  key: const Key('idstudio-snap-switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Snap 0.5 mm'),
                  value: _snap,
                  onChanged: (value) => setState(() => _snap = value),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: CampusCoreSpacing.x3),
        Card(
          key: const Key('idstudio-preflight-card'),
          child: Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Preflight', style: theme.textTheme.titleMedium),
                const SizedBox(height: CampusCoreSpacing.x1),
                Text(
                  preflight.valid ? 'Preflight passed' : 'Preflight failed',
                  key: const Key('idstudio-preflight-status'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: preflight.valid ? theme.colorScheme.primary : theme.colorScheme.error,
                  ),
                ),
                const SizedBox(height: CampusCoreSpacing.x1),
                Text(
                  preflight.schemaValid ? 'Schema valid' : 'Schema invalid',
                  key: const Key('idstudio-schema-status'),
                  style: theme.textTheme.bodySmall,
                ),
                for (var i = 0; i < preflight.errors.length; i++) ...[
                  const SizedBox(height: CampusCoreSpacing.x1),
                  Text(
                    preflight.errors[i],
                    key: Key('idstudio-preflight-error-$i'),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
                  ),
                ],
                for (final warning in preflight.warnings) ...[
                  const SizedBox(height: CampusCoreSpacing.x1),
                  Text(warning, style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: CampusCoreSpacing.x3),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x3),
            child: _buildInspector(context),
          ),
        ),
        const SizedBox(height: CampusCoreSpacing.x3),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Custom fields', style: theme.textTheme.titleMedium),
                const SizedBox(height: CampusCoreSpacing.x1),
                Text(
                  '${_template.customFieldCount} of $idCardMaxCustomFields used',
                  key: const Key('idstudio-custom-count'),
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                TextField(
                  key: const Key('idstudio-custom-name-field'),
                  controller: _customName,
                  decoration: const InputDecoration(
                    labelText: 'Field name',
                    hintText: 'house',
                  ),
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: const Key('idstudio-add-custom-field'),
                    onPressed: _addCustomField,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add custom field'),
                  ),
                ),
                if (_customError != null) ...[
                  const SizedBox(height: CampusCoreSpacing.x1),
                  Text(
                    _customError!,
                    key: const Key('idstudio-custom-error'),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInspector(BuildContext context) {
    final theme = Theme.of(context);
    final field = _selectedField;
    if (field == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Field inspector', style: theme.textTheme.titleMedium),
          const SizedBox(height: CampusCoreSpacing.x1),
          const Text('Select a field on the canvas to bind and position it.'),
        ],
      );
    }
    final locked = _locked.contains(field.identity);
    final bindings = field.isCustom ? <String>[field.binding] : _regularBindings;
    final currentBinding = bindings.contains(field.binding)
        ? field.binding
        : (field.isQr ? 'credential.opaque' : bindings.first);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text('Field: ${field.key}', style: theme.textTheme.titleMedium)),
            if (locked) const Icon(Icons.lock, size: 18),
          ],
        ),
        const SizedBox(height: CampusCoreSpacing.x2),
        if (field.isQr) ...[
          Text(
            'credential.opaque',
            key: const Key('idstudio-qr-binding'),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: CampusCoreSpacing.x1),
          Text(
            'QR is bound to the opaque credential only. Plaintext personal data is blocked.',
            key: const Key('idstudio-qr-note'),
            style: theme.textTheme.bodySmall,
          ),
        ] else
          DropdownButtonFormField<String>(
            key: const Key('idstudio-binding-dropdown'),
            initialValue: currentBinding,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Binding'),
            items: [
              for (final binding in bindings)
                DropdownMenuItem(
                  value: binding,
                  child: Text(binding, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: locked || field.isCustom
                ? null
                : (value) {
                    if (value != null) {
                      _replaceSelectedField(field.copyWith(binding: value));
                    }
                  },
          ),
        const SizedBox(height: CampusCoreSpacing.x2),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('idstudio-x-field'),
                controller: _x,
                enabled: !locked,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'X mm'),
                onSubmitted: (_) => _applyGeometry(),
              ),
            ),
            const SizedBox(width: CampusCoreSpacing.x2),
            Expanded(
              child: TextField(
                key: const Key('idstudio-y-field'),
                controller: _y,
                enabled: !locked,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Y mm'),
                onSubmitted: (_) => _applyGeometry(),
              ),
            ),
          ],
        ),
        const SizedBox(height: CampusCoreSpacing.x2),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('idstudio-width-field'),
                controller: _width,
                enabled: !locked,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Width mm'),
                onSubmitted: (_) => _applyGeometry(),
              ),
            ),
            const SizedBox(width: CampusCoreSpacing.x2),
            Expanded(
              child: TextField(
                key: const Key('idstudio-height-field'),
                controller: _height,
                enabled: !locked,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Height mm'),
                onSubmitted: (_) => _applyGeometry(),
              ),
            ),
          ],
        ),
        const SizedBox(height: CampusCoreSpacing.x2),
        DropdownButtonFormField<String>(
          key: const Key('idstudio-alignment-dropdown'),
          initialValue: field.alignment,
          decoration: const InputDecoration(labelText: 'Alignment'),
          items: const [
            DropdownMenuItem(value: 'left', child: Text('Left')),
            DropdownMenuItem(value: 'center', child: Text('Center')),
            DropdownMenuItem(value: 'right', child: Text('Right')),
          ],
          onChanged: locked
              ? null
              : (value) {
                  if (value != null) {
                    _replaceSelectedField(field.copyWith(alignment: value));
                  }
                },
        ),
        const SizedBox(height: CampusCoreSpacing.x2),
        Wrap(
          spacing: CampusCoreSpacing.x1,
          children: [
            IconButton(
              key: const Key('idstudio-nudge-left'),
              tooltip: 'Nudge left 0.5 mm',
              onPressed: locked ? null : () => _nudge(field, -0.5, 0),
              icon: const Icon(Icons.arrow_left),
            ),
            IconButton(
              key: const Key('idstudio-nudge-right'),
              tooltip: 'Nudge right 0.5 mm',
              onPressed: locked ? null : () => _nudge(field, 0.5, 0),
              icon: const Icon(Icons.arrow_right),
            ),
            IconButton(
              key: const Key('idstudio-nudge-up'),
              tooltip: 'Nudge up 0.5 mm',
              onPressed: locked ? null : () => _nudge(field, 0, -0.5),
              icon: const Icon(Icons.arrow_drop_up),
            ),
            IconButton(
              key: const Key('idstudio-nudge-down'),
              tooltip: 'Nudge down 0.5 mm',
              onPressed: locked ? null : () => _nudge(field, 0, 0.5),
              icon: const Icon(Icons.arrow_drop_down),
            ),
          ],
        ),
        CheckboxListTile(
          key: const Key('idstudio-lock-field'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Lock field'),
          value: locked,
          onChanged: (value) {
            setState(() {
              if (value == true) {
                _locked.add(field.identity);
              } else {
                _locked.remove(field.identity);
              }
            });
          },
        ),
      ],
    );
  }
}

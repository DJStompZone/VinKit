import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vinkit_app/services/plate_validator.dart';
import 'package:vinkit_app/services/vin_validator.dart';
import 'package:vinkit_app/theme/app_theme.dart';

/// Full-screen desktop VIN lookup view shown on platforms where live camera
/// barcode scanning is unavailable (such as Windows and Linux).
///
/// Supports direct typing, clipboard pasting, and USB/Bluetooth keyboard-wedge
/// barcode scanners (including Code 39 leading `I`, `*` sentinels, and
/// flexible Normal-mode extraction of trailing characters such as Elantra `A`).
class DesktopVinEntryView extends StatefulWidget {
  /// Creates a [DesktopVinEntryView].
  const DesktopVinEntryView({
    super.key,
    required this.validator,
    required this.onSubmitVin,
    required this.themeMode,
    required this.onCycleThemeMode,
    this.plateValidator = const PlateValidator(),
    this.onSubmitPlate,
    this.selectedPlateState = UsStates.defaultStateCode,
    this.onPlateStateChanged,
    this.strictness = VinScanStrictness.normal,
    this.onStrictnessChanged,
    this.onOpenHistory,
    this.historyCount = 0,
    this.onOpenSettings,
  });

  /// Validator used to normalize and validate VIN entries and barcode payloads.
  final VinValidator validator;

  /// Invoked with a validated 17-character VIN when submitted.
  final ValueChanged<String> onSubmitVin;

  /// Validator used to normalize and validate license plate entries.
  final PlateValidator plateValidator;

  /// Optional callback invoked with a validated plate and US state code.
  final void Function(String plate, String state)? onSubmitPlate;

  /// Currently selected two-letter US state code for plate lookups.
  final String selectedPlateState;

  /// Optional callback invoked when the user changes the plate state dropdown.
  final ValueChanged<String>? onPlateStateChanged;

  /// Active application theme mode shown in the top bar toggle.
  final ThemeMode themeMode;

  /// Callback cycling between system, light, and dark themes.
  final VoidCallback onCycleThemeMode;

  /// Active barcode matching strictness (`Normal` or `Strict`).
  final VinScanStrictness strictness;

  /// Callback invoked when the user switches matching strictness.
  final ValueChanged<VinScanStrictness>? onStrictnessChanged;

  /// Optional callback opening the Recent VIN Searches history sheet.
  final VoidCallback? onOpenHistory;

  /// Number of saved VIN searches displayed on the history action badge.
  final int historyCount;

  /// Optional callback opening the Settings & Diagnostics sheet.
  final VoidCallback? onOpenSettings;

  @override
  State<DesktopVinEntryView> createState() => _DesktopVinEntryViewState();
}

enum _DesktopLookupTab { vin, plate }

class _DesktopVinEntryViewState extends State<DesktopVinEntryView> {
  final TextEditingController _controller = TextEditingController();
  final TextEditingController _plateController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final FocusNode _plateFocusNode = FocusNode();
  _DesktopLookupTab _activeTab = _DesktopLookupTab.vin;
  late String _plateState;

  @override
  void initState() {
    super.initState();
    _plateState =
        UsStates.normalizeCode(widget.selectedPlateState) ??
        UsStates.defaultStateCode;
    _controller.addListener(_onTextChanged);
    _plateController.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant DesktopVinEntryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedPlateState != widget.selectedPlateState) {
      _plateState =
          UsStates.normalizeCode(widget.selectedPlateState) ??
          UsStates.defaultStateCode;
    }
  }

  void _onTextChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  String? _resolveValidVin(String raw) {
    final direct = widget.validator.validate(raw);
    if (direct.isValid) {
      return direct.normalizedVin;
    }
    return widget.validator.extractFromBarcode(
      raw,
      strictness: widget.strictness,
    );
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text;
    if (!mounted || raw == null || raw.trim().isEmpty) {
      return;
    }
    final extracted = widget.validator.extractFromBarcode(
      raw,
      strictness: widget.strictness,
    );
    final normalized = extracted ?? widget.validator.normalizeManualInput(raw);
    _controller.value = TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(offset: normalized.length),
    );
  }

  void _submit() {
    final validVin = _resolveValidVin(_controller.text);
    if (validVin == null) {
      return;
    }
    _controller.clear();
    widget.onSubmitVin(validVin);
    _focusNode.requestFocus();
  }

  Future<void> _pastePlateFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text;
    if (!mounted || raw == null || raw.trim().isEmpty) {
      return;
    }
    final normalized = widget.plateValidator.normalizePlate(raw);
    _plateController.value = TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(offset: normalized.length),
    );
  }

  void _submitPlate() {
    final callback = widget.onSubmitPlate;
    if (callback == null) {
      return;
    }
    final validation = widget.plateValidator.validate(
      rawPlate: _plateController.text,
      rawState: _plateState,
    );
    if (!validation.isValid) {
      return;
    }
    _plateController.clear();
    callback(validation.normalizedPlate, validation.normalizedState);
    _plateFocusNode.requestFocus();
  }

  IconData _themeIconFor(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.light => Icons.light_mode_rounded,
      ThemeMode.dark => Icons.dark_mode_rounded,
      ThemeMode.system => Icons.brightness_auto_rounded,
    };
  }

  String _themeTooltipFor(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.light => 'Theme: Light (tap to switch)',
      ThemeMode.dark => 'Theme: Dark (tap to switch)',
      ThemeMode.system => 'Theme: System (tap to switch)',
    };
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onTextChanged)
      ..dispose();
    _plateController
      ..removeListener(_onTextChanged)
      ..dispose();
    _focusNode.dispose();
    _plateFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final rawText = _controller.text;
    final validVin = _resolveValidVin(rawText);
    final normalized = validVin ?? widget.validator.normalizeManualInput(rawText);
    final validation = widget.validator.validate(normalized);
    final showValidationError = rawText.trim().isNotEmpty && validVin == null;

    final rawPlateText = _plateController.text;
    final normalizedPlate = widget.plateValidator.normalizePlate(rawPlateText);
    final plateValidation = widget.plateValidator.validate(
      rawPlate: normalizedPlate,
      rawState: _plateState,
    );
    final showPlateError =
        rawPlateText.trim().isNotEmpty && !plateValidation.isValid;
    final supportsPlate = widget.onSubmitPlate != null;
    final isPlateTab = supportsPlate && _activeTab == _DesktopLookupTab.plate;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Image.asset(
                'assets/images/vinkit_icon.png',
                width: 26,
                height: 26,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.qr_code_scanner_rounded, size: 22),
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'VinKit',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
        actions: <Widget>[
          if (widget.onOpenHistory != null)
            IconButton(
              key: const Key('open_history_button'),
              onPressed: widget.onOpenHistory,
              tooltip: widget.historyCount > 0
                  ? 'Recent VIN Searches (${widget.historyCount})'
                  : 'Recent VIN Searches',
              icon: Badge(
                isLabelVisible: widget.historyCount > 0,
                label: Text('${widget.historyCount}'),
                child: const Icon(Icons.history_rounded),
              ),
            ),
          IconButton(
            onPressed: widget.onCycleThemeMode,
            tooltip: _themeTooltipFor(widget.themeMode),
            icon: Icon(_themeIconFor(widget.themeMode)),
          ),
          if (widget.onOpenSettings != null)
            IconButton(
              key: const Key('open_settings_button'),
              onPressed: widget.onOpenSettings,
              tooltip: 'Settings & Diagnostics',
              icon: const Icon(Icons.settings_outlined),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    height: 4,
                    decoration: const BoxDecoration(
                      gradient: AppTheme.brandGradient,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Container(
                              width: 46,
                              height: 46,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(13),
                                boxShadow: <BoxShadow>[
                                  BoxShadow(
                                    color: AppTheme.brandCoral
                                        .withValues(alpha: 0.28),
                                    blurRadius: 14,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(13),
                                child: Image.asset(
                                  'assets/images/vinkit_icon.png',
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => Container(
                                    color: colorScheme.primaryContainer,
                                    alignment: Alignment.center,
                                    child: Icon(
                                      Icons.directions_car_filled_rounded,
                                      color: colorScheme.onPrimaryContainer,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    isPlateTab
                                        ? 'License Plate Lookup'
                                        : 'VIN Spec Lookup',
                                    style: theme.textTheme.titleLarge?.copyWith(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    isPlateTab
                                        ? 'Look up vehicle specs, engine oil, and fluids by US plate'
                                        : 'Type, paste, or scan with a USB barcode scanner',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                    if (supportsPlate) ...<Widget>[
                      const SizedBox(height: 16),
                      SegmentedButton<_DesktopLookupTab>(
                        key: const Key('desktop_lookup_mode_toggle'),
                        showSelectedIcon: false,
                        segments: const <ButtonSegment<_DesktopLookupTab>>[
                          ButtonSegment<_DesktopLookupTab>(
                            value: _DesktopLookupTab.vin,
                            label: Text('VIN'),
                            icon: Icon(Icons.qr_code_scanner_rounded, size: 16),
                          ),
                          ButtonSegment<_DesktopLookupTab>(
                            value: _DesktopLookupTab.plate,
                            label: Text('License Plate'),
                            icon: Icon(Icons.directions_car_outlined, size: 16),
                          ),
                        ],
                        selected: <_DesktopLookupTab>{_activeTab},
                        onSelectionChanged: (selection) {
                          if (selection.isNotEmpty) {
                            setState(() => _activeTab = selection.first);
                          }
                        },
                      ),
                    ],
                    if (!isPlateTab &&
                        widget.onStrictnessChanged != null) ...<Widget>[
                      const SizedBox(height: 16),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 8,
                        children: <Widget>[
                          Text(
                            'Scan Strictness',
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SegmentedButton<VinScanStrictness>(
                            showSelectedIcon: false,
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                            ),
                            segments: const <ButtonSegment<VinScanStrictness>>[
                              ButtonSegment<VinScanStrictness>(
                                value: VinScanStrictness.normal,
                                label: Text('Normal'),
                              ),
                              ButtonSegment<VinScanStrictness>(
                                value: VinScanStrictness.strict,
                                label: Text('Strict'),
                              ),
                            ],
                            selected: <VinScanStrictness>{widget.strictness},
                            onSelectionChanged: (selection) {
                              if (selection.isNotEmpty) {
                                widget.onStrictnessChanged!(selection.first);
                              }
                            },
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 20),
                    if (isPlateTab) ...<Widget>[
                      DropdownButtonFormField<String>(
                        key: const Key('desktop_plate_state_dropdown'),
                        initialValue: _plateState,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'State',
                          prefixIcon: Icon(Icons.flag_outlined),
                        ),
                        items: UsStates.byCode.entries
                            .map(
                              (entry) => DropdownMenuItem<String>(
                                value: entry.key,
                                child: Text('${entry.value} (${entry.key})'),
                              ),
                            )
                            .toList(growable: false),
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _plateState = value);
                            widget.onPlateStateChanged?.call(value);
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('desktop_plate_number_field'),
                        controller: _plateController,
                        focusNode: _plateFocusNode,
                        textCapitalization: TextCapitalization.characters,
                        textInputAction: TextInputAction.search,
                        autocorrect: false,
                        enableSuggestions: false,
                        maxLength: PlateValidator.maxPlateLength,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.8,
                        ),
                        decoration: InputDecoration(
                          labelText: 'License Plate Number',
                          hintText: 'ABC123',
                          counterText: '',
                          errorText: showPlateError
                              ? plateValidation.errorMessage
                              : null,
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              if (rawPlateText.isNotEmpty)
                                IconButton(
                                  tooltip: 'Clear plate',
                                  onPressed: _plateController.clear,
                                  icon: const Icon(Icons.close_rounded),
                                ),
                              IconButton(
                                tooltip: 'Paste from clipboard',
                                onPressed: _pastePlateFromClipboard,
                                icon: const Icon(Icons.content_paste_rounded),
                              ),
                            ],
                          ),
                        ),
                        onSubmitted: (_) => _submitPlate(),
                      ),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        key: const Key('desktop_plate_submit_button'),
                        onPressed:
                            plateValidation.isValid ? _submitPlate : null,
                        icon: const Icon(Icons.search_rounded),
                        label: const Text('Look Up Plate Specs'),
                      ),
                    ] else ...<Widget>[
                      TextField(
                        controller: _controller,
                        focusNode: _focusNode,
                        autofocus: true,
                        textCapitalization: TextCapitalization.characters,
                        textInputAction: TextInputAction.search,
                        autocorrect: false,
                        enableSuggestions: false,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.4,
                        ),
                        decoration: InputDecoration(
                          labelText: '17-Character VIN',
                          hintText: '1FM5K8GCXNGA77516',
                          errorText: showValidationError
                              ? validation.errorMessage
                              : null,
                          errorMaxLines: 2,
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              if (rawText.isNotEmpty)
                                IconButton(
                                  tooltip: 'Clear VIN',
                                  onPressed: _controller.clear,
                                  icon: const Icon(Icons.close_rounded),
                                ),
                              IconButton(
                                tooltip: 'Paste from clipboard',
                                onPressed: _pasteFromClipboard,
                                icon: const Icon(Icons.content_paste_rounded),
                              ),
                            ],
                          ),
                        ),
                        onSubmitted: (_) => _submit(),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Text(
                            validVin != null
                                ? 'Valid 17-character VIN ready'
                                : 'Alphanumeric (no I, O, Q)',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: validVin != null
                                  ? colorScheme.primary
                                  : colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '${normalized.length} / ${VinValidator.vinLength}',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w700,
                              color: validVin != null
                                  ? colorScheme.primary
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        onPressed: validVin != null ? _submit : null,
                        icon: const Icon(Icons.search_rounded),
                        label: const Text('Look Up Vehicle Specs'),
                      ),
                    ],
                    const SizedBox(height: 14),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.info_outline_rounded,
                              size: 18,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Live camera scanning and on-device PaddleOCR v5 OCR are available on Android and iOS. Desktop mode supports keyboard, clipboard, and USB barcode scanners.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

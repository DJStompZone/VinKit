import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vinkit_app/services/plate_validator.dart';
import 'package:vinkit_app/theme/app_theme.dart';

/// Selected license plate number and US state code returned by
/// [ManualPlateSheet].
typedef PlateEntrySubmission = ({String plate, String state});

/// Modal bottom sheet allowing users to type or paste a license plate number
/// and choose its issuing US state before initiating a lookup.
class ManualPlateSheet extends StatefulWidget {
  /// Creates a [ManualPlateSheet].
  const ManualPlateSheet({
    super.key,
    this.validator = const PlateValidator(),
    this.initialPlate,
    this.initialState = UsStates.defaultStateCode,
  });

  /// Validator used for normalizing and validating manual plate input.
  final PlateValidator validator;

  /// Optional prefilled license plate string.
  final String? initialPlate;

  /// Initial two-letter US state code selected in the dropdown.
  final String initialState;

  @override
  State<ManualPlateSheet> createState() => _ManualPlateSheetState();
}

class _ManualPlateSheetState extends State<ManualPlateSheet> {
  late final TextEditingController _controller;
  late String _selectedState;

  @override
  void initState() {
    super.initState();
    _selectedState =
        UsStates.normalizeCode(widget.initialState) ??
        UsStates.defaultStateCode;
    final initial = widget.initialPlate == null
        ? ''
        : widget.validator.normalizePlate(widget.initialPlate!);
    _controller = TextEditingController(text: initial);
    _controller.addListener(_onTextChanged);
  }

  void _onTextChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text;
    if (!mounted || raw == null || raw.trim().isEmpty) {
      return;
    }
    final normalized = widget.validator.normalizePlate(raw);
    _controller.value = TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(offset: normalized.length),
    );
  }

  void _submit() {
    final validation = widget.validator.validate(
      rawPlate: _controller.text,
      rawState: _selectedState,
    );
    if (!validation.isValid) {
      return;
    }
    Navigator.of(context).pop<PlateEntrySubmission>((
      plate: validation.normalizedPlate,
      state: validation.normalizedState,
    ));
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onTextChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final normalized = widget.validator.normalizePlate(_controller.text);
    final validation = widget.validator.validate(
      rawPlate: normalized,
      rawState: _selectedState,
    );
    final showValidationError = normalized.isNotEmpty && !validation.isValid;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    gradient: AppTheme.brandGradient,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.directions_car_outlined,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Enter License Plate',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Select the issuing US state and enter the license plate characters to look up vehicle specs, engine oil, and fluid capacities.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              key: const Key('manual_plate_state_dropdown'),
              initialValue: _selectedState,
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
                  setState(() => _selectedState = value);
                }
              },
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('manual_plate_number_field'),
              controller: _controller,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.search,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: PlateValidator.maxPlateLength,
              inputFormatters: <TextInputFormatter>[
                _PlateTextInputFormatter(widget.validator),
              ],
              style: theme.textTheme.headlineSmall?.copyWith(
                fontFamily: 'monospace',
                fontWeight: FontWeight.w800,
                letterSpacing: 2.2,
              ),
              decoration: InputDecoration(
                labelText: 'License Plate Number',
                hintText: 'ABC123',
                counterText: '',
                errorText: showValidationError ? validation.errorMessage : null,
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (normalized.isNotEmpty)
                      IconButton(
                        tooltip: 'Clear plate',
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
            const SizedBox(height: 20),
            FilledButton.icon(
              key: const Key('manual_plate_submit_button'),
              onPressed: validation.isValid ? _submit : null,
              icon: const Icon(Icons.search_rounded),
              label: const Text('Look Up Plate'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlateTextInputFormatter extends TextInputFormatter {
  const _PlateTextInputFormatter(this.validator);

  final PlateValidator validator;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final normalized = validator.normalizePlate(newValue.text);
    final rawCursor = newValue.selection.extentOffset.clamp(
      0,
      newValue.text.length,
    );
    final normalizedCursor = validator
        .normalizePlate(newValue.text.substring(0, rawCursor))
        .length;

    return TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(
        offset: normalizedCursor.clamp(0, normalized.length),
      ),
    );
  }
}

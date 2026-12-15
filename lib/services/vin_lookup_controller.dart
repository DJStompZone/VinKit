import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:vinkit_app/models/vin_lookup_exception.dart';
import 'package:vinkit_app/models/vin_lookup_state.dart';
import 'package:vinkit_app/services/crash_reporting_service.dart';
import 'package:vinkit_app/services/plate_lookup_service.dart';
import 'package:vinkit_app/services/plate_validator.dart';
import 'package:vinkit_app/services/vin_history_service.dart';
import 'package:vinkit_app/services/vin_lookup_service.dart';
import 'package:vinkit_app/services/vin_validator.dart';

/// Coordinates VIN and license plate validation, lookup execution, retries,
/// and state resets.
class VinLookupController extends ChangeNotifier {
  /// Creates a [VinLookupController] backed by [service], optional
  /// [plateService], and validators.
  VinLookupController({
    required this.service,
    this.plateService,
    this.validator = const VinValidator(),
    this.plateValidator = const PlateValidator(),
    this.crashReportingService,
    this.historyService,
  });

  /// Service used to fetch decoded vehicle data for a validated VIN.
  final VinLookupService service;

  /// Optional service used to fetch decoded vehicle data for a license plate.
  final PlateLookupService? plateService;

  /// Validator used to normalize and validate candidate VINs.
  final VinValidator validator;

  /// Validator used to normalize and validate candidate license plates.
  final PlateValidator plateValidator;

  /// Optional opt-in crash and diagnostic reporting service.
  final CrashReportingService? crashReportingService;

  /// Optional search history service recording successful lookups.
  final VinHistoryService? historyService;

  VinLookupState _state = const VinLookupIdle();
  String? _lastVin;
  String? _lastPlate;
  String? _lastPlateState;
  int _activeRequestId = 0;
  bool _disposed = false;

  /// Current lifecycle state of the lookup flow.
  VinLookupState get state => _state;

  /// Last normalized VIN requested, if any.
  String? get lastVin => _lastVin;

  /// Last normalized license plate requested, if any.
  String? get lastPlate => _lastPlate;

  /// Last normalized US state code requested for a plate lookup, if any.
  String? get lastPlateState => _lastPlateState;

  /// Whether a [PlateLookupService] is configured on this controller.
  bool get supportsPlateLookup => plateService != null;

  /// Validates [rawVin] and queries the backend service when valid.
  Future<void> lookupVin(String rawVin) async {
    if (_disposed) {
      return;
    }

    final validation = validator.validate(rawVin);
    if (!validation.isValid) {
      _activeRequestId++;
      _lastVin = validation.normalizedVin;
      _state = VinLookupFailure(
        vin: validation.normalizedVin,
        error: VinLookupException(
          kind: VinLookupErrorKind.invalidVin,
          message: validation.errorMessage ?? 'Invalid VIN.',
        ),
      );
      _notify();
      return;
    }

    final normalizedVin = validation.normalizedVin;
    final redactedVin = CrashReportingService.redactVin(normalizedVin);
    final requestId = ++_activeRequestId;
    _lastVin = normalizedVin;
    _lastPlate = null;
    _lastPlateState = null;
    _state = VinLookupLoading(vin: normalizedVin);
    _notify();

    unawaited(
      crashReportingService?.logBreadcrumb('VIN lookup started ($redactedVin)'),
    );

    try {
      final result = await service.lookupVin(normalizedVin);
      if (_disposed || requestId != _activeRequestId) {
        return;
      }
      _state = VinLookupSuccess(result: result);
      unawaited(historyService?.recordLookup(result));
      unawaited(
        crashReportingService?.logBreadcrumb(
          'VIN lookup succeeded ($redactedVin)',
        ),
      );
    } on VinLookupException catch (error) {
      if (_disposed || requestId != _activeRequestId) {
        return;
      }
      _state = VinLookupFailure(vin: normalizedVin, error: error);
      // Report unexpected server or payload parsing issues as non-fatal
      // diagnostics when the user has opted in to Crashlytics.
      if (error.kind == VinLookupErrorKind.serverError ||
          error.kind == VinLookupErrorKind.parseError ||
          error.kind == VinLookupErrorKind.unknown) {
        unawaited(
          crashReportingService?.recordNonFatalError(
            error,
            StackTrace.current,
            reason: 'VIN lookup failure (${error.kind.name})',
            contextKeys: <String, Object>{
              'last_lookup_error_kind': error.kind.name,
              'last_lookup_vin_prefix': redactedVin,
              if (error.statusCode != null)
                'last_lookup_status_code': error.statusCode!,
            },
          ),
        );
      } else {
        unawaited(
          crashReportingService?.logBreadcrumb(
            'VIN lookup ${error.kind.name} ($redactedVin)',
          ),
        );
      }
    } catch (error, stackTrace) {
      if (_disposed || requestId != _activeRequestId) {
        return;
      }
      _state = VinLookupFailure(
        vin: normalizedVin,
        error: VinLookupException(
          kind: VinLookupErrorKind.unknown,
          message: 'Unexpected error decoding VIN.',
          cause: error,
        ),
      );
      unawaited(
        crashReportingService?.recordNonFatalError(
          error,
          stackTrace,
          reason: 'Unhandled VIN lookup exception',
          contextKeys: <String, Object>{
            'last_lookup_error_kind': VinLookupErrorKind.unknown.name,
            'last_lookup_vin_prefix': redactedVin,
          },
        ),
      );
    }

    _notify();
  }

  /// Validates [plate] and [state] and queries [plateService] when valid.
  Future<void> lookupPlate({
    required String plate,
    required String state,
  }) async {
    if (_disposed) {
      return;
    }

    final validation = plateValidator.validate(
      rawPlate: plate,
      rawState: state,
    );
    final displayLabel = validation.normalizedState.isNotEmpty
        ? '${validation.normalizedState} • ${validation.normalizedPlate}'
        : validation.normalizedPlate;

    if (!validation.isValid) {
      _activeRequestId++;
      _lastVin = null;
      _lastPlate = validation.normalizedPlate;
      _lastPlateState = validation.normalizedState;
      _state = VinLookupFailure(
        vin: displayLabel,
        error: VinLookupException(
          kind: VinLookupErrorKind.invalidVin,
          message: validation.errorMessage ?? 'Invalid license plate or state.',
        ),
      );
      _notify();
      return;
    }

    final activePlateService = plateService;
    if (activePlateService == null) {
      _activeRequestId++;
      _lastVin = null;
      _lastPlate = validation.normalizedPlate;
      _lastPlateState = validation.normalizedState;
      _state = VinLookupFailure(
        vin: displayLabel,
        error: const VinLookupException(
          kind: VinLookupErrorKind.serverError,
          message: 'License plate lookup is not configured.',
        ),
      );
      _notify();
      return;
    }

    final requestId = ++_activeRequestId;
    _lastVin = null;
    _lastPlate = validation.normalizedPlate;
    _lastPlateState = validation.normalizedState;
    _state = VinLookupLoading(vin: displayLabel);
    _notify();

    unawaited(
      crashReportingService?.logBreadcrumb(
        'Plate lookup started (${validation.normalizedState})',
      ),
    );

    try {
      final result = await activePlateService.lookupPlate(
        plate: validation.normalizedPlate,
        state: validation.normalizedState,
      );
      if (_disposed || requestId != _activeRequestId) {
        return;
      }
      _state = VinLookupSuccess(result: result);
      unawaited(historyService?.recordLookup(result));
      unawaited(
        crashReportingService?.logBreadcrumb(
          'Plate lookup succeeded (${validation.normalizedState})',
        ),
      );
    } on VinLookupException catch (error) {
      if (_disposed || requestId != _activeRequestId) {
        return;
      }
      _state = VinLookupFailure(vin: displayLabel, error: error);
      if (error.kind == VinLookupErrorKind.serverError ||
          error.kind == VinLookupErrorKind.parseError ||
          error.kind == VinLookupErrorKind.unknown) {
        unawaited(
          crashReportingService?.recordNonFatalError(
            error,
            StackTrace.current,
            reason: 'Plate lookup failure (${error.kind.name})',
            contextKeys: <String, Object>{
              'last_lookup_error_kind': error.kind.name,
              'last_lookup_plate_state': validation.normalizedState,
              if (error.statusCode != null)
                'last_lookup_status_code': error.statusCode!,
            },
          ),
        );
      } else {
        unawaited(
          crashReportingService?.logBreadcrumb(
            'Plate lookup ${error.kind.name} (${validation.normalizedState})',
          ),
        );
      }
    } catch (error, stackTrace) {
      if (_disposed || requestId != _activeRequestId) {
        return;
      }
      _state = VinLookupFailure(
        vin: displayLabel,
        error: VinLookupException(
          kind: VinLookupErrorKind.unknown,
          message: 'Unexpected error decoding license plate.',
          cause: error,
        ),
      );
      unawaited(
        crashReportingService?.recordNonFatalError(
          error,
          stackTrace,
          reason: 'Unhandled plate lookup exception',
          contextKeys: <String, Object>{
            'last_lookup_error_kind': VinLookupErrorKind.unknown.name,
            'last_lookup_plate_state': validation.normalizedState,
          },
        ),
      );
    }

    _notify();
  }

  /// Retries the most recently attempted VIN or license plate lookup.
  Future<void> retry() async {
    final vin = _lastVin;
    if (vin != null && vin.isNotEmpty) {
      await lookupVin(vin);
      return;
    }
    final plate = _lastPlate;
    final state = _lastPlateState;
    if (plate != null &&
        plate.isNotEmpty &&
        state != null &&
        state.isNotEmpty) {
      await lookupPlate(plate: plate, state: state);
    }
  }

  /// Resets the state to idle and discards any in-flight request completions.
  void reset() {
    if (_disposed) {
      return;
    }
    _activeRequestId++;
    _lastVin = null;
    _lastPlate = null;
    _lastPlateState = null;
    if (_state is! VinLookupIdle) {
      _state = const VinLookupIdle();
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

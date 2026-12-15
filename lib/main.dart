import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:vinkit_app/screens/scanner_screen.dart';
import 'package:vinkit_app/services/crash_reporting_service.dart';
import 'package:vinkit_app/services/plate_lookup_service.dart';
import 'package:vinkit_app/services/scanner_feedback_service.dart';
import 'package:vinkit_app/services/stomp_zone_plate_service.dart';
import 'package:vinkit_app/services/stomp_zone_vin_service.dart';
import 'package:vinkit_app/services/vin_history_service.dart';
import 'package:vinkit_app/services/vin_lookup_controller.dart';
import 'package:vinkit_app/services/vin_lookup_service.dart';
import 'package:vinkit_app/services/vin_ocr_service.dart';
import 'package:vinkit_app/services/vin_validator.dart';
import 'package:vinkit_app/theme/app_theme.dart';
import 'package:vinkit_app/widgets/startup_splash_overlay.dart';

/// Application entry point initializing Flutter bindings, opt-in Firebase
/// Crashlytics error reporting, and launching [VinKitApp].
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final crashReportingService = CrashReportingService();
  final historyService = VinHistoryService();
  await Future.wait<void>(<Future<void>>[
    crashReportingService.initialize(),
    historyService.load(),
  ]);

  runApp(
    VinKitApp(
      crashReportingService: crashReportingService,
      historyService: historyService,
    ),
  );
}

/// Root Material 3 application widget configuring themes, startup splash flair,
/// opt-in crash diagnostics, and VIN services.
class VinKitApp extends StatefulWidget {
  /// Creates a [VinKitApp] with optional dependency overrides for testing.
  const VinKitApp({
    super.key,
    this.vinLookupService,
    this.plateLookupService,
    this.validator = const VinValidator(),
    this.feedbackService = const PlatformScannerFeedbackService(),
    this.ocrService,
    this.crashReportingService,
    this.historyService,
    this.initialThemeMode = ThemeMode.system,
    this.showStartupSplash = true,
  });

  /// Optional [VinLookupService] override; defaults to [StompZoneVinService].
  final VinLookupService? vinLookupService;

  /// Optional [PlateLookupService] override; defaults to [StompZonePlateService].
  final PlateLookupService? plateLookupService;

  /// Validator instance shared across scanner, OCR, and manual VIN entry flows.
  final VinValidator validator;

  /// Service playing audible beep and haptic feedback on valid VIN scans.
  final ScannerFeedbackService feedbackService;

  /// Optional on-device OCR service override (defaults to `mobile_ocr` on Android/iOS).
  final VinOcrService? ocrService;

  /// Optional opt-in Crashlytics and diagnostic reporting service.
  final CrashReportingService? crashReportingService;

  /// Optional persisted VIN search history service override.
  final VinHistoryService? historyService;

  /// Initial Material theme mode.
  final ThemeMode initialThemeMode;

  /// Whether to show the animated branded startup splash overlay on launch.
  final bool showStartupSplash;

  @override
  State<VinKitApp> createState() => _VinKitAppState();
}

class _VinKitAppState extends State<VinKitApp> {
  late final VinLookupService _service;
  late final bool _ownsService;
  late final PlateLookupService _plateService;
  late final bool _ownsPlateService;
  late final CrashReportingService _crashReportingService;
  late final bool _ownsCrashReportingService;
  late final VinHistoryService _historyService;
  late final bool _ownsHistoryService;
  late final VinLookupController _vinController;
  late ThemeMode _themeMode;
  late bool _showSplash;

  @override
  void initState() {
    super.initState();
    _ownsService = widget.vinLookupService == null;
    _service =
        widget.vinLookupService ?? StompZoneVinService(validator: widget.validator);
    _ownsPlateService = widget.plateLookupService == null;
    _plateService = widget.plateLookupService ?? StompZonePlateService();
    _ownsCrashReportingService = widget.crashReportingService == null;
    _crashReportingService =
        widget.crashReportingService ?? CrashReportingService();
    _ownsHistoryService = widget.historyService == null;
    _historyService = widget.historyService ?? VinHistoryService();
    if (!_historyService.isLoaded) {
      unawaited(_historyService.load());
    }
    _vinController = VinLookupController(
      service: _service,
      plateService: _plateService,
      validator: widget.validator,
      crashReportingService: _crashReportingService,
      historyService: _historyService,
    );
    _themeMode = widget.initialThemeMode;
    _showSplash = widget.showStartupSplash;
  }

  void _cycleThemeMode() {
    setState(() {
      _themeMode = switch (_themeMode) {
        ThemeMode.system => ThemeMode.light,
        ThemeMode.light => ThemeMode.dark,
        ThemeMode.dark => ThemeMode.system,
      };
    });
  }

  void _setThemeMode(ThemeMode mode) {
    if (_themeMode != mode) {
      setState(() => _themeMode = mode);
    }
  }

  @override
  void dispose() {
    _vinController.dispose();
    if (_ownsService) {
      _service.dispose();
    }
    if (_ownsPlateService) {
      _plateService.dispose();
    }
    if (_ownsCrashReportingService) {
      _crashReportingService.dispose();
    }
    if (_ownsHistoryService) {
      _historyService.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VinKit',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: _themeMode,
      home: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          ScannerScreen(
            vinController: _vinController,
            validator: widget.validator,
            themeMode: _themeMode,
            onCycleThemeMode: _cycleThemeMode,
            onThemeModeChanged: _setThemeMode,
            feedbackService: widget.feedbackService,
            ocrService: widget.ocrService,
            crashReportingService: _crashReportingService,
            historyService: _historyService,
            deferCameraPermissionPrompt: _showSplash,
          ),
          if (_showSplash)
            StartupSplashOverlay(
              onFinished: () {
                if (mounted) {
                  setState(() => _showSplash = false);
                }
              },
            ),
        ],
      ),
    );
  }
}

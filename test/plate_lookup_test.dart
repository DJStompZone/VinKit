import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vinkit_app/models/vin_lookup_exception.dart';
import 'package:vinkit_app/models/vin_lookup_result.dart';
import 'package:vinkit_app/models/vin_lookup_state.dart';
import 'package:vinkit_app/screens/scanner_screen.dart';
import 'package:vinkit_app/services/crash_reporting_service.dart';
import 'package:vinkit_app/services/plate_lookup_service.dart';
import 'package:vinkit_app/services/plate_validator.dart';
import 'package:vinkit_app/services/scanner_feedback_service.dart';
import 'package:vinkit_app/services/stomp_zone_plate_service.dart';
import 'package:vinkit_app/services/vin_history_service.dart';
import 'package:vinkit_app/services/vin_history_storage.dart';
import 'package:vinkit_app/services/vin_lookup_controller.dart';
import 'package:vinkit_app/services/vin_lookup_service.dart';
import 'package:vinkit_app/services/vin_ocr_service.dart';
import 'package:vinkit_app/services/vin_validator.dart';
import 'package:vinkit_app/theme/app_theme.dart';
import 'package:vinkit_app/widgets/manual_plate_sheet.dart';

const Map<String, dynamic> _samplePlateApiPayload = <String, dynamic>{
  'vehicle': <String, dynamic>{
    'id': 152216,
    'make': 'Toyota',
    'model': 'Highlander',
    'type': 'Highlander 3.5 V6 24V 4WD',
    'yearFrom': 2021,
    'yearTo': 2022,
    'fuleType': 'Petrol',
    'powers': <String, dynamic>{'hp': 295, 'kw': 220, 'rpm': 6600},
    'cylinderCC': 3456,
    'driveType': 'AWD',
    'engineBuild': 'V',
    'category': 'Cars & Light Duty Trucks',
    'counts': <String, dynamic>{'valve': 4, 'cylinders': 6},
  },
  'components': <Map<String, dynamic>>[
    <String, dynamic>{
      'id': 995081,
      'name': 'Engine',
      'code': '2GR-FKS',
      'appOrder': 1,
      'vehicleComponentVolumes': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'Capacity',
          'value': '5.8',
          'unit': 'US quarts',
          'condition': 'Service fill',
        },
        <String, dynamic>{
          'name': 'Filter capacity',
          'value': '0.211',
          'unit': 'US quarts',
          'condition': '',
        },
      ],
      'recommendedProduct': <String, dynamic>{
        'name': 'Castrol EDGE 0W-20',
        'temperature': 'year-round',
        'description': '<p>Advanced full synthetic motor oil.</p>',
        'serviceIntervals': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '10000 miles/ 12 months',
            'type': 'Change',
          },
        ],
      },
      'alternateProducts': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'Castrol EDGE Extended Performance 0W-20',
          'temperature': 'year-round',
          'description': '<p>Full synthetic extended drain.</p>',
          'serviceIntervals': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': '10000 miles/ 12 months',
              'type': 'Change',
            },
          ],
        },
      ],
    },
    <String, dynamic>{
      'id': 995083,
      'name': 'Cooling system',
      'code': '',
      'appOrder': 8,
      'vehicleComponentVolumes': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'Capacity',
          'value': '12.26-13',
          'unit': 'US quarts',
          'condition': '',
        },
      ],
      'alternateProducts': <Map<String, dynamic>>[],
    },
  ],
};

class _MockDioAdapter implements HttpClientAdapter {
  _MockDioAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  RequestOptions? lastRequest;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    lastRequest = options;
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _StubVinLookupService implements VinLookupService {
  @override
  Future<VinLookupResult> lookupVin(String vin) async {
    throw const VinLookupException(
      kind: VinLookupErrorKind.notFound,
      message: 'Unused in plate test',
    );
  }

  @override
  void dispose() {}
}

class _FakePlateLookupService implements PlateLookupService {
  _FakePlateLookupService({required this.result});

  final VinLookupResult result;
  final List<(String plate, String state)> requests = <(String, String)>[];

  @override
  Future<VinLookupResult> lookupPlate({
    required String plate,
    required String state,
  }) async {
    requests.add((plate, state));
    return result;
  }

  @override
  void dispose() {}
}

class _NoOpFeedbackService implements ScannerFeedbackService {
  const _NoOpFeedbackService();

  @override
  Future<void> playValidScanFeedback() async {}
}

void main() {
  group('PlateValidator & PlateFrameAssembler', () {
    const validator = PlateValidator();

    test('validates and normalizes plate numbers and US state codes', () {
      final valid = validator.validate(rawPlate: ' abc-123 ', rawState: 'mo');
      expect(valid.isValid, isTrue);
      expect(valid.normalizedPlate, 'ABC123');
      expect(valid.normalizedState, 'MO');

      final badState = validator.validate(rawPlate: 'ABC123', rawState: 'ZZ');
      expect(badState.isValid, isFalse);

      final tooShort = validator.validate(rawPlate: 'A', rawState: 'CA');
      expect(tooShort.isValid, isFalse);
    });

    test('extracts plate candidates and detects US state from OCR blocks', () {
      const ocrResult = VinOcrResult(
        imageSize: Size(1000, 500),
        blocks: <VinOcrTextBlock>[
          VinOcrTextBlock(
            text: 'MISSOURI',
            confidence: 0.94,
            boundingBox: Rect.fromLTRB(340, 30, 660, 90),
          ),
          VinOcrTextBlock(
            text: 'ABC 123',
            confidence: 0.97,
            boundingBox: Rect.fromLTRB(160, 140, 840, 340),
          ),
          VinOcrTextBlock(
            text: 'SHOW ME STATE',
            confidence: 0.90,
            boundingBox: Rect.fromLTRB(300, 390, 700, 440),
          ),
        ],
      );

      final extraction = validator.extractFromOcrResult(ocrResult);
      expect(extraction.detectedState, 'MO');
      expect(extraction.topCandidate?.text, 'ABC123');
      expect(
        extraction.topCandidate!.score,
        greaterThanOrEqualTo(PlateValidator.minLiveCandidateScore),
      );
    });

    test('locks onto consensus plate across 3 frames', () {
      final assembler = PlateFrameAssembler(
        requiredFrames: 3,
        minAgreement: 0.7,
        requiredExactMatches: 2,
      );

      PlateConsensus? last;
      for (var i = 0; i < 3; i++) {
        last = assembler.addExtraction(
          const PlateOcrExtraction(
            candidates: <PlateCandidate>[
              PlateCandidate(text: '7TRJ244', score: 95, confidence: 94),
            ],
            detectedState: 'CA',
          ),
        );
      }

      expect(last, isNotNull);
      expect(last!.isLocked, isTrue);
      expect(last.plate, '7TRJ244');
      expect(last.detectedState, 'CA');
    });
  });

  group('StompZonePlateService', () {
    test('signs HMAC-SHA256 bearer token and adapts plate.stomp.zone JSON', () async {
      final adapter = _MockDioAdapter((options) async {
        return ResponseBody.fromString(
          jsonEncode(_samplePlateApiPayload),
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>[Headers.jsonContentType],
          },
        );
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = StompZonePlateService(
        dio: dio,
        apiSecret: 'test-secret-key',
      );

      final result = await service.lookupPlate(plate: 'abc-123', state: 'mo');

      final authHeader =
          adapter.lastRequest?.headers['Authorization'] as String?;
      expect(authHeader, isNotNull);
      expect(authHeader, matches(RegExp(r'^Bearer \d+\.[0-9a-f]{64}$')));
      expect(adapter.lastRequest?.queryParameters['plate'], 'ABC123');
      expect(adapter.lastRequest?.queryParameters['state'], 'MO');

      expect(result.isPlateLookup, isTrue);
      expect(result.displayIdentifier, 'MO • ABC123');
      expect(result.vehicle.year, 2021);
      expect(result.vehicle.make, 'Toyota');
      expect(result.vehicle.model, 'Highlander');
      expect(result.vehicle.trim, '2021–2022');
      expect(result.vehicle.engine, contains('3.5L'));
      expect(result.vehicle.engine, contains('2GR-FKS'));
      expect(result.primaryOilViscosity, '0W-20');
      expect(result.primaryOilCapacityLabel, '5.8 qt');
      expect(result.oilSpecs.length, 2);
      expect(result.services.length, 2);
      expect(result.services.first.intervalMi, 10000);
      expect(result.services.first.intervalMo, 12);
      expect(result.toPlainTextSummary(), contains('Plate: MO • ABC123'));

      dio.close();
    });

    test('maps HTTP 404 to non-retryable notFound exception', () async {
      final adapter = _MockDioAdapter((_) async {
        return ResponseBody.fromString(
          jsonEncode(<String, dynamic>{'error': 'Vehicle not found'}),
          404,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>[Headers.jsonContentType],
          },
        );
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = StompZonePlateService(dio: dio, apiSecret: 'secret');

      await expectLater(
        service.lookupPlate(plate: 'ZZZZ99', state: 'MO'),
        throwsA(
          isA<VinLookupException>().having(
            (e) => e.kind,
            'kind',
            VinLookupErrorKind.notFound,
          ),
        ),
      );
      dio.close();
    });
  });

  group('Plate lookup controller, history & UI integration', () {
    test('records plate lookup in VinHistoryService and supports retry', () async {
      final parsedResult = StompZonePlateService(
        apiSecret: 'secret',
      ).parsePlateResponse(
        _samplePlateApiPayload,
        plate: 'ABC123',
        state: 'MO',
      );
      final plateService = _FakePlateLookupService(result: parsedResult);
      final historyService = VinHistoryService(
        storage: InMemoryVinHistoryStorage(),
      );
      final controller = VinLookupController(
        service: _StubVinLookupService(),
        plateService: plateService,
        historyService: historyService,
      );

      await controller.lookupPlate(plate: 'ABC123', state: 'MO');
      expect(controller.state, isA<VinLookupSuccess>());
      expect(historyService.count, 1);
      expect(historyService.entries.first.isPlateEntry, isTrue);
      expect(historyService.entries.first.displayIdentifier, 'MO • ABC123');

      await controller.retry();
      expect(plateService.requests.length, 2);

      controller.dispose();
      historyService.dispose();
    });

    testWidgets('ManualPlateSheet returns normalized plate and selected state', (
      tester,
    ) async {
      PlateEntrySubmission? submission;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    submission =
                        await showModalBottomSheet<PlateEntrySubmission>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => const ManualPlateSheet(
                        initialState: 'MO',
                      ),
                    );
                  },
                  child: const Text('Open Plate Sheet'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Plate Sheet'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('manual_plate_number_field')),
        'abc 123',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('manual_plate_submit_button')));
      await tester.pumpAndSettle();

      expect(submission?.plate, 'ABC123');
      expect(submission?.state, 'MO');
    });

    testWidgets(
      'DesktopVinEntryView switches to License Plate tab, looks up plate, and reopens from History',
      (tester) async {
        final parsedResult = StompZonePlateService(
          apiSecret: 'secret',
        ).parsePlateResponse(
          _samplePlateApiPayload,
          plate: 'ABC123',
          state: 'MO',
        );
        final plateService = _FakePlateLookupService(result: parsedResult);
        final historyService = VinHistoryService(
          storage: InMemoryVinHistoryStorage(),
        );
        final controller = VinLookupController(
          service: _StubVinLookupService(),
          plateService: plateService,
          historyService: historyService,
        );
        final crashReportingService = CrashReportingService();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: ScannerScreen(
              vinController: controller,
              validator: const VinValidator(),
              themeMode: ThemeMode.light,
              onCycleThemeMode: () {},
              feedbackService: const _NoOpFeedbackService(),
              crashReportingService: crashReportingService,
              historyService: historyService,
              cameraScannerSupportedOverride: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('License Plate'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('desktop_plate_number_field')),
          'ABC123',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('desktop_plate_submit_button')));
        await tester.pumpAndSettle();

        expect(plateService.requests, contains(('ABC123', 'MO')));
        expect(find.text('2021 Toyota Highlander'), findsOneWidget);
        expect(find.text('MO • ABC123'), findsOneWidget);
        expect(find.text('0W-20'), findsWidgets);
        expect(find.text('5.8 qt'), findsWidgets);

        await tester.tap(find.text('Scan Next Vehicle'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open_history_button')));
        await tester.pumpAndSettle();

        expect(find.text('PLATE'), findsOneWidget);
        expect(find.text('MO • ABC123'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('history_entry_PLATE:MO:ABC123')),
        );
        await tester.pumpAndSettle();

        expect(plateService.requests.length, 2);
        expect(find.text('2021 Toyota Highlander'), findsOneWidget);

        controller.dispose();
        historyService.dispose();
        crashReportingService.dispose();
      },
    );
  });
}

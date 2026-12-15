import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vinkit_app/models/oil_spec.dart';
import 'package:vinkit_app/models/vehicle_info.dart';
import 'package:vinkit_app/models/vehicle_part.dart';
import 'package:vinkit_app/models/vehicle_service_item.dart';
import 'package:vinkit_app/models/vf_match.dart';
import 'package:vinkit_app/models/vin_history_entry.dart';
import 'package:vinkit_app/models/vin_lookup_exception.dart';
import 'package:vinkit_app/models/vin_lookup_result.dart';
import 'package:vinkit_app/screens/scanner_screen.dart';
import 'package:vinkit_app/services/crash_reporting_service.dart';
import 'package:vinkit_app/services/scanner_feedback_service.dart';
import 'package:vinkit_app/services/vin_history_service.dart';
import 'package:vinkit_app/services/vin_history_storage.dart';
import 'package:vinkit_app/services/vin_lookup_controller.dart';
import 'package:vinkit_app/services/vin_lookup_service.dart';
import 'package:vinkit_app/services/vin_validator.dart';
import 'package:vinkit_app/theme/app_theme.dart';
import 'package:vinkit_app/widgets/vin_history_sheet.dart';

const String _explorerVin = '1FM5K8GCXNGA77516';
const String _elantraVin = 'KMHLN4AJ2MU012345';

VinLookupResult _sampleLookupResult({
  required String vin,
  required int year,
  required String make,
  required String model,
  String trim = '',
  String engine = '3.0L V6 Turbo',
  String viscosity = '5W-30',
  double capacityQt = 6.0,
}) {
  return VinLookupResult(
    vin: vin,
    vehicle: VehicleInfo(
      year: year,
      make: make,
      model: model,
      trim: trim,
      engine: engine,
    ),
    partsByCategory: const <String, List<VehiclePart>>{},
    oilSpecs: <OilSpec>[
      OilSpec(
        origin: 'OEM',
        viscosity: viscosity,
        oilType: 'synthetic',
        capacityQt: capacityQt,
        specNotes: '',
        source: 'OEM',
        verified: true,
      ),
    ],
    services: const <VehicleServiceItem>[],
    vfMatches: const <VfMatch>[],
  );
}

class _FakeVinLookupService implements VinLookupService {
  _FakeVinLookupService({
    required this.resultsByVin,
    this.failingVins = const <String>{},
  });

  final Map<String, VinLookupResult> resultsByVin;
  final Set<String> failingVins;
  final List<String> requestedVins = <String>[];

  @override
  Future<VinLookupResult> lookupVin(String vin) async {
    requestedVins.add(vin);
    if (failingVins.contains(vin)) {
      throw const VinLookupException(
        kind: VinLookupErrorKind.notFound,
        message: 'VIN not found.',
      );
    }
    return resultsByVin[vin] ??
        _sampleLookupResult(
          vin: vin,
          year: 2022,
          make: 'Ford',
          model: 'Explorer',
          trim: 'ST',
        );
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
  group('VinHistoryEntry', () {
    test('serializes and deserializes cleanly via JSON', () {
      final result = _sampleLookupResult(
        vin: _explorerVin,
        year: 2022,
        make: 'Ford',
        model: 'Explorer',
        trim: 'ST',
        engine: '3.0L V6 Turbo',
        viscosity: '5W-30',
        capacityQt: 6.0,
      );
      final timestamp = DateTime.utc(2026, 12, 9, 15, 30);
      final entry = VinHistoryEntry.fromLookupResult(
        result,
        searchedAt: timestamp,
      );

      final roundTrip = VinHistoryEntry.fromJson(entry.toJson());
      expect(roundTrip.vin, _explorerVin);
      expect(roundTrip.vehicleTitle, '2022 Ford Explorer ST');
      expect(roundTrip.engine, '3.0L V6 Turbo');
      expect(roundTrip.primaryOilSummary, '5W-30 • 6 qt');
      expect(roundTrip.searchedAt, timestamp);
      expect(roundTrip.matchesQuery('explorer'), isTrue);
      expect(roundTrip.matchesQuery('5w-30'), isTrue);
      expect(roundTrip.matchesQuery('A77516'), isTrue);
      expect(roundTrip.matchesQuery('Honda'), isFalse);
    });
  });

  group('VinHistoryService', () {
    test('records, deduplicates, persists, reloads, removes, and clears', () async {
      final storage = InMemoryVinHistoryStorage();
      final service = VinHistoryService(storage: storage, maxEntries: 2);

      await service.load();
      expect(service.isEmpty, isTrue);

      final firstResult = _sampleLookupResult(
        vin: _explorerVin,
        year: 2022,
        make: 'Ford',
        model: 'Explorer',
        trim: 'ST',
      );
      final secondResult = _sampleLookupResult(
        vin: _elantraVin,
        year: 2021,
        make: 'Hyundai',
        model: 'Elantra',
        engine: '2.0L I4',
        viscosity: '0W-20',
        capacityQt: 4.5,
      );

      await service.recordLookup(
        firstResult,
        searchedAt: DateTime.utc(2026, 12, 9, 10, 0),
      );
      await service.recordLookup(
        secondResult,
        searchedAt: DateTime.utc(2026, 12, 9, 11, 0),
      );

      expect(service.count, 2);
      expect(service.entries.first.vin, _elantraVin);
      expect(service.entries.last.vin, _explorerVin);

      await service.recordLookup(
        firstResult,
        searchedAt: DateTime.utc(2026, 12, 9, 12, 0),
      );
      expect(service.count, 2);
      expect(service.entries.first.vin, _explorerVin);

      final reloaded = VinHistoryService(storage: storage, maxEntries: 2);
      await reloaded.load();
      expect(reloaded.count, 2);
      expect(reloaded.entries.first.vin, _explorerVin);
      expect(reloaded.entries.last.vin, _elantraVin);

      final removed = await reloaded.removeEntry(_elantraVin);
      expect(removed, isTrue);
      expect(reloaded.count, 1);

      final clearedCount = await reloaded.clearHistory();
      expect(clearedCount, 1);
      expect(reloaded.isEmpty, isTrue);
      expect(await storage.readRawJson(), isNull);

      service.dispose();
      reloaded.dispose();
    });

    test('handles corrupt persisted JSON without throwing', () async {
      final storage = InMemoryVinHistoryStorage(initialJson: '{bad json');
      final service = VinHistoryService(storage: storage);

      await service.load();
      expect(service.isLoaded, isTrue);
      expect(service.isEmpty, isTrue);
      service.dispose();
    });
  });

  group('VinLookupController history integration', () {
    test('records successful lookups and skips failed lookups', () async {
      final storage = InMemoryVinHistoryStorage();
      final historyService = VinHistoryService(storage: storage);
      final lookupService = _FakeVinLookupService(
        resultsByVin: <String, VinLookupResult>{
          _explorerVin: _sampleLookupResult(
            vin: _explorerVin,
            year: 2022,
            make: 'Ford',
            model: 'Explorer',
            trim: 'ST',
          ),
        },
        failingVins: <String>{_elantraVin},
      );
      final controller = VinLookupController(
        service: lookupService,
        historyService: historyService,
      );

      await controller.lookupVin(_elantraVin);
      expect(historyService.isEmpty, isTrue);

      await controller.lookupVin(_explorerVin);
      expect(historyService.count, 1);
      expect(historyService.entries.first.vin, _explorerVin);

      controller.dispose();
      historyService.dispose();
    });
  });

  group('VinHistorySheet widget', () {
    testWidgets('filters, removes, and returns selected VIN on tap', (
      tester,
    ) async {
      final historyService = VinHistoryService(
        storage: InMemoryVinHistoryStorage(),
        initialEntries: <VinHistoryEntry>[
          VinHistoryEntry(
            vin: _explorerVin,
            searchedAt: DateTime.now().toUtc(),
            vehicleTitle: '2022 Ford Explorer ST',
            engine: '3.0L V6 Turbo',
            primaryOilSummary: '5W-30 • 6 qt',
          ),
          VinHistoryEntry(
            vin: _elantraVin,
            searchedAt: DateTime.now().toUtc().subtract(
              const Duration(hours: 2),
            ),
            vehicleTitle: '2021 Hyundai Elantra',
            engine: '2.0L I4',
            primaryOilSummary: '0W-20 • 4.5 qt',
          ),
        ],
      );
      VinHistoryEntry? selectedEntry;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    selectedEntry = await showModalBottomSheet<VinHistoryEntry>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => VinHistorySheet(
                        historyService: historyService,
                      ),
                    );
                  },
                  child: const Text('Open History'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open History'));
      await tester.pumpAndSettle();

      expect(find.text('2022 Ford Explorer ST'), findsOneWidget);
      expect(find.text('2021 Hyundai Elantra'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('history_filter_field')),
        'Elantra',
      );
      await tester.pumpAndSettle();

      expect(find.text('2022 Ford Explorer ST'), findsNothing);
      expect(find.text('2021 Hyundai Elantra'), findsOneWidget);

      await tester.tap(find.byKey(const Key('history_remove_$_elantraVin')));
      await tester.pumpAndSettle();

      expect(historyService.count, 1);
      expect(find.text('No Matching VINs'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('history_filter_field')),
        '',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('history_entry_$_explorerVin')));
      await tester.pumpAndSettle();

      expect(selectedEntry?.vin, _explorerVin);
      historyService.dispose();
    });
  });

  group('ScannerScreen & SettingsSheet history flow', () {
    testWidgets(
      'reopens a previously searched VIN from history and clears history from Settings',
      (tester) async {
        final storage = InMemoryVinHistoryStorage();
        final historyService = VinHistoryService(
          storage: storage,
          initialEntries: <VinHistoryEntry>[
            VinHistoryEntry(
              vin: _explorerVin,
              searchedAt: DateTime.now().toUtc(),
              vehicleTitle: '2022 Ford Explorer ST',
              engine: '3.0L V6 Turbo',
              primaryOilSummary: '5W-30 • 6 qt',
            ),
          ],
        );
        final lookupService = _FakeVinLookupService(
          resultsByVin: <String, VinLookupResult>{
            _explorerVin: _sampleLookupResult(
              vin: _explorerVin,
              year: 2022,
              make: 'Ford',
              model: 'Explorer',
              trim: 'ST',
            ),
          },
        );
        final vinController = VinLookupController(
          service: lookupService,
          historyService: historyService,
        );
        final crashReportingService = CrashReportingService();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: ScannerScreen(
              vinController: vinController,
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

        await tester.tap(find.byKey(const Key('open_history_button')));
        await tester.pumpAndSettle();

        expect(find.text('Recent VIN Searches'), findsOneWidget);
        expect(find.text('2022 Ford Explorer ST'), findsOneWidget);

        await tester.tap(find.byKey(const Key('history_entry_$_explorerVin')));
        await tester.pumpAndSettle();

        expect(lookupService.requestedVins, contains(_explorerVin));
        expect(find.text('2022 Ford Explorer'), findsOneWidget);
        expect(find.text('ST'), findsOneWidget);

        await tester.tap(find.text('Scan Next Vehicle'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open_settings_button')));
        await tester.pumpAndSettle();

        final clearHistoryButton = find.byKey(
          const Key('settings_clear_history_button'),
        );
        await tester.ensureVisible(clearHistoryButton);
        await tester.pumpAndSettle();

        expect(find.text('Clear VIN History (1)'), findsOneWidget);
        await tester.tap(clearHistoryButton);
        await tester.pumpAndSettle();

        expect(find.text('Clear VIN Search History?'), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('confirm_clear_history_button')),
        );
        await tester.pumpAndSettle();

        expect(historyService.isEmpty, isTrue);
        expect(
          find.text('Cleared 1 saved VIN from search history.'),
          findsOneWidget,
        );
        expect(find.text('Clear VIN History'), findsOneWidget);

        vinController.dispose();
        historyService.dispose();
        crashReportingService.dispose();
      },
    );
  });
}

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:vinkit_app/models/json_parsers.dart';
import 'package:vinkit_app/models/oil_spec.dart';
import 'package:vinkit_app/models/vehicle_info.dart';
import 'package:vinkit_app/models/vehicle_part.dart';
import 'package:vinkit_app/models/vehicle_service_item.dart';
import 'package:vinkit_app/models/vf_match.dart';
import 'package:vinkit_app/models/vin_lookup_exception.dart';
import 'package:vinkit_app/models/vin_lookup_result.dart';
import 'package:vinkit_app/services/plate_lookup_service.dart';
import 'package:vinkit_app/services/plate_validator.dart';

/// [PlateLookupService] backed by the `plate.stomp.zone` HMAC-authenticated
/// license plate lookup API, adapting its vehicle and fluid component payload
/// into VinKit's unified [VinLookupResult] model.
class StompZonePlateService implements PlateLookupService {
  /// Creates a [StompZonePlateService].
  StompZonePlateService({
    Dio? dio,
    this.baseUrl = defaultBaseUrl,
    this.apiSecret = defaultApiSecret,
    this.validator = const PlateValidator(),
  }) : _ownsDio = dio == null,
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 12),
               receiveTimeout: const Duration(seconds: 18),
               headers: const <String, Object?>{'Accept': 'application/json'},
             ),
           );

  /// Default base URL for the license plate lookup service.
  static const String defaultBaseUrl = 'https://plate.stomp.zone';

  /// Default HMAC signing secret, overridable via `--dart-define=PLATE_API_KEY=...`.
  static const String defaultApiSecret = String.fromEnvironment(
    'PLATE_API_KEY',
    defaultValue:
        '5e24f019aae9f4b44fe02426b319c6973f1830ba752936cacb264b32ffc569b9',
  );

  static final RegExp _viscosityPattern = RegExp(
    r'\b(\d{1,2}W-\d{2})\b',
    caseSensitive: false,
  );
  static final RegExp _milesPattern = RegExp(
    r'(\d[\d,]*)\s*(?:miles?|mi)\b',
    caseSensitive: false,
  );
  static final RegExp _monthsPattern = RegExp(
    r'(\d+)\s*(?:months?|mo)\b',
    caseSensitive: false,
  );
  static final RegExp _firstNumberPattern = RegExp(r'(\d+(?:\.\d+)?)');

  final Dio _dio;
  final bool _ownsDio;

  /// Base API URL without a trailing slash.
  final String baseUrl;

  /// Shared HMAC-SHA256 secret used to sign short-lived Bearer tokens.
  final String apiSecret;

  /// Validator normalizing and validating plate numbers and US state codes.
  final PlateValidator validator;

  /// Generates a short-lived `timestamp.hmac_sha256_hex` Bearer token for
  /// authenticating a request to `plate.stomp.zone`.
  String buildBearerToken({DateTime? now}) {
    final timestamp =
        ((now ?? DateTime.now()).toUtc().millisecondsSinceEpoch ~/ 1000)
            .toString();
    final hmac = Hmac(sha256, utf8.encode(apiSecret));
    final digest = hmac.convert(utf8.encode(timestamp));
    return '$timestamp.${digest.toString()}';
  }

  @override
  Future<VinLookupResult> lookupPlate({
    required String plate,
    required String state,
  }) async {
    final validation = validator.validate(rawPlate: plate, rawState: state);
    if (!validation.isValid) {
      throw VinLookupException(
        kind: VinLookupErrorKind.invalidVin,
        message: validation.errorMessage ?? 'Invalid license plate or state.',
      );
    }

    if (apiSecret.trim().isEmpty) {
      throw const VinLookupException(
        kind: VinLookupErrorKind.serverError,
        message: 'License plate API key is not configured.',
      );
    }

    final cleanBase = baseUrl.replaceFirst(RegExp(r'/+$'), '');
    final token = buildBearerToken();

    try {
      final response = await _dio.get<Object?>(
        '$cleanBase/',
        queryParameters: <String, String>{
          'plate': validation.normalizedPlate,
          'state': validation.normalizedState,
        },
        options: Options(
          responseType: ResponseType.json,
          headers: <String, Object?>{
            'Accept': 'application/json',
            'Authorization': 'Bearer $token',
          },
          validateStatus: (_) => true,
        ),
      );

      final statusCode = response.statusCode ?? 0;
      final payloadMap = _extractJsonMap(response.data);

      if (statusCode >= 200 && statusCode < 300) {
        if (payloadMap == null) {
          throw VinLookupException(
            kind: VinLookupErrorKind.parseError,
            statusCode: statusCode,
            message: 'Received an unexpected response format from plate API.',
          );
        }
        return parsePlateResponse(
          payloadMap,
          plate: validation.normalizedPlate,
          state: validation.normalizedState,
        );
      }

      final serverMessage = payloadMap == null
          ? null
          : _readServerErrorMessage(payloadMap);

      if (statusCode == 400) {
        throw VinLookupException(
          kind: VinLookupErrorKind.invalidVin,
          statusCode: statusCode,
          message:
              serverMessage ??
              'Both license plate and state are required for lookup.',
        );
      }

      if (statusCode == 401 || statusCode == 403) {
        throw VinLookupException(
          kind: VinLookupErrorKind.serverError,
          statusCode: statusCode,
          message:
              'Plate lookup authentication failed. Verify the API key and device clock.',
        );
      }

      if (statusCode == 404) {
        throw VinLookupException(
          kind: VinLookupErrorKind.notFound,
          statusCode: statusCode,
          message:
              serverMessage ??
              'No vehicle matched ${validation.normalizedPlate} in ${UsStates.nameFor(validation.normalizedState)}. Check the characters and state.',
        );
      }

      if (statusCode >= 500) {
        throw VinLookupException(
          kind: VinLookupErrorKind.serverError,
          statusCode: statusCode,
          message:
              serverMessage ??
              'The license plate lookup server is temporarily unavailable. Please try again.',
        );
      }

      throw VinLookupException(
        kind: VinLookupErrorKind.unknown,
        statusCode: statusCode,
        message: serverMessage ?? 'Plate lookup failed (HTTP $statusCode).',
      );
    } on VinLookupException {
      rethrow;
    } on DioException catch (error) {
      throw _mapDioException(error);
    } catch (error) {
      throw VinLookupException(
        kind: VinLookupErrorKind.unknown,
        message: 'Unexpected error while decoding license plate.',
        cause: error,
      );
    }
  }

  /// Adapts a decoded `plate.stomp.zone` JSON payload into a [VinLookupResult].
  VinLookupResult parsePlateResponse(
    Map<String, dynamic> json, {
    required String plate,
    required String state,
  }) {
    final vehicleMap = JsonParsers.readMap(json['vehicle']);
    final rawComponents = JsonParsers.readMapList(json['components']);
    final sortedComponents = List<Map<String, dynamic>>.of(rawComponents)
      ..sort((a, b) {
        final orderA = JsonParsers.readInt(a, 'appOrder') ?? 999;
        final orderB = JsonParsers.readInt(b, 'appOrder') ?? 999;
        return orderA.compareTo(orderB);
      });

    Map<String, dynamic>? engineComponent;
    for (final component in sortedComponents) {
      final name = JsonParsers.readString(component, 'name').toLowerCase();
      if (name == 'engine' || name.startsWith('engine,')) {
        engineComponent = component;
        break;
      }
    }

    final vehicle = _parseVehicleInfo(vehicleMap, engineComponent);
    final oilSpecs = _parseOilSpecs(engineComponent);
    final services = _parseServices(sortedComponents);

    return VinLookupResult(
      vin: '',
      plate: plate.trim().toUpperCase(),
      plateState: state.trim().toUpperCase(),
      vehicle: vehicle,
      partsByCategory: const <String, List<VehiclePart>>{},
      oilSpecs: List<OilSpec>.unmodifiable(oilSpecs),
      services: List<VehicleServiceItem>.unmodifiable(services),
      vfMatches: const <VfMatch>[],
    );
  }

  VehicleInfo _parseVehicleInfo(
    Map<String, dynamic>? vehicleMap,
    Map<String, dynamic>? engineComponent,
  ) {
    if (vehicleMap == null) {
      return VehicleInfo.empty;
    }

    final id = JsonParsers.readInt(vehicleMap, 'id');
    final yearFrom = JsonParsers.readInt(vehicleMap, 'yearFrom');
    final yearTo = JsonParsers.readInt(vehicleMap, 'yearTo');
    final make = JsonParsers.readString(vehicleMap, 'make');
    final model = JsonParsers.readString(vehicleMap, 'model');
    final type = JsonParsers.readString(vehicleMap, 'type');
    final driveType = JsonParsers.readString(vehicleMap, 'driveType');
    final fuelType = JsonParsers.readString(vehicleMap, 'fuleType');
    final engineBuild = JsonParsers.readString(vehicleMap, 'engineBuild');
    final cylinderCC = JsonParsers.readDouble(vehicleMap, 'cylinderCC');
    final counts = JsonParsers.readMap(vehicleMap['counts']);
    final cylinders = counts == null ? null : JsonParsers.readInt(counts, 'cylinders');
    final powers = JsonParsers.readMap(vehicleMap['powers']);
    final hp = powers == null ? null : JsonParsers.readInt(powers, 'hp');
    final engineCode = engineComponent == null
        ? ''
        : JsonParsers.readString(engineComponent, 'code');

    var trim = '';
    if (yearFrom != null && yearTo != null && yearTo != yearFrom) {
      trim = '$yearFrom–$yearTo';
    } else if (type.isNotEmpty) {
      trim = type.replaceFirst(
        RegExp('^${RegExp.escape(model)}\\s*', caseSensitive: false),
        '',
      ).trim();
    }

    final engineParts = <String>[];
    if (cylinderCC != null && cylinderCC > 0) {
      engineParts.add('${(cylinderCC / 1000.0).toStringAsFixed(1)}L');
    }
    if (cylinders != null && cylinders > 0) {
      final layout = engineBuild.isNotEmpty ? '$engineBuild$cylinders' : '$cylinders-cyl';
      engineParts.add(layout);
    }
    if (engineCode.isNotEmpty) {
      engineParts.add('($engineCode)');
    }
    if (hp != null && hp > 0) {
      engineParts.add('$hp hp');
    }
    if (driveType.isNotEmpty) {
      engineParts.add(driveType);
    }
    if (fuelType.isNotEmpty) {
      engineParts.add(fuelType);
    }

    return VehicleInfo(
      id: id,
      year: yearFrom ?? yearTo,
      make: make,
      model: model,
      trim: trim,
      engine: engineParts.isNotEmpty ? engineParts.join(' • ') : type,
    );
  }

  List<OilSpec> _parseOilSpecs(Map<String, dynamic>? engineComponent) {
    if (engineComponent == null) {
      return const <OilSpec>[];
    }

    final primaryCapacityQt = _extractPrimaryQuarts(
      JsonParsers.readMapList(engineComponent['vehicleComponentVolumes']),
    );
    final products = <Map<String, dynamic>>[];
    final recommended = JsonParsers.readMap(engineComponent['recommendedProduct']);
    if (recommended != null) {
      products.add(recommended);
    }
    products.addAll(JsonParsers.readMapList(engineComponent['alternateProducts']));

    final specs = <OilSpec>[];
    final seenNames = <String>{};

    for (final product in products) {
      final name = JsonParsers.readString(product, 'name');
      if (name.isEmpty || !seenNames.add(name.toLowerCase())) {
        continue;
      }
      final viscosity = _extractViscosity(name);
      final oilType = _inferOilType(
        name,
        JsonParsers.readString(product, 'description'),
      );
      final intervalSummary = _formatIntervals(
        JsonParsers.readMapList(product['serviceIntervals']),
      );
      final temperature = JsonParsers.readString(product, 'temperature');
      final noteParts = <String>[
        if (intervalSummary.isNotEmpty) intervalSummary,
        if (temperature.isNotEmpty) temperature,
      ];

      specs.add(
        OilSpec(
          origin: name,
          viscosity: viscosity,
          oilType: oilType,
          capacityQt: primaryCapacityQt,
          specNotes: noteParts.join(' • '),
          source: 'Plate Lookup',
          verified: true,
        ),
      );
    }

    return specs;
  }

  List<VehicleServiceItem> _parseServices(
    List<Map<String, dynamic>> components,
  ) {
    final items = <VehicleServiceItem>[];

    for (final component in components) {
      final rawName = JsonParsers.readString(component, 'name');
      final code = JsonParsers.readString(component, 'code');
      if (rawName.isEmpty) {
        continue;
      }
      final heading = code.isNotEmpty ? '$rawName ($code)' : rawName;

      final volumes = JsonParsers.readMapList(
        component['vehicleComponentVolumes'],
      );
      final volumeStrings = <String>[];
      for (final volume in volumes) {
        final volName = JsonParsers.readString(volume, 'name');
        final volVal = JsonParsers.readString(volume, 'value');
        final volUnit = JsonParsers.readString(volume, 'unit');
        final volCond = JsonParsers.readString(volume, 'condition');

        final label = <String>[
          if (volName.isNotEmpty) volName,
          if (volCond.isNotEmpty) volCond,
        ].join(' — ');
        final measurement = <String>[
          if (volVal.isNotEmpty) volVal,
          if (volUnit.isNotEmpty) volUnit,
        ].join(' ');

        if (label.isNotEmpty && measurement.isNotEmpty) {
          volumeStrings.add('$label: $measurement');
        } else if (measurement.isNotEmpty) {
          volumeStrings.add(measurement);
        } else if (label.isNotEmpty) {
          volumeStrings.add(label);
        }
      }

      final recommended = JsonParsers.readMap(component['recommendedProduct']);
      final recommendedName = recommended == null
          ? ''
          : JsonParsers.readString(recommended, 'name');
      final alternates = JsonParsers.readMapList(component['alternateProducts'])
          .map((alt) => JsonParsers.readString(alt, 'name'))
          .where((name) => name.isNotEmpty)
          .toList(growable: false);

      final intervals = recommended == null
          ? const <Map<String, dynamic>>[]
          : JsonParsers.readMapList(recommended['serviceIntervals']);
      final (intervalMi, intervalMo) = _extractIntervalNumbers(intervals);

      final noteSegments = <String>[
        if (volumeStrings.isNotEmpty) volumeStrings.join(' • '),
        if (recommendedName.isNotEmpty) 'Recommended: $recommendedName',
        if (alternates.isNotEmpty) 'Alternates: ${alternates.join(', ')}',
      ];

      if (noteSegments.isEmpty && intervalMi == null && intervalMo == null) {
        continue;
      }

      items.add(
        VehicleServiceItem(
          service: heading,
          intervalMi: intervalMi,
          intervalMo: intervalMo,
          origin: recommendedName.isNotEmpty ? recommendedName : 'OEM Spec',
          notes: noteSegments.join(' | '),
          source: 'Plate Lookup',
          verified: true,
        ),
      );
    }

    return items;
  }

  double? _extractPrimaryQuarts(List<Map<String, dynamic>> volumes) {
    for (final volume in volumes) {
      final name = JsonParsers.readString(volume, 'name').toLowerCase();
      final unit = JsonParsers.readString(volume, 'unit').toLowerCase();
      if (name.contains('filter')) {
        continue;
      }
      if (unit.contains('quart') || unit.contains('qt')) {
        final rawValue = JsonParsers.readString(volume, 'value');
        final match = _firstNumberPattern.firstMatch(rawValue);
        if (match != null) {
          return double.tryParse(match.group(1)!);
        }
      }
    }
    return null;
  }

  String _extractViscosity(String productName) {
    final match = _viscosityPattern.firstMatch(productName);
    return match == null ? '' : match.group(1)!.toUpperCase();
  }

  String _inferOilType(String name, String description) {
    final combined = '$name $description'.toLowerCase();
    if (combined.contains('high mileage') || combined.contains('maxlife')) {
      return 'maxlife';
    }
    if (combined.contains('blend')) {
      return 'synthetic_blend';
    }
    if (combined.contains('synthetic') || combined.contains('edge')) {
      return 'synthetic';
    }
    if (combined.contains('conventional')) {
      return 'conventional';
    }
    return 'synthetic';
  }

  String _formatIntervals(List<Map<String, dynamic>> intervals) {
    final parts = <String>[];
    for (final interval in intervals) {
      final type = JsonParsers.readString(interval, 'type');
      final name = JsonParsers.readString(interval, 'name');
      final combined = <String>[
        if (type.isNotEmpty) type,
        if (name.isNotEmpty) name,
      ].join(': ');
      if (combined.isNotEmpty) {
        parts.add(combined);
      }
    }
    return parts.join(' | ');
  }

  (int?, int?) _extractIntervalNumbers(List<Map<String, dynamic>> intervals) {
    int? miles;
    int? months;
    for (final interval in intervals) {
      final text = JsonParsers.readString(interval, 'name');
      if (miles == null) {
        final miMatch = _milesPattern.firstMatch(text);
        if (miMatch != null) {
          miles = int.tryParse(miMatch.group(1)!.replaceAll(',', ''));
        }
      }
      if (months == null) {
        final moMatch = _monthsPattern.firstMatch(text);
        if (moMatch != null) {
          months = int.tryParse(moMatch.group(1)!);
        }
      }
    }
    return (miles, months);
  }

  Map<String, dynamic>? _extractJsonMap(Object? raw) {
    if (raw is Map) {
      return JsonParsers.readMap(raw);
    }
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        return JsonParsers.readMap(decoded);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  String? _readServerErrorMessage(Map<String, dynamic> payload) {
    final error = JsonParsers.readString(payload, 'error');
    final details = JsonParsers.readString(payload, 'details');
    if (error.isNotEmpty && details.isNotEmpty) {
      return '$error — $details';
    }
    if (error.isNotEmpty) {
      return error;
    }
    final detail = JsonParsers.readString(payload, 'detail');
    if (detail.isNotEmpty) {
      return detail;
    }
    final message = JsonParsers.readString(payload, 'message');
    return message.isNotEmpty ? message : null;
  }

  VinLookupException _mapDioException(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return VinLookupException(
          kind: VinLookupErrorKind.timeout,
          message:
              'Plate lookup timed out. Check your connection and try again.',
          cause: error,
        );
      case DioExceptionType.connectionError:
      case DioExceptionType.badCertificate:
        return VinLookupException(
          kind: VinLookupErrorKind.network,
          message:
              'Unable to reach plate.stomp.zone. Verify your internet connection and retry.',
          cause: error,
        );
      case DioExceptionType.badResponse:
        final statusCode = error.response?.statusCode;
        return VinLookupException(
          kind: VinLookupErrorKind.serverError,
          statusCode: statusCode,
          message: statusCode != null
              ? 'Plate lookup server error (HTTP $statusCode).'
              : 'Plate lookup server error.',
          cause: error,
        );
      case DioExceptionType.cancel:
      case DioExceptionType.unknown:
        return VinLookupException(
          kind: VinLookupErrorKind.network,
          message: 'Network error while contacting plate.stomp.zone.',
          cause: error,
        );
    }
  }

  @override
  void dispose() {
    if (_ownsDio) {
      _dio.close();
    }
  }
}

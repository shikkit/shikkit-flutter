@TestOn('vm')
/// Client factories for the spec 013 phase 5 parity suite
/// (FR-017, research.md D11).
///
/// Each scenario is written once against [ClientFactory] and run for every
/// entry of [clientFactories]. A loop over the map inside the scenario test
/// is how `dart test` runs both transports.
library;

import 'package:shikkit_dio/shikkit_dio.dart';
import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:test/test.dart';

/// Builds a fresh client. Callers own [http.Client.close].
typedef ClientFactory = http.BaseClient Function();

/// The two transports every parity scenario runs.
final Map<String, ClientFactory> clientFactories = {
  'IOClient': IOClient.new,
  'ShikKitDioClient': () => ShikKitDioClient(Dio()),
};

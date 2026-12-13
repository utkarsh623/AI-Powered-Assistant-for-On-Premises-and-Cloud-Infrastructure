import 'package:dio/dio.dart';

/// No-op on IO platforms (Android, Desktop, VM tests): default Dio IO adapter
/// already streams `ResponseType.stream` incrementally.
void configurePlatformDioAdapter(Dio dio) {
  // Uses default IOHttpClientAdapter.
}

import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fetch_client/fetch_client.dart';
import 'package:http/http.dart' as http;

/// Dio [HttpClientAdapter] backed by browser `fetch` via `fetch_client`.
/// Enables true incremental `ReadableStream` reading for SSE responses on Web,
/// unlike Dio's default `XMLHttpRequest` adapter which buffers until `onLoad`.
class WebFetchHttpClientAdapter implements HttpClientAdapter {
  WebFetchHttpClientAdapter()
    : _client = FetchClient(
        mode: RequestMode.cors,
        credentials: RequestCredentials.omit,
        cache: RequestCache.noStore,
      );

  final FetchClient _client;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final streamedReq = http.StreamedRequest(options.method, options.uri)
      ..followRedirects = options.followRedirects;

    options.headers.forEach((key, value) {
      if (key.toLowerCase() == 'content-length' || value == null) {
        return;
      }
      if (value is Iterable) {
        streamedReq.headers[key] = value.join(', ');
      } else {
        streamedReq.headers[key] = value.toString();
      }
    });

    if (requestStream != null) {
      unawaited(
        requestStream
            .forEach(streamedReq.sink.add)
            .whenComplete(() => streamedReq.sink.close()),
      );
    } else {
      unawaited(streamedReq.sink.close());
    }

    final fetchReq = FetchRequest<http.StreamedRequest>(
      streamedReq,
      abortTrigger: cancelFuture,
    );

    final response = await _client.send(fetchReq);
    final headers = <String, List<String>>{};
    response.headers.forEach((key, value) {
      headers[key] = <String>[value];
    });

    return ResponseBody(
      response.stream.map(Uint8List.fromList),
      response.statusCode,
      headers: headers,
      statusMessage: response.reasonPhrase,
      isRedirect: response.redirected,
    );
  }

  @override
  void close({bool force = false}) {
    _client.close();
  }
}

void configurePlatformDioAdapter(Dio dio) {
  dio.httpClientAdapter = WebFetchHttpClientAdapter();
}

import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:food_run/network/api_exception.dart';

class HttpClient {
  HttpClient._privateConstructor();

  static final HttpClient _instance = HttpClient._privateConstructor();

  factory HttpClient() => _instance;

  static const _timeout = Duration(seconds: 30);

  // ── Public API ────────────────────────────────────────────────────────────

  Future<dynamic> getRequest({required String url, String? token}) {
    return _execute(url, () => http.get(Uri.parse(url), headers: _headers(token)));
  }

  Future<dynamic> postRequest(
    String url,
    Map<String, dynamic> body, {
    String? token,
    bool throwClientErrorText = false,
    bool throwServerErrorText = false,
  }) {
    return _execute(
      url,
      () => http.post(Uri.parse(url), headers: _headers(token), body: jsonEncode(body)),
      throwClientErrorText: throwClientErrorText,
      throwServerErrorText: throwServerErrorText,
    );
  }

  Future<dynamic> patchRequest({
    required String url,
    String? token,
    Map<String, dynamic>? body,
  }) {
    return _execute(
      url,
      () => http.patch(Uri.parse(url), headers: _headers(token), body: jsonEncode(body)),
    );
  }

  Future<dynamic> deleteRequest(
    String url,
    Map<String, dynamic> body, {
    String? token,
  }) {
    return _execute(
      url,
      () => http.delete(Uri.parse(url), headers: _headers(token), body: jsonEncode(body)),
    );
  }

  // ── Internals ─────────────────────────────────────────────────────────────

  Map<String, String> _headers([String? token]) => {
        'Content-Type': 'application/json',
        if (token != null && token.isNotEmpty) 'Authorization': 'Token $token',
      };

  Future<dynamic> _execute(
    String url,
    Future<http.Response> Function() request, {
    bool throwClientErrorText = false,
    bool throwServerErrorText = false,
  }) async {
    log(url);
    try {
      final response = await request().timeout(_timeout);
      return _handleResponse(
        response,
        throwClientErrorText: throwClientErrorText,
        throwServerErrorText: throwServerErrorText,
      );
    } on SocketException {
      throw ConnectionException();
    } on TimeoutException {
      throw ConnectionException();
    } on HandshakeException {
      throw ConnectionException();
    }
  }

  dynamic _handleResponse(
    http.Response response, {
    bool throwClientErrorText = false,
    bool throwServerErrorText = false,
  }) {
    final statusCode = response.statusCode;
    final bytes = response.bodyBytes;

    if (statusCode >= 200 && statusCode < 300) {
      if (bytes.isEmpty) return '';
      return jsonDecode(utf8.decode(bytes));
    }

    final bodyStr = utf8.decode(bytes);
    log('HTTP $statusCode: $bodyStr');

    if (statusCode >= 400 && statusCode < 500) {
      throw ClientErrorException(
        error: throwClientErrorText ? _tryDecodeJson(bodyStr) : null,
      );
    }

    if (statusCode >= 500 && statusCode < 600) {
      throw ServerErrorException(
        error: throwServerErrorText ? _tryDecodeJson(bodyStr) : null,
      );
    }

    throw UnknownException();
  }

  // Returns null instead of throwing when the body is not valid JSON.
  dynamic _tryDecodeJson(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }
}

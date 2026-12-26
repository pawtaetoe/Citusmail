// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';

import 'address_policy.dart';

/// Why a request did not complete.
enum WebProblem {
  /// The address is not one this client will use (not https, a port
  /// other than 443, a user name in it, an IP address, too long...).
  unsafeUrl,

  /// The name points into a private network.
  privateAddress,

  /// The name doesn't exist.
  notFound,

  /// The server could not be reached.
  unreachable,

  /// The TLS connection failed (certificate not valid for the name...).
  insecure,

  /// The server took too long.
  timeout,

  /// The server's answer was not valid HTTP.
  badResponse,

  /// The server answered, but not with the thing asked for (404...).
  notAvailable,

  /// The answer was larger than allowed.
  tooLarge,
}

final class WebException implements Exception {
  const WebException(this.problem, this.message);

  final WebProblem problem;
  final String message;

  @override
  String toString() => 'WebException(${problem.name}): $message';
}

/// The status and headers of an answer, and its body when one was asked
/// for.
final class WebResponse {
  const WebResponse(this.statusCode, this.headers, {this.body});

  final int statusCode;

  /// Lower-case name -> values.
  final Map<String, List<String>> headers;

  /// Only read for a successful GET.
  final Uint8List? body;

  bool get ok => statusCode >= 200 && statusCode < 300;
}

/// A downloaded file.
final class WebDownload {
  const WebDownload(this.url, this.contentType, this.bytes);

  /// Where it finally came from (after redirects).
  final Uri url;

  /// The `Content-Type` the server claimed (lower case, no parameters).
  final String? contentType;
  final Uint8List bytes;
}

/// What one request sends, and how much of the answer it reads.
final class _Request {
  const _Request(
    this.method,
    this.url, {
    this.body = const [],
    this.contentType,
    this.maxBody,
    this.bodyForAnyStatus = false,
    this.extraHeader,
  });

  final String method;
  final Uri url;
  final List<int> body;
  final String? contentType;

  /// Null: the answer's body is not read.
  final int? maxBody;
  final bool bodyForAnyStatus;
  final String? extraHeader;
}

/// Limits for one request.
final class WebLimits {
  const WebLimits({
    this.timeout = const Duration(seconds: 20),
    this.maxUrlLength = 4096,
    this.maxHeaderLine = 8 * 1024,
    this.maxHeaders = 100,
  });

  /// For the whole request: lookup, connection, sending and the answer.
  final Duration timeout;
  final int maxUrlLength;
  final int maxHeaderLine;
  final int maxHeaders;
}

/// Looks up a host name's addresses.
typedef HostResolver = Future<List<InternetAddress>> Function(String host);

/// Opens a TLS connection to [address], checking the certificate for
/// [host].
typedef WebConnector = Future<MailSocket> Function(
  String host,
  InternetAddress address,
  int port,
  Duration timeout,
);

/// A deliberately small HTTPS client for addresses found in mail.
///
/// What it sends is fixed: the method, the path, `Host`, a generic
/// `User-Agent`, and the body. Never cookies, `Referer`, language or
/// encoding preferences, or anything else that could identify the user
/// beyond what the address itself contains. Redirects are not followed;
/// the caller sees the 3xx status. Only port 443 on public addresses.
final class WebClient {
  WebClient({
    HostResolver? resolver,
    WebConnector? connector,
    this.policy = const PublicAddressPolicy(),
    this.limits = const WebLimits(),
  }) : _resolve = resolver ?? _systemLookup,
       _connect = connector ?? _tlsConnect;

  /// The same for every user and request, so it identifies no one.
  static const userAgent = 'Mozilla/5.0';

  final AddressPolicy policy;
  final WebLimits limits;
  final HostResolver _resolve;
  final WebConnector _connect;

  /// Redirect statuses [get] follows.
  static const _redirects = {301, 302, 303, 307, 308};

  /// Downloads [url]: at most [maxBytes], following at most
  /// [maxRedirects] redirects. Every address on the way is checked like
  /// the first, and also by [allow] when given (for example to refuse
  /// trackers). Throws [WebException].
  Future<WebDownload> get(
    Uri url, {
    required int maxBytes,
    int maxRedirects = 3,
    bool Function(Uri url)? allow,
  }) async {
    var current = url;
    for (var hop = 0; ; hop++) {
      if (allow != null && !allow(current)) {
        throw const WebException(WebProblem.unsafeUrl, 'address not allowed');
      }
      final response = await _request(
        _Request('GET', current, maxBody: maxBytes),
      );
      if (_redirects.contains(response.statusCode)) {
        final location = response.headers['location']?.firstOrNull;
        if (location == null || hop >= maxRedirects) {
          throw const WebException(
            WebProblem.badResponse,
            'too many or broken redirects',
          );
        }
        final next = Uri.tryParse(location);
        if (next == null) {
          throw const WebException(WebProblem.badResponse, 'broken redirect');
        }
        current = current.resolveUri(next);
        continue;
      }
      if (response.statusCode != 200 || response.body == null) {
        throw WebException(
          WebProblem.notAvailable,
          '${current.host} answered ${response.statusCode}',
        );
      }
      final type = response.headers['content-type']?.firstOrNull
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      return WebDownload(current, type, response.body!);
    }
  }

  /// POSTs [body] to [url] and returns the answer's status and headers.
  /// Throws [WebException].
  ///
  /// With [maxAnswer], the answer's body is read too (up to that size,
  /// for any status but redirects and empty answers), for services that
  /// reply with data, such as an OAuth token endpoint.
  Future<WebResponse> post(
    Uri url, {
    required List<int> body,
    required String contentType,
    int? maxAnswer,
  }) => _request(
    _Request(
      'POST',
      url,
      body: body,
      contentType: contentType,
      maxBody: maxAnswer,
      bodyForAnyStatus: true,
    ),
  );

  /// GETs [url] from a service the user set up with their own key
  /// (VirusTotal), sending [apiKeyHeader] with [apiKey]; no redirects are
  /// followed. The answer's body is read for any status (up to
  /// [maxAnswer]), as such services explain refusals in it. Throws
  /// [WebException], or [ArgumentError] for a header that is not a plain
  /// API key header.
  Future<WebResponse> getApi(
    Uri url, {
    required String apiKeyHeader,
    required String apiKey,
    required int maxAnswer,
  }) {
    final name = apiKeyHeader.toLowerCase();
    if (!RegExp(r'^x-[a-z0-9-]{1,60}$').hasMatch(name)) {
      throw ArgumentError.value(
        apiKeyHeader,
        'apiKeyHeader',
        'not an X- header',
      );
    }
    if (!RegExp(r'^[\x21-\x7E]{1,512}$').hasMatch(apiKey)) {
      throw ArgumentError('the API key is not usable');
    }
    return _request(
      _Request(
        'GET',
        url,
        maxBody: maxAnswer,
        bodyForAnyStatus: true,
        extraHeader: '$apiKeyHeader: $apiKey',
      ),
    );
  }

  Future<WebResponse> _request(_Request request) async {
    final target = _check(request.url);
    try {
      return await _exchange(request, target).timeout(limits.timeout);
    } on TimeoutException {
      throw WebException(WebProblem.timeout, '${target.host} took too long');
    } on MailTlsException catch (e) {
      throw WebException(WebProblem.insecure, e.message);
    } on MailTimeoutException catch (e) {
      throw WebException(WebProblem.timeout, e.message);
    } on MailProtocolException catch (e) {
      throw WebException(WebProblem.badResponse, e.message);
    } on MailException catch (e) {
      throw WebException(WebProblem.unreachable, e.message);
    }
  }

  Future<WebResponse> _exchange(_Request request, Uri target) async {
    final maxBody = request.maxBody;
    final List<InternetAddress> addresses;
    try {
      addresses = await _resolve(target.host);
    } on SocketException {
      throw WebException(WebProblem.notFound, '${target.host} not found');
    }
    if (addresses.isEmpty) {
      throw WebException(WebProblem.notFound, '${target.host} not found');
    }
    // Every address must be public: a name that also points into the
    // local network is refused rather than raced.
    if (!addresses.every(policy.allows)) {
      throw WebException(
        WebProblem.privateAddress,
        '${target.host} points into a private network',
      );
    }
    final socket = await _connect(
      target.host,
      addresses.first,
      443,
      limits.timeout,
    );
    try {
      await socket.write(_requestBytes(request, target));
      final response = await _readResponse(socket);
      final status = response.statusCode;
      final wanted =
          maxBody != null &&
          (status == 200 ||
              (request.bodyForAnyStatus &&
                  status >= 200 &&
                  status != 204 &&
                  status != 304 &&
                  !_redirects.contains(status)));
      if (!wanted) return response;
      return WebResponse(
        response.statusCode,
        response.headers,
        body: await _readBody(socket, response.headers, maxBody),
      );
    } finally {
      await socket.close();
    }
  }

  List<int> _requestBytes(_Request request, Uri target) {
    final _Request(:method, :body, :contentType, :extraHeader) = request;
    final path = target.path.isEmpty ? '/' : target.path;
    final requestTarget = target.hasQuery ? '$path?${target.query}' : path;
    final head = StringBuffer()
      ..write('$method $requestTarget HTTP/1.1\r\n')
      ..write('Host: ${target.host}\r\n')
      ..write('User-Agent: $userAgent\r\n')
      ..write('Accept: */*\r\n');
    if (extraHeader != null) head.write('$extraHeader\r\n');
    if (contentType != null) head.write('Content-Type: $contentType\r\n');
    if (method == 'POST' || body.isNotEmpty) {
      head.write('Content-Length: ${body.length}\r\n');
    }
    head.write('Connection: close\r\n\r\n');
    return [...ascii.encode(head.toString()), ...body];
  }

  Future<WebResponse> _readResponse(MailSocket socket) async {
    final status = latin1.decode(
      await socket.readLine(timeout: limits.timeout),
    );
    final match = RegExp(r'^HTTP/1\.[01] (\d{3})(?: .*)?$').firstMatch(status);
    if (match == null) {
      throw const WebException(WebProblem.badResponse, 'not an HTTP answer');
    }
    final headers = <String, List<String>>{};
    for (var count = 0; ; count++) {
      if (count > limits.maxHeaders) {
        throw const WebException(WebProblem.badResponse, 'too many headers');
      }
      final line = latin1.decode(
        await socket.readLine(timeout: limits.timeout),
      );
      if (line.isEmpty) break;
      final colon = line.indexOf(':');
      if (colon <= 0) {
        throw const WebException(WebProblem.badResponse, 'malformed header');
      }
      headers
          .putIfAbsent(line.substring(0, colon).trim().toLowerCase(), () => [])
          .add(line.substring(colon + 1).trim());
    }
    return WebResponse(int.parse(match.group(1)!), headers);
  }

  /// The body after the headers: by `Content-Length`, or in chunks. A body
  /// that ends only when the connection closes, or that is compressed, is
  /// refused.
  Future<Uint8List> _readBody(
    MailSocket socket,
    Map<String, List<String>> headers,
    int maxBytes,
  ) async {
    final encoding = headers['content-encoding']?.firstOrNull?.toLowerCase();
    if (encoding != null && encoding != 'identity') {
      throw const WebException(WebProblem.badResponse, 'compressed answer');
    }
    final transfer = headers['transfer-encoding']?.join(',').toLowerCase();
    if (transfer != null && transfer.contains('chunked')) {
      final out = BytesBuilder(copy: false);
      while (true) {
        final line = latin1.decode(
          await socket.readLine(timeout: limits.timeout),
        );
        final size = int.tryParse(line.split(';').first.trim(), radix: 16);
        if (size == null || size < 0) {
          throw const WebException(WebProblem.badResponse, 'broken chunk');
        }
        if (size == 0) break; // trailers follow; not needed
        if (out.length + size > maxBytes) {
          throw const WebException(WebProblem.tooLarge, 'too large');
        }
        out.add(await socket.readBytes(size, timeout: limits.timeout));
        await socket.readLine(timeout: limits.timeout); // CRLF after chunk
      }
      return out.takeBytes();
    }
    final length = int.tryParse(
      headers['content-length']?.firstOrNull?.trim() ?? '',
    );
    if (length == null || length < 0) {
      throw const WebException(WebProblem.badResponse, 'no length');
    }
    if (length > maxBytes) {
      throw const WebException(WebProblem.tooLarge, 'too large');
    }
    return socket.readBytes(length, timeout: limits.timeout);
  }

  /// [url] if this client will request it; throws [WebException] otherwise.
  Uri _check(Uri url) {
    String? reason;
    final text = url.toString();
    if (text.length > limits.maxUrlLength) {
      reason = 'the address is too long';
    } else if (url.scheme != 'https') {
      reason = 'only https addresses are used';
    } else if (url.userInfo.isNotEmpty) {
      reason = 'the address contains a user name';
    } else if (url.hasPort && url.port != 443) {
      reason = 'only the standard https port is used';
    } else if (!RegExp(
      r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$',
    ).hasMatch(url.host)) {
      // Also refuses IP addresses (no letters in the last label) and
      // non-ASCII names, which Uri keeps percent-encoded.
      reason = 'not a usable host name';
    } else if (!RegExp(r'[a-z]').hasMatch(url.host.split('.').last)) {
      reason = 'IP addresses are not used';
    } else if (!RegExp(r'^[\x21-\x7E]*$').hasMatch('${url.path}${url.query}')) {
      reason = 'the address contains invalid characters';
    }
    if (reason != null) throw WebException(WebProblem.unsafeUrl, reason);
    return url;
  }

  static Future<List<InternetAddress>> _systemLookup(String host) =>
      InternetAddress.lookup(host);

  static Future<MailSocket> _tlsConnect(
    String host,
    InternetAddress address,
    int port,
    Duration timeout,
  ) => MailSocket.connect(
    // Connects to the checked address; the certificate is checked for
    // the name, so a DNS answer can't redirect the connection unnoticed.
    ServerEndpoint(
      host,
      port,
      ConnectionSecurity.implicitTls,
      connectAddress: address.address,
    ),
    timeout: timeout,
    limits: const MailSocketLimits(
      maxLineLength: 8 * 1024,
      maxBufferedBytes: 256 * 1024,
    ),
  );
}

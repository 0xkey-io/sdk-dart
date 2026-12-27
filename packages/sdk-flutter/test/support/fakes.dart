import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:zeroxkey_sdk_flutter/zeroxkey_sdk_flutter.dart';

const appNamespace = 'flutter_secure_storage_service';

/// Secure storage of a device, one map per namespace as in the Keychain. On
/// platforms without namespaces every entry is in [app].
class FakeSecureStorage extends FlutterSecureStoragePlatform {
  final namespaces = <String, Map<String, String>>{};

  Map<String, String> get app => namespaces.putIfAbsent(appNamespace, () => {});

  Iterable<MapEntry<String, String>> get all =>
      namespaces.values.expand((m) => m.entries);

  /// Whether a private key is stored for [publicKey], under any name.
  bool holdsKey(String publicKey) => all.any((e) => e.key.endsWith(publicKey));

  Map<String, String> _of(Map<String, String> options) =>
      namespaces.putIfAbsent(options['accountName'] ?? appNamespace, () => {});

  @override
  Future<bool> containsKey(
          {required String key, required Map<String, String> options}) async =>
      _of(options).containsKey(key);

  @override
  Future<void> delete(
          {required String key, required Map<String, String> options}) async =>
      _of(options).remove(key);

  @override
  Future<void> deleteAll({required Map<String, String> options}) async =>
      _of(options).clear();

  @override
  Future<String?> read(
          {required String key, required Map<String, String> options}) async =>
      _of(options)[key];

  @override
  Future<Map<String, String>> readAll(
          {required Map<String, String> options}) async =>
      Map.of(_of(options));

  @override
  Future<void> write(
          {required String key,
          required String value,
          required Map<String, String> options}) async =>
      _of(options)[key] = value;
}

String jwt(Map<String, dynamic> claims) {
  String part(Object json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return [
    part({'alg': 'ES256', 'typ': 'JWT'}),
    part(claims),
    'c2ln'
  ].join('.');
}

const parentOrganizationId = '00000000-0000-4000-8000-000000000001';
const organizationId = '00000000-0000-4000-8000-000000000002';
const userId = '00000000-0000-4000-8000-000000000003';

String sessionJwt(String publicKey, {Duration ttl = const Duration(hours: 1)}) {
  final now = DateTime.now();
  return jwt({
    'exp': now.add(ttl).millisecondsSinceEpoch ~/ 1000,
    'iat': now.millisecondsSinceEpoch ~/ 1000,
    'public_key': publicKey,
    'session_type': 'SESSION_TYPE_READ_WRITE',
    'user_id': userId,
    'organization_id': organizationId,
  });
}

class Request {
  final String path;
  final String raw;
  final HttpHeaders headers;
  Request(this.path, this.raw, this.headers);
  Map<String, dynamic> get body => jsonDecode(raw) as Map<String, dynamic>;
}

/// The Auth Proxy and API routes that email sign-up and login use.
class FakeService {
  final HttpServer _server;
  final String targetBundle;
  final requests = <Request>[];

  /// Paths answered with an error.
  final failing = <String>{};
  bool accountExists = true;
  Duration sessionTtl = const Duration(hours: 1);
  late String _tokenKey;

  FakeService._(this._server, this.targetBundle);

  String get url => 'http://127.0.0.1:${_server.port}';
  Future<void> close() => _server.close(force: true);
  Request last(String path) => requests.lastWhere((r) => r.path == path);
  List<String> get paths => [for (final r in requests) r.path];

  /// The key the next verification token is bound to. A real service reads it
  /// from the encrypted code.
  set tokenKey(String publicKey) => _tokenKey = publicKey;

  static Future<FakeService> start(String targetBundle) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final service = FakeService._(server, targetBundle);
    server.listen((request) async {
      final raw = await utf8.decodeStream(request);
      final path = request.uri.path;
      service.requests.add(Request(path, raw, request.headers));
      final json =
          service.failing.contains(path) ? null : service._answer(path);
      request.response
        ..statusCode = json == null ? 400 : 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(json ?? {'code': 3, 'message': 'refused'}));
      await request.response.close();
    });
    return service;
  }

  Map<String, dynamic>? _answer(String path) => switch (path) {
        '/v1/otp_init_v2' => {
            'otpId': 'otp-1',
            'otpEncryptionTargetBundle': targetBundle,
          },
        '/v1/otp_verify_v2' => {
            'verificationToken': jwt({
              'contact': 'user@example.com',
              'exp': 4102444800,
              'id': 'token-1',
              'public_key': _tokenKey,
              'verification_type': 'OTP_TYPE_EMAIL',
              'organization_id': parentOrganizationId,
            }),
          },
        '/v1/account' => {if (accountExists) 'organizationId': organizationId},
        '/v1/signup_v2' => {
            'organizationId': organizationId,
            'userId': userId,
          },
        '/v1/otp_login_v2' => {
            'session': sessionJwt(_tokenKey, ttl: sessionTtl)
          },
        '/public/v1/query/get_user' => {'user': _user},
        '/public/v1/query/list_wallets' => {'wallets': <Object>[]},
        '/public/v1/query/list_wallet_accounts' => {'accounts': <Object>[]},
        '/public/v1/submit/create_mfa_policy' => {
            'activity': _activity('ACTIVITY_TYPE_CREATE_MFA_POLICY', {
              'createMfaPolicyResult': {'mfaPolicyId': 'mfa-1'},
            }),
          },
        _ => null,
      };

  static const _time = {'seconds': '1', 'nanos': '0'};
  static const _user = {
    'userId': userId,
    'userName': 'user',
    'authenticators': <Object>[],
    'apiKeys': <Object>[],
    'userTags': <Object>[],
    'oauthProviders': <Object>[],
    'mfaPolicies': <Object>[],
    'createdAt': _time,
    'updatedAt': _time,
  };

  static Map<String, dynamic> _activity(String type, Object result) => {
        'id': 'activity-1',
        'organizationId': organizationId,
        'status': 'ACTIVITY_STATUS_COMPLETED',
        'type': type,
        'intent': <String, Object>{},
        'result': result,
        'votes': <Object>[],
        'fingerprint': 'f',
        'canApprove': false,
        'canReject': false,
        'timestampMs': '1',
        'createdAt': _time,
        'updatedAt': _time,
      };
}

({String bundle, String signerPublicKey}) targetBundle() {
  final json = jsonDecode(
      File('../../testdata/otp-encryption-target-bundle.json')
          .readAsStringSync()) as Map<String, dynamic>;
  return (
    bundle: json['bundle'] as String,
    signerPublicKey: json['signerPublicKey'] as String,
  );
}

/// Opens an empty session store in a temporary directory.
Future<void> openSessions() async {
  final dir = Directory.systemTemp.createTempSync('sessions');
  Hive.init(dir.path);
  await Hive.openBox('zeroxkey_sessions');
  addTearDown(() async {
    await Hive.close();
    dir.deleteSync(recursive: true);
  });
}

ZeroXKeyProvider provider(FakeService service) => ZeroXKeyProvider(
      config: ZeroXKeyConfig(
        organizationId: parentOrganizationId,
        apiBaseUrl: service.url,
        authProxyBaseUrl: service.url,
        authProxyConfigId: 'config-test',
        signerPublicKeyOverride: targetBundle().signerPublicKey,
        authConfig: const AuthConfig(autoFetchWalletKitConfig: false),
      ),
    );

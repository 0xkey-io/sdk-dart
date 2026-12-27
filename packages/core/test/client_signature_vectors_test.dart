import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:zeroxkey_core/zeroxkey_core.dart';
import 'package:zeroxkey_http/zeroxkey_http.dart';

/// The messages in the fixture are the output of the JavaScript SDK. The
/// service compares the signed fields with the request, so a message built
/// under another key is refused.
void main() {
  final fixture = jsonDecode(
    File('../../testdata/client-signature-messages.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final token = fixture['verificationToken'] as String;
  const codec = ClientSignatureCodec();

  List<T> list<T>(
    Map<String, dynamic> params,
    String key,
    T Function(Map<String, dynamic>) fromJson,
  ) =>
      [
        for (final e in params[key] as List? ?? const [])
          fromJson(e as Map<String, dynamic>),
      ];

  for (final c in (fixture['signup'] as List).cast<Map<String, dynamic>>()) {
    test('signup message equals the JavaScript SDK: ${c['name']}', () {
      final params = c['params'] as Map<String, dynamic>;
      final payload = codec.forSignup(
        verificationToken: token,
        email: params['userEmail'] as String?,
        phoneNumber: params['userPhoneNumber'] as String?,
        apiKeys: list(params, 'apiKeys', v1ApiKeyParamsV2.fromJson),
        authenticators:
            list(params, 'authenticators', v1AuthenticatorParamsV2.fromJson),
        oauthProviders:
            list(params, 'oauthProviders', v1OauthProviderParamsV2.fromJson),
      );
      expect(payload.message, c['message']);
      expect(payload.clientSignaturePublicKey, fixture['publicKey']);
    });
  }

  test('login message equals the JavaScript SDK', () {
    final payload = codec.forLogin(verificationToken: token);
    expect(payload.message, fixture['login']);
  });
}

import 'dart:convert';

import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zeroxkey_http/zeroxkey_http.dart';
import 'package:zeroxkey_sdk_flutter/zeroxkey_sdk_flutter.dart';

import 'support/fakes.dart';

/// Stands in for the device: records what it is asked to sign.
class _FakePasskey implements TStamper {
  final payloads = <String>[];

  @override
  Future<TStamp> stamp(String payload) async {
    payloads.add(payload);
    return TStamp(
      stampHeaderName: 'X-Stamp-Webauthn',
      stampHeaderValue: '{"credentialId":"passkey-1"}',
    );
  }
}

CreateSubOrgAuthenticator _passkey(int n) => CreateSubOrgAuthenticator(
      authenticatorName: 'Passkey $n',
      challenge: 'Y2hhbGxlbmdl$n',
      attestation: v1Attestation(
        credentialId: 'Y3JlZGVudGlhbC0$n',
        clientDataJson: 'e30',
        attestationObject: 'oA',
        transports: const [
          v1AuthenticatorTransport.authenticator_transport_internal,
        ],
      ),
    );

/// The service side is a stand-in; this covers what the SDK sends and stores.
void main() {
  test(
      'email code, sign-up with two passkeys, logout, login, '
      'and an MFA policy stamped by a passkey', () async {
    final storage = FakeSecureStorage();
    storage.app['wallet_backup'] = 'app data';
    FlutterSecureStoragePlatform.instance = storage;
    await openSessions();
    final service = await FakeService.start(targetBundle().bundle);
    addTearDown(service.close);
    final sdk = provider(service);
    await sdk.ready;

    Future<LoginOrSignUpWithOtpResult> enterCode(
        [CreateSubOrgParams? account]) async {
      final init = await sdk.initOtp(
          otpType: OtpType.Email, contact: 'user@example.com');
      final key = await sdk.createApiKeyPair();
      service.tokenKey = key;
      return sdk.loginOrSignUpWithOtp(
        otpId: init.otpId,
        otpCode: '123456',
        otpEncryptionTargetBundle: init.otpEncryptionTargetBundle,
        contact: 'user@example.com',
        otpType: OtpType.Email,
        publicKey: key,
        createSubOrgParams: account,
      );
    }

    service.accountExists = false;
    await enterCode(
        CreateSubOrgParams(authenticators: [_passkey(1), _passkey(2)]));
    expect(service.paths.take(5), [
      '/v1/otp_init_v2',
      '/v1/otp_verify_v2',
      '/v1/account',
      '/v1/signup_v2',
      '/v1/otp_login_v2',
    ]);

    // The service compares these fields of the signed message with the request.
    final signUp = service.last('/v1/signup_v2').body;
    final signature = signUp['clientSignature'] as Map<String, dynamic>;
    final signed = jsonDecode(signature['message'] as String) as Map;
    final signedAccount = signed['signup'] as Map;
    expect(signed['type'], 'USAGE_TYPE_SIGNUP');
    expect(signed['tokenId'], 'token-1');
    expect(signature['publicKey'], sdk.session!.publicKey);
    expect(signUp['userEmail'], 'user@example.com');
    expect(signUp['authenticators'], hasLength(2));
    expect(signedAccount['email'], signUp['userEmail']);
    for (final field in ['authenticators', 'apiKeys', 'oauthProviders']) {
      expect(signedAccount[field], signUp[field], reason: field);
    }

    await sdk.clearSession();
    expect(sdk.authState, AuthState.unauthenticated);

    service.accountExists = true;
    await enterCode();
    expect(sdk.authState, AuthState.authenticated);

    final passkey = _FakePasskey();
    final client = ZeroXKeyClient(
      config: THttpConfig(baseUrl: service.url),
      stamper: passkey,
    );
    final res = await client.createMfaPolicy(
      input: TCreateMfaPolicyBody(
        organizationId: sdk.session!.organizationId,
        userId: sdk.session!.userId,
        mfaPolicyName: 'Passkey for everything',
        condition: 'true',
        requiredAuthenticationMethods: const [
          v1RequiredAuthenticationMethodParams(any: [
            v1AuthenticationMethodParams(
              type: v1AuthenticationType.authentication_type_passkey,
            ),
          ]),
        ],
        order: 1,
      ),
    );
    final request = service.last('/public/v1/submit/create_mfa_policy');
    expect(request.headers.value('X-Stamp-Webauthn'), isNotNull);
    expect(request.headers.value('X-Stamp'), isNull);
    expect(passkey.payloads.single, request.raw);
    expect(request.body['type'], 'ACTIVITY_TYPE_CREATE_MFA_POLICY');
    expect(request.body['organizationId'], organizationId);
    final parameters = request.body['parameters'] as Map;
    expect(parameters['condition'], 'true');
    expect(parameters['requiredAuthenticationMethods'], [
      {
        'any': [
          {'type': 'AUTHENTICATION_TYPE_PASSKEY'}
        ]
      }
    ]);
    expect(res.activity.id, 'activity-1');
    expect(storage.app['wallet_backup'], 'app data');
  });
}

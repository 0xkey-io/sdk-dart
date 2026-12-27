import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:zeroxkey_crypto/zeroxkey_crypto.dart';
import 'package:zeroxkey_sdk_flutter/src/internal/stamper.dart';
import 'package:zeroxkey_sdk_flutter/src/internal/storage.dart';
import 'package:zeroxkey_sdk_flutter/zeroxkey_sdk_flutter.dart';

import 'support/fakes.dart';

void main() {
  late FakeSecureStorage storage;
  late FakeService service;
  late Map<String, String> appEntries;

  setUp(() async {
    storage = FakeSecureStorage();
    FlutterSecureStoragePlatform.instance = storage;
    await openSessions();
    service = await FakeService.start(targetBundle().bundle);
    addTearDown(service.close);

    // What an app may keep in the default storage, including a key pair in the
    // layout this SDK used, as another SDK would store it.
    final other = await generateP256KeyPair();
    appEntries = {
      'wallet_backup': 'test test test test test test test test test junk',
      'refresh_token': 'app-token',
      other.publicKey: other.privateKey,
    };
    storage.app.addAll(appEntries);
  });

  void expectAppEntriesKept() {
    for (final e in appEntries.entries) {
      expect(storage.app[e.key], e.value, reason: 'app entry ${e.key}');
    }
  }

  Future<ZeroXKeyProvider> start() async {
    final sdk = provider(service);
    await sdk.ready;
    return sdk;
  }

  Future<void> logIn(ZeroXKeyProvider sdk, {String? sessionKey}) async {
    final key = await sdk.createApiKeyPair();
    service.tokenKey = key;
    await sdk.loginOrSignUpWithOtp(
      otpId: 'otp-1',
      otpCode: '123456',
      otpEncryptionTargetBundle: service.targetBundle,
      contact: 'user@example.com',
      otpType: OtpType.Email,
      publicKey: key,
      sessionKey: sessionKey,
    );
  }

  /// Makes a request that only works if the session's private key is there.
  Future<void> expectSessionSigns(ZeroXKeyProvider sdk) async {
    service.requests.clear();
    await sdk.requireClient.getUser(
      input: TGetUserBody(organizationId: organizationId, userId: userId),
    );
    final stamp = service.last('/public/v1/query/get_user').headers['X-Stamp'];
    expect(stamp, hasLength(1));
  }

  /// The state 0.1.1 leaves: a session, and its key in the default storage
  /// under the bare public key.
  Future<String> storeWith011({Duration ttl = const Duration(hours: 1)}) async {
    final pair = await generateP256KeyPair();
    storage.app[pair.publicKey] = pair.privateKey;
    await SessionStorageManager.storeSession(
        sessionJwt(pair.publicKey, ttl: ttl));
    return pair.publicKey;
  }

  test('login keeps the entries of the app', () async {
    final sdk = await start();
    await logIn(sdk);
    expectAppEntriesKept();
    await expectSessionSigns(sdk);
  });

  test('on Android the SDK names the default storage of the plugin', () {
    // The plugin applies the last name it was given to calls that name none, so
    // any other name would redirect the calls of the app.
    final options = sdkAndroidOptions.toMap();
    expect(options['sharedPreferencesName'], 'FlutterSecureStorage');
    expect(options['preferencesKeyPrefix'],
        'VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIHNlY3VyZSBzdG9yYWdlCg');
    expect(options['encryptedSharedPreferences'], 'false');
  });

  test('the SDK lists only its own keys', () async {
    final sdk = await start();
    final key = await sdk.createApiKeyPair();
    expect(await SecureStorageStamper.listKeyPairs(), [key]);
    await SecureStorageStamper.clearKeyPairs();
    expect(await SecureStorageStamper.listKeyPairs(), isEmpty);
    expectAppEntriesKept();
  });

  for (final (name, path) in [
    ('a wrong code', '/v1/otp_verify_v2'),
    ('a refused login', '/v1/otp_login_v2'),
  ]) {
    test('$name deletes nothing, and the same key can be used again', () async {
      final sdk = await start();
      await logIn(sdk);
      final active = sdk.session!.publicKey;
      final before = Map.fromEntries(storage.all);

      final key = await sdk.createApiKeyPair();
      service
        ..tokenKey = key
        ..failing.add(path);
      Future<void> attempt() => sdk.loginOrSignUpWithOtp(
            otpId: 'otp-1',
            otpCode: '000000',
            otpEncryptionTargetBundle: service.targetBundle,
            contact: 'user@example.com',
            otpType: OtpType.Email,
            publicKey: key,
            sessionKey: 'second',
          );
      await expectLater(attempt(), throwsException);

      final after = Map.fromEntries(storage.all);
      before.forEach((k, v) => expect(after[k], v));
      expect(storage.holdsKey(key), isTrue);
      expect(sdk.session!.publicKey, active);
      await expectSessionSigns(sdk);

      service.failing.clear();
      await attempt();
      expectAppEntriesKept();
      expect(storage.holdsKey(active), isTrue);
    });
  }

  test('a refused sign-up keeps the key of the active session', () async {
    final sdk = await start();
    await logIn(sdk);
    final active = sdk.session!.publicKey;
    service
      ..accountExists = false
      ..failing.add('/v1/signup_v2');
    await expectLater(logIn(sdk, sessionKey: 'second'), throwsException);
    expect(storage.holdsKey(active), isTrue);
    expectAppEntriesKept();
    await expectSessionSigns(sdk);
  });

  test('logout deletes the key of the session and nothing else', () async {
    final sdk = await start();
    await logIn(sdk);
    final key = sdk.session!.publicKey;
    await sdk.clearSession();
    expect(storage.holdsKey(key), isFalse);
    expectAppEntriesKept();
  });

  test('logging in again replaces the session', () async {
    final sdk = await start();
    await logIn(sdk);
    final first = sdk.session!.publicKey;
    await logIn(sdk);
    expect(sdk.session!.publicKey, isNot(first));
    expect(storage.holdsKey(first), isFalse);
    expect(sdk.authState, AuthState.authenticated);
    expectAppEntriesKept();
    await expectSessionSigns(sdk);
  });

  test('unused keys stay while a stored session cannot be read', () async {
    final sdk = await start();
    final key = await sdk.createApiKeyPair();
    await Hive.box('zeroxkey_sessions')
        .put(StorageKeys.AllSessionKeys.value, '["missing"]');
    await sdk.deleteUnusedKeyPairs();
    expect(storage.holdsKey(key), isTrue);
  });

  group('after an update from 0.1.1', () {
    test('the session continues and its key leaves the shared storage',
        () async {
      final key = await storeWith011();
      final sdk = await start();
      expect(sdk.authState, AuthState.authenticated);
      await expectSessionSigns(sdk);
      expect(storage.app.containsKey(key), isFalse);
      expect(storage.holdsKey(key), isTrue);
      expectAppEntriesKept();

      await sdk.clearSession();
      expect(storage.holdsKey(key), isFalse);
      expectAppEntriesKept();
    });

    test('an expired session is removed with its key only', () async {
      final key = await storeWith011(ttl: const Duration(hours: -1));
      final sdk = await start();
      expect(sdk.authState, AuthState.unauthenticated);
      expect(storage.holdsKey(key), isFalse);
      expectAppEntriesKept();
    });

    test('an entry whose value is not the key of the session stays', () async {
      final key = await storeWith011();
      final other = await generateP256KeyPair();
      storage.app[key] = other.privateKey;
      // The session has no usable key, so loading its user fails.
      await expectLater(start(), throwsA(anything));
      expect(storage.app[key], other.privateKey);
    });

    test('a key of no known session stays, and can still sign', () async {
      final pair = await generateP256KeyPair();
      storage.app[pair.publicKey] = pair.privateKey;
      final sdk = await start();
      await logIn(sdk);
      expect(storage.app[pair.publicKey], pair.privateKey);
      final signer = SecureStorageStamper(publicKey: pair.publicKey);
      expect((await signer.stamp('{}')).stampHeaderName, 'X-Stamp');
      expect(storage.app[pair.publicKey], pair.privateKey);
    });
  });
}

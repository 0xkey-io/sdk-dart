import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:zeroxkey_core/zeroxkey_core.dart' show Signer, KeyStore;
import 'package:zeroxkey_crypto/zeroxkey_crypto.dart';
import 'package:zeroxkey_api_key_stamper/zeroxkey_api_key_stamper.dart';
import 'package:zeroxkey_encoding/zeroxkey_encoding.dart'
    show uint8ArrayToHexString;
import 'package:zeroxkey_http/base.dart';

/// Prefix of the names this SDK gives its entries.
const _keyPrefix = 'io.0xkey.sdk.key.';

/// Keychain service of this SDK, apart from the default one of the plugin.
const _keychainService = 'io.0xkey.sdk';

/// Android has no namespace of our own: the plugin keeps the last
/// `sharedPreferencesName` it was given and applies it to calls that name none,
/// so another name here would redirect the calls of the app. Naming the
/// defaults keeps both the app and this SDK where they expect to be.
@visibleForTesting
const sdkAndroidOptions = AndroidOptions(
  sharedPreferencesName: 'FlutterSecureStorage',
  preferencesKeyPrefix:
      'VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIHNlY3VyZSBzdG9yYWdlCg',
);

/// Stores private keys in secure storage and signs payloads.
///
/// The app and other packages may use the same storage. Only entries with
/// [_keyPrefix] are this SDK's, and only those are listed. Versions up to 0.1.1
/// stored a key under its bare public key in the default storage; see
/// [adoptLegacyKeys].
///
/// Implements the core [Signer] port so the rest of the SDK depends on the
/// abstraction rather than this Flutter-specific implementation.
class SecureStorageStamper implements TStamper, Signer {
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(accountName: _keychainService),
    mOptions: MacOsOptions(accountName: _keychainService),
    aOptions: sdkAndroidOptions,
  );

  /// Where versions up to 0.1.1 kept keys, among the entries of the app.
  static const _legacyStorage = FlutterSecureStorage();

  /// Optional public key associated with this stamper instance.
  String? publicKey;

  /// Constructor — optionally pass a public key at initialization.
  SecureStorageStamper({this.publicKey});

  /// ✅ Update the public key later
  void setPublicKey(String newPublicKey) {
    publicKey = newPublicKey;
  }

  /// Lists the public keys of the key pairs this SDK stored.
  static Future<List<String>> listKeyPairs() async {
    final all = await _storage.readAll();
    return [
      for (final name in all.keys)
        if (name.startsWith(_keyPrefix)) name.substring(_keyPrefix.length),
    ];
  }

  /// Deletes the key pairs this SDK stored.
  static Future<void> clearKeyPairs() async {
    final keys = await listKeyPairs();
    for (final key in keys) {
      await deleteKeyPair(key);
    }
  }

  /// ✅ Create a new key pair (or store an external one)
  static Future<String> createKeyPair({
    String? externalPublicKey,
    String? externalPrivateKey,
    isCompressed = true,
  }) async {
    String privateKey;
    String publicKey;

    if (externalPrivateKey != null && externalPublicKey != null) {
      privateKey = externalPrivateKey;
      publicKey = externalPublicKey;
    } else {
      final pair = await generateP256KeyPair();
      privateKey = pair.privateKey;
      if (isCompressed) {
        publicKey = pair.publicKey;
      } else {
        publicKey = pair.publicKeyUncompressed;
      }
    }

    // Store private key securely with public key as the identifier
    await _storage.write(key: '$_keyPrefix$publicKey', value: privateKey);
    return publicKey;
  }

  /// Deletes a key pair by its public key.
  static Future<void> deleteKeyPair(String publicKeyHex) async {
    await _storage.delete(key: '$_keyPrefix$publicKeyHex');
    final legacy = await _legacyStorage.read(key: publicKeyHex);
    if (_isKeyPair(publicKeyHex, legacy)) {
      await _legacyStorage.delete(key: publicKeyHex);
    }
  }

  /// Moves the keys of [sessionPublicKeys] out of the storage that versions up
  /// to 0.1.1 shared with the app.
  ///
  /// The layout alone does not show whose entry it is, since other SDKs use the
  /// same one. So only the keys of sessions this SDK stored are moved, and only
  /// if the value is the private key of that name. All else stays as it is. An
  /// entry is deleted after its copy was read back, so an interrupted move is
  /// completed on the next start.
  static Future<void> adoptLegacyKeys(
      Iterable<String> sessionPublicKeys) async {
    // Read all first: on Android, using [_storage] sets where the calls that
    // name no preferences go.
    final found = <String, String>{};
    for (final publicKey in sessionPublicKeys) {
      final value = await _legacyStorage.read(key: publicKey);
      if (_isKeyPair(publicKey, value)) found[publicKey] = value!;
    }
    for (final MapEntry(key: publicKey, value: privateKey) in found.entries) {
      final name = '$_keyPrefix$publicKey';
      await _storage.write(key: name, value: privateKey);
      if (await _storage.read(key: name) == privateKey) {
        await _legacyStorage.delete(key: publicKey);
      }
    }
  }

  static bool _isKeyPair(String publicKeyHex, String? privateKeyHex) {
    if (privateKeyHex == null ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(privateKeyHex)) {
      return false;
    }
    final derived = getPublicKey(
      privateKeyHex,
      isCompressed: !publicKeyHex.startsWith('04'),
    );
    return uint8ArrayToHexString(derived) == publicKeyHex;
  }

  /// The private key of [publicKeyHex]. A key of an earlier version that was
  /// not adopted is still read, but not moved.
  static Future<String?> _getPrivateKey(String publicKeyHex) async =>
      await _storage.read(key: '$_keyPrefix$publicKeyHex') ??
      await _legacyStorage.read(key: publicKeyHex);

  /// ✅ Sign a payload with the key pair (stamping)
  ///
  /// If [publicKeyHex] is provided, it takes priority.
  /// Otherwise, the instance-level [publicKey] will be used.
  /// If neither is available, an exception is thrown.
  @override
  Future<TStamp> stamp(String payload, {String? publicKeyHex}) async {
    final keyToUse = publicKeyHex ?? publicKey;
    if (keyToUse == null) {
      throw Exception(
        "No public key provided. Pass one to `stamp()` or set it with `setPublicKey()`.",
      );
    }

    final privateKey = await _getPrivateKey(keyToUse);
    if (privateKey == null) {
      throw Exception("No private key found for public key: $keyToUse");
    }

    final stamper = ApiKeyStamper(
      ApiKeyStamperConfig(
        apiPublicKey: keyToUse,
        apiPrivateKey: privateKey,
      ),
    );

    final result = await stamper.stamp(payload);
    return TStamp(
      stampHeaderName: result.stampHeaderName,
      stampHeaderValue: result.stampHeaderValue,
    );
  }

  Future<String> sign(String content,
      {SignatureFormat format = SignatureFormat.der}) async {
    final keyToUse = publicKey;
    if (keyToUse == null) {
      throw Exception(
        "No public key provided. Set it with `setPublicKey()` before signing.",
      );
    }

    final privateKey = await _getPrivateKey(keyToUse);
    if (privateKey == null) {
      throw Exception("No private key found for public key: $keyToUse");
    }

    final stamper = ApiKeyStamper(
      ApiKeyStamperConfig(
        apiPublicKey: keyToUse,
        apiPrivateKey: privateKey,
      ),
    );

    return stamper.sign(content, format);
  }
}

/// [KeyStore] adapter over [SecureStorageStamper]'s static key-management API.
///
/// Kept separate from the [Signer] surface (ISP) so signing consumers don't
/// depend on key lifecycle operations they don't use.
class SecureStorageKeyStore implements KeyStore {
  const SecureStorageKeyStore();

  @override
  Future<String> createKeyPair({
    String? externalPublicKey,
    String? externalPrivateKey,
    bool isCompressed = true,
  }) {
    return SecureStorageStamper.createKeyPair(
      externalPublicKey: externalPublicKey,
      externalPrivateKey: externalPrivateKey,
      isCompressed: isCompressed,
    );
  }

  @override
  Future<List<String>> listKeyPairs() => SecureStorageStamper.listKeyPairs();

  @override
  Future<void> deleteKeyPair(String publicKey) =>
      SecureStorageStamper.deleteKeyPair(publicKey);
}

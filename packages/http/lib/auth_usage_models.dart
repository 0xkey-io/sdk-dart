import '__generated__/models.dart';

enum v1UsageType {
  usage_type_signup,
  usage_type_login,
}

v1UsageType v1UsageTypeFromJson(dynamic value) {
  switch (value) {
    case 'USAGE_TYPE_SIGNUP':
      return v1UsageType.usage_type_signup;
    case 'USAGE_TYPE_LOGIN':
      return v1UsageType.usage_type_login;
    default:
      throw ArgumentError('Unknown v1UsageType: $value');
  }
}

dynamic v1UsageTypeToJson(v1UsageType value) {
  switch (value) {
    case v1UsageType.usage_type_signup:
      return 'USAGE_TYPE_SIGNUP';
    case v1UsageType.usage_type_login:
      return 'USAGE_TYPE_LOGIN';
  }
}

class v1LoginUsage {
  final String publicKey;

  const v1LoginUsage({required this.publicKey});

  factory v1LoginUsage.fromJson(Map<String, dynamic> json) {
    return v1LoginUsage(publicKey: json['publicKey'] as String);
  }

  Map<String, dynamic> toJson() => {'publicKey': publicKey};
}

class v1SignupUsageV2 {
  final String? email;
  final String? phoneNumber;
  final List<v1ApiKeyParamsV2>? apiKeys;
  final List<v1AuthenticatorParamsV2>? authenticators;
  final List<v1OauthProviderParamsV2>? oauthProviders;

  const v1SignupUsageV2({
    this.email,
    this.phoneNumber,
    this.apiKeys,
    this.authenticators,
    this.oauthProviders,
  });

  factory v1SignupUsageV2.fromJson(Map<String, dynamic> json) {
    return v1SignupUsageV2(
      email: json['email'] as String?,
      phoneNumber: json['phoneNumber'] as String?,
      apiKeys: (json['apiKeys'] as List?)
          ?.map((e) => v1ApiKeyParamsV2.fromJson(e as Map<String, dynamic>))
          .toList(),
      authenticators: (json['authenticators'] as List?)
          ?.map(
            (e) => v1AuthenticatorParamsV2.fromJson(e as Map<String, dynamic>),
          )
          .toList(),
      oauthProviders: (json['oauthProviders'] as List?)
          ?.map(
            (e) => v1OauthProviderParamsV2.fromJson(e as Map<String, dynamic>),
          )
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{};
    if (apiKeys != null) {
      json['apiKeys'] = apiKeys!.map((e) => e.toJson()).toList();
    }
    if (authenticators != null) {
      json['authenticators'] = authenticators!.map((e) => e.toJson()).toList();
    }
    if (oauthProviders != null) {
      json['oauthProviders'] = oauthProviders!.map((e) => e.toJson()).toList();
    }
    if (email != null) json['email'] = email;
    if (phoneNumber != null) json['phoneNumber'] = phoneNumber;
    return json;
  }
}

/// The message a client signs to use a verification token.
///
/// The service reads the signup fields under `signup`. The key order is that of
/// the JavaScript SDK, so that both sign the same bytes.
class v1TokenUsage {
  final v1UsageType type;
  final String tokenId;
  final v1SignupUsageV2? signup;
  final v1LoginUsage? login;

  const v1TokenUsage({
    required this.type,
    required this.tokenId,
    this.signup,
    this.login,
  });

  factory v1TokenUsage.fromJson(Map<String, dynamic> json) {
    return v1TokenUsage(
      type: v1UsageTypeFromJson(json['type']),
      tokenId: json['tokenId'] as String,
      signup: json['signup'] == null
          ? null
          : v1SignupUsageV2.fromJson(json['signup'] as Map<String, dynamic>),
      login: json['login'] == null
          ? null
          : v1LoginUsage.fromJson(json['login'] as Map<String, dynamic>),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (signup != null) 'signup': signup!.toJson(),
      if (login != null) 'login': login!.toJson(),
      'tokenId': tokenId,
      'type': v1UsageTypeToJson(type),
    };
  }
}

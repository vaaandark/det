import 'package:matrix/matrix.dart';

/// An identity provider advertised inside an `m.login.sso` login flow.
class SsoIdentityProvider {
  const SsoIdentityProvider({required this.id, required this.name, this.brand});

  final String id;
  final String name;
  final String? brand;
}

/// Extracts all identity providers advertised in `m.login.sso` flows.
List<SsoIdentityProvider> parseSsoIdentityProviders(List<LoginFlow> flows) {
  final result = <SsoIdentityProvider>[];
  for (final flow in flows) {
    if (flow.type != 'm.login.sso') continue;
    final raw = flow.additionalProperties['identity_providers'];
    if (raw is! List) continue;
    for (final entry in raw) {
      if (entry is! Map) continue;
      final id = (entry['id'] as String?)?.trim();
      final name = (entry['name'] as String?)?.trim();
      final brand = (entry['brand'] as String?)?.trim();
      if (id == null || id.isEmpty) continue;
      result.add(
        SsoIdentityProvider(
          id: id,
          name: (name != null && name.isNotEmpty) ? name : id,
          brand: brand,
        ),
      );
    }
  }
  return result;
}

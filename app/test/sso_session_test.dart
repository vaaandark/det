import 'package:det/features/login/oidc_login.dart';
import 'package:det/features/login/sso_session_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('isSsoCallbackPath ignores /favicon.ico and matches /sso-callback with OIDC params', () {
    expect(
      isSsoCallbackPath(Uri.parse('http://127.0.0.1:54321/favicon.ico')),
      isFalse,
    );
    expect(isSsoCallbackPath(Uri.parse('http://127.0.0.1:54321/')), isFalse);

    final callback = Uri.parse(
      'http://127.0.0.1:54321/sso-callback?code=auth_code_1&state=pkce_state_1',
    );
    expect(isSsoCallbackPath(callback), isTrue);

    final parsed = parseOidcCallbackParams(callback);
    expect(parsed.isSuccess, isTrue);
    expect(parsed.code, 'auth_code_1');
    expect(parsed.state, 'pkce_state_1');
  });
}

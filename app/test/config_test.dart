// 설정 값(S4): 서버 주소는 origin 만, 릴리스는 https 만.
import 'package:contact/src/config.dart';
import 'package:flutter_test/flutter_test.dart';

ConfigResult _p(String server, {bool release = true, String web = ''}) =>
    parseAppConfig(server: server, webBase: web, release: release);

void main() {
  test('config_release_requires_https', () {
    expect(
      _p('https://contact.example').config!.serverOrigin,
      'https://contact.example',
    );
    expect(_p('').error, 'server_missing');
    expect(_p('   ').error, 'server_missing');
    expect(_p('http://contact.example').error, 'server_not_https');
    expect(_p('HTTP://contact.example').error, 'server_not_https');
    expect(_p('ftp://contact.example').error, 'server_invalid');
    expect(_p('contact.example').error, 'server_invalid');
    // 디버그: 비면 기본값, http 허용.
    expect(_p('', release: false).config!.serverOrigin, debugDefaultServer);
    expect(
      _p('http://10.0.2.2:8080', release: false).config!.serverOrigin,
      'http://10.0.2.2:8080',
    );
    expect(_p('ws://x', release: false).isOk, isFalse);
  });

  test('config_rejects_path_in_server_url', () {
    for (final bad in [
      'https://contact.example/api',
      'https://contact.example/v1/',
      'https://contact.example//',
      'https://contact.example?x=1',
      'https://contact.example/?x=1',
      'https://contact.example#top',
      'https://user@contact.example',
      'https://user:pw@contact.example',
      'https://@contact.example',
      'https://contact.example:0',
      'https://contact.example:99999',
      'https://',
      'https://contact .example',
      'https://contact.example\n/x',
      r'https://contact.example\x',
    ]) {
      expect(_p(bad).isOk, isFalse, reason: bad);
    }
    // 끝 `/` 하나는 없애고, scheme·host 는 소문자로.
    expect(
      _p('https://Contact.Example/').config!.serverOrigin,
      'https://contact.example',
    );
    expect(
      _p('https://contact.example:8443').config!.serverOrigin,
      'https://contact.example:8443',
    );
    expect(
      _p('https://[::1]:8443', release: false).config!.serverOrigin,
      'https://[::1]:8443',
    );
  });

  test('CONTACT_WEB_BASE: 읽고 검사만(경로 허용, 쿼리·# 금지)', () {
    expect(_p('https://a.example').config!.webBase, isNull);
    expect(
      _p(
        'https://a.example',
        web: 'https://mie.github.io/CONTACT/',
      ).config!.webBase.toString(),
      'https://mie.github.io/CONTACT/',
    );
    for (final bad in [
      'http://mie.github.io/',
      'https://mie.github.io/?a=1',
      'https://mie.github.io/#x',
      'https://u@mie.github.io/',
      'mie.github.io',
    ]) {
      expect(
        _p('https://a.example', web: bad).error,
        'web_base_invalid',
        reason: bad,
      );
    }
    expect(
      _p(
        'https://a.example',
        web: 'http://localhost:8000/',
        release: false,
      ).isOk,
      isTrue,
    );
  });

  test('빌드 값 없이 읽으면(테스트=디버그) 기본 서버', () {
    final r = loadAppConfig();
    expect(r.config!.serverOrigin, debugDefaultServer);
  });

  test('config_rejects_bad_host_chars', () {
    for (final bad in [
      'https://example.com;x',
      'https://exa_mple.com',
      'https://-bad-.com',
      'https://bad-.com',
      'https://a..b',
      'https://example.com.',
      'https://.example.com',
      'https://例え.jp',
      'https://exa%41mple.com',
      'https://${'a' * 64}.com',
      'https://999.1.1.1',
      'https://1.2.3',
      'https://[::zz]',
    ]) {
      expect(_p(bad).error, 'server_invalid', reason: bad);
      expect(_p('https://ok.example', web: bad).error, 'web_base_invalid');
    }
    for (final (good, want) in [
      ('https://contact.example', 'https://contact.example'),
      ('https://xn--r8jz45g.jp', 'https://xn--r8jz45g.jp'),
      ('https://My-Server.Example:8443', 'https://my-server.example:8443'),
      ('https://${'a' * 63}.com', 'https://${'a' * 63}.com'),
      ('https://192.168.0.10', 'https://192.168.0.10'),
      ('https://[::1]:8080', 'https://[::1]:8080'),
      ('https://localhost', 'https://localhost'),
    ]) {
      expect(_p(good).config?.serverOrigin, want, reason: good);
    }
    expect(isValidHost('a' * 254), isFalse);
  });
}

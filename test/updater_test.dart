import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/data/updater.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _release({
  String tag = 'v0.2.0',
  List<Map<String, Object?>> assets = const [],
  String body = '## 更新内容\n- 新增检查更新\n- 修复小问题',
}) => <String, dynamic>{
  'tag_name': tag,
  'name': 'Fotext $tag',
  'body': body,
  'html_url': 'https://github.com/ashshay/Fotext/releases/tag/$tag',
  'published_at': '2026-12-14T00:00:00Z',
  'assets': assets,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('版本号比较', () {
    test('逐段比较，缺失段按 0', () {
      expect(compareVersions('0.2.0', '0.1.9'), greaterThan(0));
      expect(compareVersions('1.10.0', '1.9.9'), greaterThan(0));
      expect(compareVersions('1.0', '1.0.0'), 0);
      expect(compareVersions('1.0.0', '1.0.1'), lessThan(0));
    });

    test('tag 归一化', () {
      expect(normalizeVersionTag('v1.2.3'), '1.2.3');
      expect(normalizeVersionTag('1.2.3-rc1'), '1.2.3');
      expect(normalizeVersionTag('v1.02'), '1.0.2');
      expect(normalizeVersionTag('nightly'), '');
    });
  });

  group('Release 解析', () {
    test('优先挑当前平台安装包，找不到时退回 Release 页面', () {
      final withApk = updateInfoFromRelease(
        _release(
          assets: const [
            <String, Object?>{
              'name': 'Fotext-0.2.0-windows.zip',
              'browser_download_url': 'https://example.com/fotext.zip',
              'size': 1024,
            },
            <String, Object?>{
              'name': 'Fotext-0.2.0.apk',
              'browser_download_url': 'https://example.com/fotext.apk',
              'size': 2048,
            },
          ],
        ),
        platform: TargetPlatform.android,
      );
      expect(withApk, isNotNull);
      expect(withApk!.version, '0.2.0');
      expect(withApk.downloadUrl, 'https://example.com/fotext.apk');
      expect(withApk.size, 2048);

      final noMatch = updateInfoFromRelease(
        _release(
          assets: const [
            <String, Object?>{
              'name': 'Fotext-0.2.0.ipa',
              'browser_download_url': 'https://example.com/fotext.ipa',
              'size': 2048,
            },
          ],
        ),
        platform: TargetPlatform.android,
      );
      expect(noMatch!.downloadUrl, withApk.pageUrl);
    });

    test('挑出比当前版本更新的最高版本', () {
      UpdateInfo info(String version) => UpdateInfo(
        version: version,
        tag: 'v$version',
        name: '',
        notes: '',
        pageUrl: 'https://example.com',
        downloadUrl: 'https://example.com',
      );
      final latest = pickLatestUpdate([
        info('0.1.0'),
        info('0.3.0'),
        info('0.2.0'),
        info('0.3.1'),
      ], '0.1.0');
      expect(latest!.version, '0.3.1');
      expect(pickLatestUpdate([info('0.1.0')], '0.1.0'), isNull);
    });

    test('Release 说明压成纯文本', () {
      final notes = plainReleaseNotes('## 标题\n- **新增** `检查更新`\n\n- 修复');
      expect(notes, '标题\n· 新增 检查更新\n· 修复');
    });
  });

  group('FotextUpdater', () {
    test('检查到新版本、记录已提醒版本并节流', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      var fetchCount = 0;
      final updater = FotextUpdater(
        prefs,
        autoCheck: false,
        readVersion: () async => (version: '0.1.0', buildNumber: '1'),
        fetchReleases: () async {
          fetchCount++;
          return [
            UpdateInfo(
              version: '0.2.0',
              tag: 'v0.2.0',
              name: 'Fotext 0.2.0',
              notes: '新增检查更新',
              pageUrl: 'https://github.com/ashshay/Fotext/releases/tag/v0.2.0',
              downloadUrl: 'https://example.com/fotext.apk',
            ),
          ];
        },
      );

      await updater.check(force: true);
      expect(updater.hasUpdate, isTrue);
      expect(updater.latest!.version, '0.2.0');
      expect(updater.shouldNotify, isTrue);
      expect(updater.error, isNull);
      await updater.markNotified();
      expect(updater.shouldNotify, isFalse);

      // 12 小时节流期内不再访问网络；force 才重新检查。
      await updater.check();
      expect(fetchCount, 1);
      await updater.check(force: true);
      expect(fetchCount, 2);
    });

    test('没有更新时清空 latest，网络失败时给出中文错误', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      var fail = false;
      final updater = FotextUpdater(
        prefs,
        autoCheck: false,
        readVersion: () async => (version: '0.2.0', buildNumber: '2'),
        fetchReleases: () async {
          if (fail) throw const SocketException('offline');
          return [
            UpdateInfo(
              version: '0.2.0',
              tag: 'v0.2.0',
              name: '',
              notes: '',
              pageUrl: 'https://example.com',
              downloadUrl: 'https://example.com',
            ),
          ];
        },
      );

      await updater.check(force: true);
      expect(updater.hasUpdate, isFalse);
      expect(updater.error, isNull);

      fail = true;
      await updater.check(force: true);
      expect(updater.error, contains('连不上 GitHub'));
    });
  });
}

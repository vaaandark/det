import 'dart:io';

import 'package:det/core/app_updater.dart';
import 'package:det/core/app_updater_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'canSelfUpdateDesktopImpl checks executable name and writability',
    () async {
      final tmp = await Directory.systemTemp.createTemp('det_self_upd_');
      addTearDown(() => tmp.delete(recursive: true));

      final winExe = p.join(tmp.path, 'det.exe');
      await File(winExe).writeAsString('old');
      expect(
        await canSelfUpdateDesktopImpl(
          executablePathOverride: winExe,
          isWindowsOverride: true,
          isLinuxOverride: false,
        ),
        isTrue,
      );

      final testerExe = p.join(tmp.path, 'flutter_tester.exe');
      await File(testerExe).writeAsString('tester');
      expect(
        await canSelfUpdateDesktopImpl(
          executablePathOverride: testerExe,
          isWindowsOverride: true,
          isLinuxOverride: false,
        ),
        isFalse,
      );

      final linuxExe = p.join(tmp.path, 'det');
      await File(linuxExe).writeAsString('old');
      expect(
        await canSelfUpdateDesktopImpl(
          executablePathOverride: linuxExe,
          isWindowsOverride: false,
          isLinuxOverride: true,
        ),
        isTrue,
      );

      expect(
        await canSelfUpdateDesktopImpl(
          executablePathOverride: '/tmp/.mount_detXYZ/det',
          isWindowsOverride: false,
          isLinuxOverride: true,
        ),
        isFalse,
      );
      expect(
        await canSelfUpdateDesktopImpl(
          executablePathOverride: '/app/bin/det',
          isWindowsOverride: false,
          isLinuxOverride: true,
        ),
        isFalse,
      );
    },
  );

  test(
    'resolveExtractedPayloadDir supports flat, nested, and rejects invalid',
    () async {
      final tmp = await Directory.systemTemp.createTemp('det_payload_');
      addTearDown(() => tmp.delete(recursive: true));

      final flat = await Directory(p.join(tmp.path, 'flat')).create();
      await File(p.join(flat.path, 'det.exe')).writeAsString('bin');
      expect(
        await resolveExtractedPayloadDir(flat.path, isWindows: true),
        flat.path,
      );

      final nested = await Directory(p.join(tmp.path, 'nested')).create();
      final inner = await Directory(p.join(nested.path, 'det-0.2.6')).create();
      await File(p.join(inner.path, 'det')).writeAsString('bin');
      expect(
        await resolveExtractedPayloadDir(nested.path, isWindows: false),
        inner.path,
      );

      final invalid = await Directory(p.join(tmp.path, 'invalid')).create();
      await File(p.join(invalid.path, 'readme.txt')).writeAsString('hi');
      expect(
        await resolveExtractedPayloadDir(invalid.path, isWindows: true),
        isNull,
      );
    },
  );

  test('script builders escape special paths and never purge install dir', () {
    const trickyPath = r"C:\Users\测试 $env\O'Connor\det";
    final ps = buildWindowsUpdaterScript(
      targetPid: 4242,
      stageRoot: r'C:\temp\stage',
      stageDir: r'C:\temp\stage',
      installDir: trickyPath,
      exePath: '$trickyPath\\det.exe',
      archivePath: r'C:\temp\det-windows-x64.zip',
    );
    expect(ps, contains(r"'C:\Users\测试 $env\O''Connor\det'"));
    expect(ps, contains('/E /IS /IT'));
    expect(ps, isNot(contains('/MIR')));
    expect(ps, isNot(contains('/PURGE')));
    expect(ps, contains('Start-Process'));

    final sh = buildLinuxUpdaterScript(
      targetPid: 4242,
      stageRoot: '/tmp/stage',
      stageDir: '/tmp/stage',
      installDir: "/home/测试 \$USER/O'Connor/det",
      exePath: "/home/测试 \$USER/O'Connor/det/det",
      archivePath: '/tmp/det-linux-x64.tar.gz',
    );
    expect(sh, contains(r"'/home/测试 $USER/O'\''Connor/det'"));
    expect(sh, contains('cp -af'));
    expect(sh, contains('nohup'));
  });

  test('Windows end-to-end extraction and overlay replacement preserves user files', () async {
    final tmp = await Directory.systemTemp.createTemp('det_e2e_win_');
    addTearDown(() async {
      if (await tmp.exists()) {
        await tmp.delete(recursive: true);
      }
    });

    // Mock installation directory with spaces, apostrophe, and CJK characters.
    final installDir = Directory(p.join(tmp.path, "测试 det 'app'"));
    await Directory(p.join(installDir.path, 'data')).create(recursive: true);
    final exePath = p.join(installDir.path, 'det.exe');
    final dataFile = p.join(installDir.path, 'data', 'version.txt');
    final userFile = p.join(installDir.path, 'user-notes.txt');
    await File(exePath).writeAsString('old-binary-v1');
    await File(dataFile).writeAsString('0.2.4');
    await File(userFile).writeAsString('do-not-delete');

    // Build a real .zip release bundle matching CI's det-windows-x64.zip layout.
    final srcDir = Directory(p.join(tmp.path, 'release_src'));
    await Directory(p.join(srcDir.path, 'data')).create(recursive: true);
    await File(p.join(srcDir.path, 'det.exe')).writeAsString('new-binary-v2');
    await File(p.join(srcDir.path, 'data', 'version.txt'))
        .writeAsString('0.2.6');
    await File(p.join(srcDir.path, 'new_plugin.dll'))
        .writeAsString('dll-bytes');
    final zipPath = p.join(tmp.path, 'det-windows-x64.zip');

    final zipRes = await Process.run(
      'powershell.exe',
      const [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-Command',
        r'Compress-Archive -Path (Join-Path $env:DET_SRC "*") -DestinationPath $env:DET_ZIP -Force',
      ],
      environment: {'DET_SRC': srcDir.path, 'DET_ZIP': zipPath},
    );
    expect(zipRes.exitCode, 0, reason: '${zipRes.stderr}');

    // Step 1: Extract & validate with our real extractDesktopUpdate().
    final extracted = await extractDesktopUpdate(
      archivePath: zipPath,
      stageParentDir: tmp.path,
    );
    expect(
      await File(p.join(extracted.payloadRoot, 'det.exe')).exists(),
      isTrue,
    );

    // Step 2: Exercise the real detached applyDesktopUpdateAndRestart() path
    // (ProcessStartMode.detached via cmd.exe -> hidden powershell.exe).
    await applyDesktopUpdateAndRestart(
      archivePath: zipPath,
      extracted: extracted,
      executablePathOverride: exePath,
      scriptDirOverride: tmp.path,
      targetPidOverride: 99999999, // Already exited
      relaunch: false,
      exitAfterLaunch: false,
    );

    // Poll until the detached updater finishes copying and cleans up stageDir.
    for (var i = 0; i < 60; i++) {
      if (!await Directory(extracted.stageDir).exists() &&
          await File(exePath).readAsString() == 'new-binary-v2') {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }

    // Verify updated files, added files, preserved user file, and temp cleanup.
    expect(await File(exePath).readAsString(), 'new-binary-v2');
    expect(await File(dataFile).readAsString(), '0.2.6');
    expect(
      await File(p.join(installDir.path, 'new_plugin.dll')).readAsString(),
      'dll-bytes',
    );
    expect(await File(userFile).readAsString(), 'do-not-delete');
    expect(await Directory(extracted.stageDir).exists(), isFalse);
    expect(await File(zipPath).exists(), isFalse);
    final remainingScripts = await tmp
        .list()
        .where((e) => e.path.endsWith('.ps1'))
        .toList();
    expect(remainingScripts, isEmpty);
  }, skip: !Platform.isWindows);

  test('AppUpdater stable channel ignores prereleases and drafts', () {
    final rcPayload = {
      'tag_name': 'v0.4.0-rc.1',
      'prerelease': true,
      'draft': false,
      'html_url': 'https://github.com/vaaandark/det/releases/tag/v0.4.0-rc.1',
      'body': 'RC notes',
      'assets': const [],
    };
    final onStable = AppUpdater.parseReleaseJson(
      rcPayload,
      currentVersion: '0.3.0',
    );
    expect(onStable.isPrerelease, isTrue);
    expect(onStable.hasUpdate, isFalse);

    final onRc = AppUpdater.parseReleaseJson(
      rcPayload,
      currentVersion: '0.4.0-rc.0',
    );
    expect(onRc.hasUpdate, isTrue);

    final optedIn = AppUpdater.parseReleaseJson(
      rcPayload,
      currentVersion: '0.3.0',
      allowPrerelease: true,
    );
    expect(optedIn.hasUpdate, isTrue);

    final draftPayload = {
      'tag_name': 'v0.4.0',
      'prerelease': false,
      'draft': true,
      'html_url': 'https://github.com/vaaandark/det/releases/tag/v0.4.0',
      'body': 'Draft',
      'assets': const [],
    };
    expect(
      AppUpdater.parseReleaseJson(
        draftPayload,
        currentVersion: '0.3.0',
        allowPrerelease: true,
      ).hasUpdate,
      isFalse,
    );
  });
}

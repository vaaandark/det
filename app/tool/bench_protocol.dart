// Pure Dart VM protocol performance benchmark suite for det.
//
// Measures real hot-path throughput and p50/p95 latency for MSC4186 Simplified
// Sliding Sync payload decoding, translation, and request serialization — the
// #1 CPU path on cold start and live sync loops.
//
// Usage:
//   cd app && dart run tool/bench_protocol.dart
//   cd app && dart run tool/bench_protocol.dart --check --markdown
//   cd app && dart run tool/bench_protocol.dart --json ../perf-protocol.json

import 'dart:convert';
import 'dart:io';

import 'package:det/core/sliding_sync_translator.dart';

class _BenchCase {
  const _BenchCase({
    required this.id,
    required this.name,
    required this.warmup,
    required this.iterations,
    required this.p95BudgetMs,
    required this.run,
  });

  final String id;
  final String name;
  final int warmup;
  final int iterations;
  final double p95BudgetMs;
  final void Function() run;
}

class _BenchResult {
  const _BenchResult({
    required this.id,
    required this.name,
    required this.iterations,
    required this.minMs,
    required this.p50Ms,
    required this.p95Ms,
    required this.maxMs,
    required this.opsPerSec,
    required this.budgetMs,
  });

  final String id;
  final String name;
  final int iterations;
  final double minMs;
  final double p50Ms;
  final double p95Ms;
  final double maxMs;
  final double opsPerSec;
  final double budgetMs;

  bool get passed => p95Ms <= budgetMs;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'iterations': iterations,
    'min_ms': double.parse(minMs.toStringAsFixed(3)),
    'p50_ms': double.parse(p50Ms.toStringAsFixed(3)),
    'p95_ms': double.parse(p95Ms.toStringAsFixed(3)),
    'max_ms': double.parse(maxMs.toStringAsFixed(3)),
    'ops_per_sec': double.parse(opsPerSec.toStringAsFixed(1)),
    'p95_budget_ms': budgetMs,
    'passed': passed,
  };
}

Map<String, Object?> _buildSlidingSyncPayload({
  required int roomCount,
  required int eventsPerRoom,
  required bool initial,
}) {
  final rooms = <String, Object?>{};
  final receipts = <String, Object?>{};
  for (var r = 0; r < roomCount; r++) {
    final rid = '!room_$r:hs.test';
    final timeline = <Map<String, Object?>>[
      for (var e = 0; e < eventsPerRoom; e++)
        {
          'type': 'm.room.message',
          'event_id': '\$ev_${r}_$e',
          'sender': e.isEven ? '@bob:hs.test' : '@alice:hs.test',
          'origin_server_ts': 1700000000000 + r * 10000 + e * 100,
          'content': {
            'msgtype': 'm.text',
            'body':
                'Message $e in room $r with **markdown** and https://example.org/$r/$e',
          },
        },
    ];
    rooms[rid] = {
      'initial': initial,
      'name': 'Benchmark Room $r',
      'joined_count': 12 + (r % 40),
      'invited_count': 0,
      'notification_count': r % 5,
      'highlight_count': r % 17 == 0 ? 1 : 0,
      'limited': initial,
      'prev_batch': 'pb_$r',
      'heroes': [
        {
          'user_id': '@bob:hs.test',
          'name': 'Bob $r',
          'avatar_url': 'mxc://hs.test/bob_$r',
        },
      ],
      'required_state': [
        {
          'type': 'm.room.create',
          'state_key': '',
          'event_id': '\$st_create_$r',
          'sender': '@alice:hs.test',
          'origin_server_ts': 1700000000000,
          'content': {'creator': '@alice:hs.test', 'room_version': '11'},
        },
        {
          'type': 'm.room.name',
          'state_key': '',
          'event_id': '\$st_name_$r',
          'sender': '@alice:hs.test',
          'origin_server_ts': 1700000000001,
          'content': {'name': 'Benchmark Room $r'},
        },
        {
          'type': 'm.room.encryption',
          'state_key': '',
          'event_id': '\$st_enc_$r',
          'sender': '@alice:hs.test',
          'origin_server_ts': 1700000000002,
          'content': {'algorithm': 'm.megolm.v1.aes-sha2'},
        },
        {
          'type': 'm.room.member',
          'state_key': '@alice:hs.test',
          'event_id': '\$st_mem_$r',
          'sender': '@alice:hs.test',
          'origin_server_ts': 1700000000003,
          'content': {'membership': 'join', 'displayname': 'Alice'},
        },
      ],
      'timeline': timeline,
    };
    receipts[rid] = {
      'type': 'm.receipt',
      'content': {
        '\$ev_${r}_${eventsPerRoom - 1}': {
          'm.read': {
            '@bob:hs.test': {'ts': 1700000999000},
          },
        },
      },
    };
  }
  return {
    'pos': 'ss_bench_${roomCount}_$eventsPerRoom',
    'lists': {
      'rooms': {'count': roomCount},
      'invites': {'count': 0},
      'spaces': {'count': 4},
    },
    'rooms': rooms,
    'extensions': {
      'e2ee': {
        'device_one_time_keys_count': {'signed_curve25519': 50},
      },
      'to_device': {'next_batch': 'td_42', 'events': []},
      'receipts': {'rooms': receipts},
      'typing': {
        'rooms': {
          '!room_0:hs.test': {
            'type': 'm.typing',
            'content': {
              'user_ids': ['@bob:hs.test'],
            },
          },
        },
      },
      'account_data': {'global': [], 'rooms': {}},
    },
  };
}

_BenchResult _measure(_BenchCase bench) {
  for (var i = 0; i < bench.warmup; i++) {
    bench.run();
  }
  final samplesUs = List<int>.filled(bench.iterations, 0);
  final sw = Stopwatch();
  for (var i = 0; i < bench.iterations; i++) {
    sw
      ..reset()
      ..start();
    bench.run();
    sw.stop();
    samplesUs[i] = sw.elapsedMicroseconds;
  }
  samplesUs.sort();
  double atQuantile(double q) {
    final idx = ((samplesUs.length - 1) * q).round().clamp(
      0,
      samplesUs.length - 1,
    );
    return samplesUs[idx] / 1000.0;
  }

  final totalMs = samplesUs.fold<int>(0, (a, b) => a + b) / 1000.0;
  final opsPerSec = totalMs > 0 ? (bench.iterations * 1000.0) / totalMs : 0.0;
  return _BenchResult(
    id: bench.id,
    name: bench.name,
    iterations: bench.iterations,
    minMs: samplesUs.first / 1000.0,
    p50Ms: atQuantile(0.50),
    p95Ms: atQuantile(0.95),
    maxMs: samplesUs.last / 1000.0,
    opsPerSec: opsPerSec,
    budgetMs: bench.p95BudgetMs,
  );
}

void main(List<String> args) {
  final checkGate = args.contains('--check');
  final markdown = args.contains('--markdown') || !args.contains('--quiet');
  String? jsonOutPath;
  final jsonIdx = args.indexOf('--json');
  if (jsonIdx >= 0 && jsonIdx + 1 < args.length) {
    jsonOutPath = args[jsonIdx + 1];
  }

  final coldPayload = _buildSlidingSyncPayload(
    roomCount: 100,
    eventsPerRoom: 15,
    initial: true,
  );
  final coldJsonBytes = utf8.encode(jsonEncode(coldPayload));
  final deltaPayload = _buildSlidingSyncPayload(
    roomCount: 20,
    eventsPerRoom: 5,
    initial: false,
  );
  final knownLastIds = <String, String>{
    for (var r = 0; r < 100; r++) '!room_$r:hs.test': '\$ev_${r}_14',
  };
  final subs = <String>{for (var i = 0; i < 10; i++) '!room_$i:hs.test'};

  var sink = 0;
  final cases = <_BenchCase>[
    _BenchCase(
      id: 'ss_body_encode_10subs',
      name: 'MSC4186 request build + JSON encode (10 subs)',
      warmup: 40,
      iterations: 200,
      p95BudgetMs: 2.0,
      run: () {
        final body = buildSlidingSyncRequestBody(
          connId: 'det_bench',
          roomRangeEnd: 59,
          activeSubscriptions: subs,
          activeTypingRoomId: '!room_0:hs.test',
          toDeviceSince: 'td_42',
        );
        sink ^= jsonEncode(body).length;
      },
    ),
    _BenchCase(
      id: 'ss_translate_delta_20x5',
      name: 'MSC4186 delta translate (20 rooms x 5 events)',
      warmup: 15,
      iterations: 80,
      p95BudgetMs: 10.0,
      run: () {
        final res = translateSlidingSyncResponse(
          deltaPayload,
          currentUserId: '@alice:hs.test',
          knownRoomLastEventIds: knownLastIds,
        );
        sink ^= res.roomsTouched;
      },
    ),
    _BenchCase(
      id: 'ss_translate_cold_100x15',
      name: 'MSC4186 cold translate (100 rooms x 15 events)',
      warmup: 5,
      iterations: 30,
      p95BudgetMs: 25.0,
      run: () {
        final res = translateSlidingSyncResponse(
          coldPayload,
          currentUserId: '@alice:hs.test',
          knownRoomLastEventIds: knownLastIds,
        );
        sink ^= res.roomsTouched;
      },
    ),
    _BenchCase(
      id: 'ss_full_decode_cold_100x15',
      name: 'MSC4186 UTF-8 JSON decode + translate (100x15)',
      warmup: 5,
      iterations: 25,
      p95BudgetMs: 60.0,
      run: () {
        final decoded =
            jsonDecode(utf8.decode(coldJsonBytes)) as Map<String, Object?>;
        final res = translateSlidingSyncResponse(
          decoded,
          currentUserId: '@alice:hs.test',
          knownRoomLastEventIds: knownLastIds,
        );
        sink ^= res.roomsTouched;
      },
    ),
  ];

  final results = cases.map(_measure).toList(growable: false);
  // Prevent dead-code elimination.
  if (sink == -1) stderr.writeln(sink);

  final md = StringBuffer()
    ..writeln('### det Protocol Performance Benchmarks (Dart VM)')
    ..writeln()
    ..writeln(
      '| Benchmark | p50 (ms) | p95 (ms) | Budget (ms) | Ops/s | Status |',
    )
    ..writeln('| --- | ---: | ---: | ---: | ---: | :---: |');
  for (final r in results) {
    final status = r.passed ? 'PASS' : 'FAIL';
    md.writeln(
      '| ${r.name} | ${r.p50Ms.toStringAsFixed(2)} | '
      '**${r.p95Ms.toStringAsFixed(2)}** | ${r.budgetMs.toStringAsFixed(1)} | '
      '${r.opsPerSec.toStringAsFixed(0)} | $status |',
    );
  }

  if (markdown) {
    stdout.write(md.toString());
  }

  final summaryPath = Platform.environment['GITHUB_STEP_SUMMARY'];
  if (summaryPath != null && summaryPath.isNotEmpty) {
    File(summaryPath)
        .writeAsStringSync('\n${md.toString()}\n', mode: FileMode.append);
  }

  if (jsonOutPath != null) {
    final file = File(jsonOutPath);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'generated_at': DateTime.now().toUtc().toIso8601String(),
        'platform': Platform.operatingSystem,
        'results': results.map((r) => r.toJson()).toList(),
      }),
    );
  }

  if (checkGate && results.any((r) => !r.passed)) {
    final failed = results.where((r) => !r.passed).map((r) => r.id).join(', ');
    stderr.writeln('PERFORMANCE BUDGET EXCEEDED: $failed');
    exitCode = 1;
  }
}

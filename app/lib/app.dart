import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'features/login/login_page.dart';
import 'features/rooms/room_list_page.dart';
import 'ui/det_mark.dart';
import 'ui/theme.dart';

const String detVersion = '0.1.0';

class DetApp extends StatefulWidget {
  const DetApp({super.key, required this.client});

  final Client client;

  @override
  State<DetApp> createState() => _DetAppState();
}

class _DetAppState extends State<DetApp> {
  late Future<void> _startup;

  @override
  void initState() {
    super.initState();
    _startup = widget.client.init();
  }

  void _retry() {
    setState(() => _startup = widget.client.init());
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'det',
      debugShowCheckedModeBanner: false,
      theme: DetTheme.dark(platform: defaultTargetPlatform),
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: media.textScaler.clamp(
              minScaleFactor: 0.9,
              maxScaleFactor: 1.4,
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: FutureBuilder<void>(
        future: _startup,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const _SplashPage();
          }
          if (snapshot.hasError) {
            return _StartupErrorPage(error: snapshot.error!, onRetry: _retry);
          }
          return _AuthGate(client: widget.client);
        },
      ),
    );
  }
}

class _AuthGate extends StatelessWidget {
  const _AuthGate({required this.client});

  final Client client;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<LoginState>(
      stream: client.onLoginStateChanged.stream,
      initialData: client.onLoginStateChanged.value,
      builder: (context, snapshot) {
        final state =
            snapshot.data ??
            (client.isLogged() ? LoginState.loggedIn : LoginState.loggedOut);
        return switch (state) {
          LoginState.loggedIn => RoomListPage(client: client),
          LoginState.softLoggedOut => LoginPage(
            client: client,
            notice: '登录已过期，请重新登录。',
          ),
          LoginState.loggedOut => LoginPage(client: client),
        };
      },
    );
  }
}

class _SplashPage extends StatelessWidget {
  const _SplashPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const DetMark(size: 58),
            const SizedBox(height: 18),
            const DetWordmark(size: 30),
            const SizedBox(height: 26),
            SizedBox(
              width: 96,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: const LinearProgressIndicator(
                  minHeight: 2,
                  backgroundColor: DetColors.line,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StartupErrorPage extends StatelessWidget {
  const _StartupErrorPage({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const DetMark(size: 40, color: DetColors.danger),
                const SizedBox(height: 20),
                Text('无法启动 det', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                const Text(
                  '本地数据库打开失败。重试通常能解决；如果反复失败，可以删除应用数据目录后重来。',
                  style: TextStyle(color: DetColors.textDim, height: 1.5),
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: DetColors.danger.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: DetColors.danger.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    '$error',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: DetColors.danger,
                      height: 1.4,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: onRetry,
                    child: const Text('重试'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

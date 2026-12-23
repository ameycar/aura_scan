import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../features/assistant/assistant_screen.dart';
import '../../features/business/business_hub_screen.dart';
import '../../features/compare/compare_screen.dart';
import '../../features/converter/converter_screen.dart';
import '../../features/count/count_screen.dart';
import '../../features/documents/document_viewer_screen.dart';
import '../../features/documents/documents_screen.dart';
import '../../features/documents/models/aura_document.dart';
import '../../features/extract/extract_screen.dart';
import '../../features/finance/finance_screen.dart';
import '../../features/home/home_screen.dart';
import '../../features/inventory/inventory_screen.dart';
import '../../features/onboarding/onboarding_screen.dart';
import '../../features/qr/qr_scanner_screen.dart';
import '../../features/radar/radar_screen.dart';
import '../../features/scanner/scan_review_screen.dart';
import '../../features/scanner/scanner_screen.dart';
import '../../features/security/vault_lock_gate.dart';
import '../../features/settings/providers/preferences_provider.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/signature/signature_studio_screen.dart';
import '../../features/translate/translate_screen.dart';
import '../../shared/widgets/aura_scaffold_shell.dart';

final _rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');
const String _lastRoutePrefsKey = 'aura_last_active_route_v1';

class _LostCameraRecoveryWrapper extends StatefulWidget {
  const _LostCameraRecoveryWrapper({required this.child});

  final Widget child;

  @override
  State<_LostCameraRecoveryWrapper> createState() =>
      _LostCameraRecoveryWrapperState();
}

class _LostCameraRecoveryWrapperState extends State<_LostCameraRecoveryWrapper> {
  static bool _checkedOnBoot = false;

  @override
  void initState() {
    super.initState();
    _checkGlobalLostData();
  }

  Future<void> _checkGlobalLostData() async {
    if (kIsWeb || _checkedOnBoot) return;
    _checkedOnBoot = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastRoute = prefs.getString(_lastRoutePrefsKey) ?? '';
      final picker = ImagePicker();
      final lost = await picker.retrieveLostData();
      if (!mounted || lost.isEmpty || lost.file == null) return;

      if (lastRoute != '/count') return;

      final bytes = await lost.file!.readAsBytes();
      if (!mounted || bytes.isEmpty) return;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        context.push('/count', extra: bytes);
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final onboardingDone = ref.read(preferencesProvider).onboardingCompleted;
  final router = GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: onboardingDone ? '/home' : '/onboarding',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return _LostCameraRecoveryWrapper(
            child: VaultLockGate(
              child: AuraScaffoldShell(navigationShell: navigationShell),
            ),
          );
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/home',
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/documents',
                builder: (context, state) => const DocumentsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/finance',
                builder: (context, state) => const FinanceScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/scanner',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final modeParam = state.uri.queryParameters['mode'];
          final initialMode = int.tryParse(modeParam ?? '') ?? 0;
          return ScannerScreen(initialMode: initialMode);
        },
      ),
      GoRoute(
        path: '/scanner/review',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final args = state.extra is ScanReviewArgs
              ? state.extra as ScanReviewArgs
              : const ScanReviewArgs(initialPages: []);
          return ScanReviewScreen(args: args);
        },
      ),
      GoRoute(
        path: '/documents/view',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final doc = state.extra as AuraDocument;
          return DocumentViewerScreen(document: doc);
        },
      ),
      GoRoute(
        path: '/assistant',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const AssistantScreen(),
      ),
      GoRoute(
        path: '/radar',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const RadarScreen(),
      ),
      GoRoute(
        path: '/extract',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const ExtractScreen(),
      ),
      GoRoute(
        path: '/compare',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const CompareScreen(),
      ),
      GoRoute(
        path: '/business',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const BusinessHubScreen(),
      ),
      GoRoute(
        path: '/translate',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final args = state.extra is TranslateScreenArgs
              ? state.extra as TranslateScreenArgs
              : const TranslateScreenArgs();
          return TranslateScreen(args: args);
        },
      ),
      GoRoute(
        path: '/inventory',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const InventoryScreen(),
      ),
      GoRoute(
        path: '/converter',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const ConverterScreen(),
      ),
      GoRoute(
        path: '/onboarding',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const OnboardingScreen(),
      ),
      GoRoute(
        path: '/qr',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const QrScannerScreen(),
      ),
      GoRoute(
        path: '/signatures',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const SignatureStudioScreen(),
      ),
      GoRoute(
        path: '/count',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final recoveredBytes =
              state.extra is Uint8List ? state.extra as Uint8List : null;
          return CountScreen(initialRecoveredBytes: recoveredBytes);
        },
      ),
    ],
  );

  router.routerDelegate.addListener(() async {
    try {
      final loc = router.routerDelegate.currentConfiguration.uri.path;
      if (loc.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_lastRoutePrefsKey, loc);
      }
    } catch (_) {}
  });

  return router;
});

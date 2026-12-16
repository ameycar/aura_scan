import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../features/assistant/assistant_screen.dart';
import '../../features/business/business_hub_screen.dart';
import '../../features/compare/compare_screen.dart';
import '../../features/count/count_screen.dart';
import '../../features/documents/document_viewer_screen.dart';
import '../../features/documents/documents_screen.dart';
import '../../features/documents/models/aura_document.dart';
import '../../features/extract/extract_screen.dart';
import '../../features/finance/finance_screen.dart';
import '../../features/home/home_screen.dart';
import '../../features/inventory/inventory_screen.dart';
import '../../features/radar/radar_screen.dart';
import '../../features/scanner/scan_review_screen.dart';
import '../../features/scanner/scanner_screen.dart';
import '../../features/security/vault_lock_gate.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/translate/translate_screen.dart';
import '../../shared/widgets/aura_scaffold_shell.dart';

final _rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');

final appRouterProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: '/home',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return VaultLockGate(
            child: AuraScaffoldShell(navigationShell: navigationShell),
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
        path: '/count',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const CountScreen(),
      ),
    ],
  );
});

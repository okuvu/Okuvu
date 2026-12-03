import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/splash/splash_screen.dart';
import '../features/auth/google_login_screen.dart';
import '../features/auth/self_serve_signup_screen.dart';
import '../features/onboarding_welcome/welcome_screen.dart';
import '../features/onboarding_welcome/age_blocked_screen.dart';
import '../features/auth/waitlist_screen.dart';
import '../features/consent/consent_screen.dart';
import '../features/intake/cold_start_screen.dart';
import '../features/home/home_screen.dart';
import '../features/home/toolkit_screen.dart';
import '../features/chat/chat_screen.dart';
import '../features/history/session_history_screen.dart';
import '../features/history/session_transcript_screen.dart';
import '../features/progress/progress_screen.dart';
import '../features/progress/weekly_mood_summary_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/settings/profile_screen.dart';
import '../features/settings/notifications_screen.dart';
import '../features/settings/about_screen.dart';
import '../features/settings/privacy_screen.dart';
import '../features/settings/account_deletion_screen.dart';
import '../features/settings/emergency_contact_screen.dart';
import '../features/settings/privacy_data_screen.dart';
import '../features/settings/session_sharing_screen.dart';
import '../features/settings/language_screen.dart';
import '../features/journal/journal_screen.dart';
import '../features/journal/journal_list_screen.dart';
import '../features/appointments/appointments_screen.dart';
import '../features/appointments/appointment_detail_screen.dart';
import '../features/notifications/notifications_inbox_screen.dart';
import '../features/homework/homework_screen.dart';
import '../features/goals/goals_screen.dart';
import '../features/home/breathing_screen.dart';
import '../features/library/sos_calm_screen.dart';
import '../features/library/library_screen.dart';
import '../features/library/worksheet_screen.dart';
import '../features/library/safety_plan_screen.dart';
import '../features/library/treasure_box_screen.dart';
import '../features/library/grounding_screen.dart';
import '../features/library/task_sorter_screen.dart';
import '../features/mood/mood_checkin_screen.dart';
import '../features/my_space/toolkit_screen.dart';
import '../features/my_space/past_me_screen.dart';
import '../features/settings/my_data_screen.dart';
import '../core/not_found_screen.dart';
import '../core/providers.dart';

class _CrisisAwareBackButtonDispatcher extends RootBackButtonDispatcher {
  _CrisisAwareBackButtonDispatcher(this._isCrisisActive);
  final bool Function() _isCrisisActive;

  @override
  Future<bool> didPopRoute() {
    if (_isCrisisActive()) return Future<bool>.value(true);
    return super.didPopRoute();
  }
}

class _CrisisAwareRouterConfig implements RouterConfig<RouteMatchList> {
  _CrisisAwareRouterConfig(this._goRouter, this._isCrisisActive);

  final GoRouter _goRouter;
  final bool Function() _isCrisisActive;
  late final _CrisisAwareBackButtonDispatcher _dispatcher =
      _CrisisAwareBackButtonDispatcher(_isCrisisActive);

  @override
  BackButtonDispatcher? get backButtonDispatcher => _dispatcher;

  @override
  RouteInformationProvider? get routeInformationProvider =>
      _goRouter.routeInformationProvider;

  @override
  RouteInformationParser<RouteMatchList>? get routeInformationParser =>
      _goRouter.routeInformationParser;

  @override
  RouterDelegate<RouteMatchList> get routerDelegate => _goRouter.routerDelegate;
}

class _RouterNotifier extends ChangeNotifier {
  _RouterNotifier(this._ref) {
    _ref.listen<SessionState>(sessionProvider, (_, __) => notifyListeners());
  }

  final Ref _ref;

  SessionState get session => _ref.read(sessionProvider);
}

final routerProvider = Provider<GoRouter>((ref) {
  final notifier = _RouterNotifier(ref);
  ref.onDispose(notifier.dispose);

  final goRouter = GoRouter(
    initialLocation: '/splash',
    refreshListenable: notifier,
    redirect: (context, state) {
      final location = state.matchedLocation;
      final session = notifier.session;

      if (session == SessionState.initial) {
        return location == '/splash' ? null : '/splash';
      }

      if (session == SessionState.unauthenticated) {
        if (location == '/splash') return '/auth';
        return location == '/auth' ? null : '/auth';
      }

      if (session == SessionState.authenticated) {
        if (location == '/auth' || location == '/splash') {
          return '/onboarding/coldstart';
        }
      }

      return null;
    },
    errorBuilder: (context, state) => const NotFoundScreen(),
    routes: [
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: '/auth',
        builder: (context, state) => const GoogleLoginScreen(),
      ),
      GoRoute(
        path: '/onboarding/welcome',
        builder: (context, state) => const WelcomeScreen(),
      ),
      GoRoute(
        path: '/onboarding/age-blocked',
        builder: (context, state) => const AgeBlockedScreen(),
      ),
      GoRoute(
        path: '/onboarding/consent',
        builder: (context, state) => const ConsentScreen(),
      ),
      GoRoute(
        path: '/onboarding/signup',
        builder: (context, state) =>
            SelfServeSignupScreen(email: state.extra as String?),
      ),
      GoRoute(
        path: '/waitlist',
        builder: (context, state) =>
            WaitlistScreen(email: state.extra as String?),
      ),
      GoRoute(
        path: '/onboarding/coldstart',
        builder: (context, state) => const ColdStartScreen(),
      ),
      GoRoute(
        path: '/home',
        builder: (context, state) => const HomeScreen(),
      ),
      // The Toolkit tab — Breathe, Journal, Mood check-in, Library and the
      // Treasure Box behind one nav slot, so Home stays simple (Step 5).
      GoRoute(
        path: '/toolkit',
        builder: (context, state) => const ToolkitScreen(),
      ),
      GoRoute(
        path: '/treasure',
        builder: (context, state) => const TreasureBoxScreen(),
      ),
      GoRoute(
        path: '/journal',
        builder: (context, state) => const JournalScreen(),
      ),
      GoRoute(
        path: '/journal/history',
        builder: (context, state) => const JournalListScreen(),
      ),
      GoRoute(
        path: '/chat',
        builder: (context, state) => const ChatScreen(),
      ),
      GoRoute(
        path: '/history',
        builder: (context, state) => const SessionHistoryScreen(),
      ),
      GoRoute(
        path: '/history/:id',
        builder: (context, state) =>
            SessionTranscriptScreen(sessionId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/progress',
        builder: (context, state) => const ProgressScreen(),
      ),
      // The week in words, reached from the progress screen. Its own route so
      // the progress screen stays the chart and the summary stays text.
      GoRoute(
        path: '/progress/week',
        builder: (context, state) => const WeeklyMoodSummaryScreen(),
      ),
      GoRoute(
        path: '/appointments',
        builder: (context, state) => const AppointmentsScreen(),
      ),
      GoRoute(
        path: '/appointments/:id',
        builder: (context, state) =>
            AppointmentDetailScreen(appointmentId: state.pathParameters['id']!),
      ),
      // The inbox and the homework list. Both are pull surfaces — the bell only
      // has new rows once the app asks, until a delivery channel exists.
      GoRoute(
        path: '/notifications',
        builder: (context, state) => const NotificationsInboxScreen(),
      ),
      GoRoute(
        path: '/homework',
        builder: (context, state) => const HomeworkScreen(),
      ),
      // The client's goals: the one being worked on now first, then the rest
      // in the therapist's order. Read-only — the therapist marks a goal
      // achieved when the client gets there.
      GoRoute(
        path: '/goals',
        builder: (context, state) => const GoalsScreen(),
      ),
      // The Library: one list of approved exercises and worksheets. Every card
      // opens a screen that already existed or a worksheet body from the
      // catalogue; nothing here is a second version of something in the app.
      GoRoute(
        path: '/library',
        builder: (context, state) => const LibraryScreen(),
      ),
      GoRoute(
        path: '/library/worksheet/:toolId',
        builder: (context, state) => WorksheetScreen(
          toolId: state.pathParameters['toolId']!,
          feelingNow: int.tryParse(state.uri.queryParameters['feelingNow'] ?? ''),
        ),
      ),
      // The safety plan, read-only. Reachable from its Library card (which only
      // exists once a plan does) and in one tap from the crisis screen.
      GoRoute(
        path: '/safety-plan',
        builder: (context, state) => const SafetyPlanScreen(),
      ),
      GoRoute(
        path: '/library/breathing',
        // `?tool=` lands the player on a named technique. SOS calm uses it to
        // open the long-out-breath exercise directly instead of the default.
        builder: (context, state) => BreathingScreen(
          initialToolId: state.uri.queryParameters['tool'],
        ),
      ),
      GoRoute(
        path: '/library/sos',
        builder: (context, state) => const SosCalmScreen(),
      ),
      GoRoute(
        path: '/library/grounding',
        builder: (context, state) => const GroundingScreen(),
      ),
      GoRoute(
        path: '/library/mood',
        builder: (context, state) => const MoodCheckinScreen(),
      ),
      // The task sorter: the client's own list, sorted into four boxes, with an
      // optional reminder per task. Its Library card is a catalogue row
      // (`task_sorter`), so it appears in approved order with everything else.
      GoRoute(
        path: '/library/task-sorter',
        builder: (context, state) => const TaskSorterScreen(),
      ),
      // My toolkit — the exercises marked as helpful — and Past me, the
      // client's own timeline. Both read only the client's own rows.
      GoRoute(
        path: '/toolkit/mine',
        builder: (context, state) => const MyToolkitScreen(),
      ),
      GoRoute(
        path: '/past-me',
        builder: (context, state) => const PastMeScreen(),
      ),
      GoRoute(
        path: '/settings',
        builder: (context, state) => const SettingsScreen(),
        routes: [
          GoRoute(
            path: 'profile',
            builder: (context, state) => const ProfileScreen(),
          ),
          GoRoute(
            path: 'notifications',
            builder: (context, state) => const NotificationsScreen(),
          ),
          GoRoute(
            path: 'privacy',
            builder: (context, state) => const PrivacyDataScreen(),
          ),
          GoRoute(
            path: 'session-sharing',
            builder: (context, state) => const SessionSharingScreen(),
          ),
          GoRoute(
            path: 'my-data',
            builder: (context, state) => const MyDataScreen(),
          ),
          GoRoute(
            path: 'emergency',
            builder: (context, state) => const EmergencyContactScreen(),
          ),
          GoRoute(
            path: 'about',
            builder: (context, state) => const AboutScreen(),
          ),
          GoRoute(
            path: 'privacy-policy',
            builder: (context, state) => const PrivacyScreen(),
          ),
          GoRoute(
            path: 'delete-account',
            builder: (context, state) => const AccountDeletionScreen(),
          ),
          GoRoute(
            path: 'language',
            builder: (context, state) => const LanguageScreen(),
          ),
        ],
      ),
    ],
  );

  return goRouter;
});

final routerConfigProvider = Provider<RouterConfig<RouteMatchList>>((ref) {
  final goRouter = ref.watch(routerProvider);
  return _CrisisAwareRouterConfig(
    goRouter,
    () => ref.read(crisisOverlayProvider),
  );
});

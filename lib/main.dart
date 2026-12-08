import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:provider/provider.dart';

import 'api/api_client.dart';
import 'presentation/widgets/image_proxy.dart';
import 'services/auth/google_id_token_source.dart';

import 'package:firebase_core/firebase_core.dart';

import 'cms/cms_service.dart';
import 'flavours/flavour_selector.dart';
import 'screens/errors/error_screen.dart';
import 'screens/home/home_screen.dart';
import 'screens/studio/community/share_links.dart';
import 'services/analytics/analytics.dart';
import 'services/auth/auth_service.dart';
import 'services/notifications/notification_service.dart';
import 'services/notifications/push_service.dart';
import 'services/ai/ai_service.dart';
import 'services/ai/ai_usage_service.dart';
import 'services/shop/cart_service.dart';
import 'services/studio/garment_service.dart';
import 'services/studio/design_template_service.dart';
import 'services/community/community_service.dart';
import 'services/ai/remote_ai_service.dart';
import 'services/shop/stores.dart';
import 'services/app/theme_service.dart';
import 'theme/app_theme.dart';
import 'logging/app_log.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLog.installGlobalHandlers();
  await AppLog.instance.load();

  // `.env.local` (untracked, personal) overrides `.env`. Both are optional.
  await dotenv.load(
    fileName: '.env',
    overrideWithFiles: ['.env.local'],
    isOptional: true,
  );

  // Google Analytics: switched on by GA_MEASUREMENT_ID in .env, off otherwise.
  final analytics = Analytics.instance = Analytics();
  await analytics.init();

  final cmsConfig = getCmsConfig();
  if (cmsConfig.isConfigured) {
    CmsService.instance = CmsService(cmsConfig);
  } else {
    AppLog.instance.warning(
      'startup',
      'SethuCMS not configured (flavour: $flavour); set SETHUCMS_* in .env',
    );
  }

  // The DesignWear API (accounts, orders, community, AI). Without it the app
  // runs fully on-device.
  final apiUrl = getApiUrl();
  ApiClient? api;
  if (apiUrl.isNotEmpty) {
    try {
      api = ApiClient(apiUrl);
      // Browsers can't load the image CDN directly (its CORS list), so on web the
      // API fetches product photos.
      if (kIsWeb) ImageProxy.configure(api.baseUrl);
    } on ArgumentError catch (e) {
      AppLog.instance.warning(
        'startup',
        'DesignWear API disabled: ${e.message}',
      );
    }
  }

  AppLog.instance.attach(api: api, flavour: flavour);
  AppLog.instance.info(
    'startup',
    'DesignWear starting (flavour: $flavour, api: ${api == null ? 'off' : 'on'})',
  );

  // Firebase is only used for "Continue with Google". It starts when this
  // flavour has Firebase options in .env and the platform supports it.
  final firebaseOptions = getFirebaseOptions();
  if (api != null && firebaseOptions != null) {
    try {
      await Firebase.initializeApp(options: firebaseOptions);
      GoogleIdTokenSource.instance = const FirebaseGoogleIdTokenSource();
    } catch (e) {
      AppLog.instance.warning(
        'startup',
        'Firebase failed to start; Google sign-in is off',
        e,
      );
    }
  }

  final auth = AuthService(api: api);
  final cart = CartService(api: api);
  final themeService = ThemeService();
  final addresses = AddressStore();
  final payments = PaymentMethodStore();
  final orders = OrderStore(api: api);
  final inbox = NotificationService(api: api);
  final aiUsage = AiUsageService(api: api);
  final community = api == null ? null : CommunityService(api);
  await Future.wait([
    auth.load(),
    cart.load(),
    themeService.load(),
    addresses.load(),
    payments.load(),
    orders.load(),
  ]);

  runApp(
    MultiProvider(
      providers: [
        Provider<CommunityService?>.value(value: community),
        Provider<ApiClient?>.value(value: api),
        ChangeNotifierProvider.value(value: analytics),
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider.value(value: cart),
        ChangeNotifierProvider.value(value: themeService),
        ChangeNotifierProvider.value(value: addresses),
        ChangeNotifierProvider.value(value: payments),
        ChangeNotifierProvider.value(value: orders),
        ChangeNotifierProvider.value(value: inbox),
        ChangeNotifierProvider.value(value: aiUsage),
      ],
      child: const DesignWearApp(),
    ),
  );

  // A web link to a shared design (?share=<code>, with &view=tryon for the try-on) opens it once the app is up.
  if (kIsWeb) {
    final request = parseShareRequest(Uri.base.toString());
    if (request != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final context = navigatorKey.currentContext;
        if (context != null) unawaited(openShareRequest(context, request));
      });
    }
  }

  // Network work happens after the first frame so a slow or offline API
  // never delays startup.
  if (api != null) {
    unawaited(GarmentService.loadGarments(api));
    unawaited(DesignTemplateService.loadTemplates(api));
    unawaited(
      api.features().then((f) => AiService.instance = RemoteAiService(api!, f)),
    );

    // Keep per-account state in step with the session: load it on sign-in and
    // clear it on sign-out so the next person doesn't see it.
    var wasSignedIn = auth.isSignedIn;
    // Phone notifications (Android and iOS, when Firebase is set up). A message
    // that arrives while the app is open is shown as a banner.
    final push = PushService(
      api: api,
      inbox: inbox,
      onForeground: (title, body) => scaffoldMessengerKey.currentState
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(body.isEmpty ? title : '$title: $body')),
        ),
    );

    Future<void> loadAccountState() async {
      await cart.syncFromServer();
      await orders.refresh();
      await inbox.refresh();
      await aiUsage.refresh();
      unawaited(push.start());
    }

    auth.addListener(() {
      final now = auth.isSignedIn;
      if (now && !wasSignedIn) {
        loadAccountState();
      } else if (!now && wasSignedIn) {
        unawaited(push.stop());
        cart.clearLocal();
        orders.setAll(const []);
        inbox.clear();
        aiUsage.clear();
      }
      wasSignedIn = now;
    });
    if (wasSignedIn) unawaited(loadAccountState());
  }
}

/// Lets code outside the widget tree (a push arriving) show a banner.
final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// Build with `--dart-define=DEMO=true` to show the demo-mode header.
const _demoMode = bool.fromEnvironment('DEMO');

class DesignWearApp extends StatelessWidget {
  const DesignWearApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Design size is the original DesignWear one; ResponsiveUtils reads it.
    return ScreenUtilInit(
      designSize: const Size(390, 844),
      minTextAdapt: true,
      splitScreenMode: true,
      builder: (context, _) => _buildApp(context),
    );
  }

  Widget _buildApp(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      scaffoldMessengerKey: scaffoldMessengerKey,
      title: getAppTitle(),
      // Flutter's debug banner tracks build mode, not flavour, so it's off and
      // the mode banner below (tied to FLAVOR, shown in release too) replaces
      // it: an internal build is never mistaken for the external one.
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(Brightness.light),
      darkTheme: buildAppTheme(Brightness.dark),
      themeMode: context.watch<ThemeService>().mode,
      onUnknownRoute: (_) =>
          MaterialPageRoute(builder: (_) => const ErrorScreen.notFound()),
      builder: (context, child) {
        final label = getModeLabel();
        Widget app = child ?? const SizedBox.shrink();
        if (label != null && child != null) {
          app = Banner(
            message: label,
            location: BannerLocation.topEnd,
            color: Colors.red.shade700,
            child: child,
          );
        }
        if (!_demoMode) return app;
        // Demo mode: a strip across the top, separate from everything else.
        return Column(
          children: [
            Material(
              color: Colors.orange.shade700,
              child: SafeArea(
                bottom: false,
                child: const SizedBox(
                  key: ValueKey('demo-mode-header'),
                  width: double.infinity,
                  height: 28,
                  child: Center(
                    child: Text(
                      'DEMO MODE',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(child: app),
          ],
        );
      },
      home: const HomeScreen(),
    );
  }
}

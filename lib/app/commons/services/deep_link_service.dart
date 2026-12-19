import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:oremusapp/app/commons/constants.dart';
import 'package:oremusapp/app/modules/customhome/controller/custom_home_controller.dart';
import 'package:oremusapp/app/routes/app_pages.dart';

/// Ouvre une page de l'accueil quand l'app reçoit un lien
/// https://oremus.ci/... ou https://www.oremus.ci/...
class DeepLinkService {
  DeepLinkService._();

  static const _hosts = {'oremus.ci', 'www.oremus.ci'};

  /// Chemin du lien → code du menu d'accueil.
  static const Map<String, int> menuByPath = {
    '/cathoquiz': AppConstants.CATHOQUIZ,
    '/rosaire': AppConstants.ROSAIRE,
    '/messe': AppConstants.REQUEST_MASS_WITHOUT_WORSHIP,
    '/lectures': AppConstants.MASS_READINGS,
    '/don': AppConstants.DONATION_WITHOUT_WORSHIP,
    '/prieres': AppConstants.PRAY,
    '/partager': AppConstants.SHARE_APP,
  };

  static StreamSubscription<Uri>? _subscription;
  static int? _pendingMenu;
  static bool _homeReady = false;
  static bool _applyScheduled = false;

  static String normalizePath(String path) {
    if (path.length > 1 && path.endsWith('/')) {
      return path.substring(0, path.length - 1);
    }
    return path;
  }

  /// Code menu correspondant au lien, ou null si le lien n'est pas géré.
  static int? menuCodeFor(Uri uri) {
    if (uri.scheme != 'https') return null;
    if (!_hosts.contains(uri.host.toLowerCase())) return null;
    return menuByPath[normalizePath(uri.path)];
  }

  static bool isCathoQuizUri(Uri uri) =>
      menuCodeFor(uri) == AppConstants.CATHOQUIZ;

  static Future<void> start() async {
    final appLinks = AppLinks();
    try {
      final initial = await appLinks.getInitialAppLink();
      if (initial != null) {
        handleUri(initial);
      }
    } catch (_) {
      // Le plugin n'est pas disponible (tests, plateforme non supportée).
    }

    await _subscription?.cancel();
    _subscription = appLinks.uriLinkStream.listen(handleUri);
  }

  static void handleUri(Uri uri) {
    final menuCode = menuCodeFor(uri);
    if (menuCode == null) return;
    _pendingMenu = menuCode;
    applyPending();
  }

  /// Ouvre le lien dans l'app déjà lancée. Retourne false si le lien
  /// n'est pas une page de l'accueil : l'appelant peut alors l'ouvrir ailleurs.
  static bool openInApp(Uri uri) {
    if (menuCodeFor(uri) == null) return false;
    handleUri(uri);
    return true;
  }

  /// Appelé quand le tiroir de l'accueil est prêt à changer de menu.
  static void onHomeReady() {
    _homeReady = true;
    if (_pendingMenu == null || _applyScheduled) return;
    _applyScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _applyScheduled = false;
      applyPending();
    });
  }

  static void onHomeClosed() {
    _homeReady = false;
  }

  static void applyPending() {
    final menuCode = _pendingMenu;
    if (menuCode == null) return;

    if (_homeReady && Get.isRegistered<CustomHomeController>()) {
      final home = Get.find<CustomHomeController>();
      if (!home.drawerReady) return;
      _pendingMenu = null;
      home.openMenuFromDeepLink(menuCode);
      return;
    }

    final route = Get.currentRoute;
    final navigatorReady = Get.key.currentState != null;
    final canReturnHome = navigatorReady &&
        route.isNotEmpty &&
        route != Routes.SPLASHSCREEN &&
        route != Routes.CUSTOM_HOME_NEW;
    if (canReturnHome) {
      Get.offAllNamed(Routes.CUSTOM_HOME_NEW);
    }
  }

  @visibleForTesting
  static void reset() {
    _pendingMenu = null;
    _homeReady = false;
    _applyScheduled = false;
  }
}

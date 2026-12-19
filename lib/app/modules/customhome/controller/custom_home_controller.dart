import 'dart:async';
import 'dart:developer';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hidden_drawer_menu/controllers/simple_hidden_drawer_controller.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:oremusapp/app/commons/components/dialogs.dart';
import 'package:oremusapp/app/commons/components/oremus_logger.dart';
import 'package:oremusapp/app/commons/constants.dart';
import 'package:oremusapp/app/commons/db/db.dart';
import 'package:oremusapp/app/commons/services/deep_link_service.dart';
import 'package:oremusapp/app/commons/services/notification_consent_manager.dart';
import 'package:oremusapp/app/commons/services/os_notification_service.dart';
import 'package:oremusapp/app/commons/services/token_store.dart';
import 'package:oremusapp/app/commons/theme/app_colors.dart';
import 'package:oremusapp/app/commons/utils.dart';
import 'package:oremusapp/app/modules/customhome/data/model/menu_item.dart';
import 'package:oremusapp/app/modules/favorite/controller/favorite_controller.dart';
import 'package:oremusapp/app/modules/paroisse/controller/paroisse_controller.dart';
import 'package:oremusapp/app/modules/paroisse/data/repository/paroisse_repository.dart';
import 'package:oremusapp/app/modules/signin/data/model/signin.dart';
import 'package:oremusapp/app/modules/signin/data/repository/signin_repository.dart';
import 'package:oremusapp/app/remote/api_client.dart';
import 'package:oremusapp/app/routes/app_pages.dart';
import 'package:oremusapp/generated/assets.dart';
import 'package:oremusapp/main.dart';

class CustomHomeController extends GetxController {
  SigninRepository signinRepository;
  final ParoisseRepository paroisseRepository;

  CustomHomeController({
    required this.signinRepository,
    required this.paroisseRepository,
  });

  RxList<MenusItem> menus = RxList<MenusItem>([]);
  late SimpleHiddenDrawerController drawerController;
  bool drawerReady = false;
  var selectedIndex = AppConstants.HOME.obs;
  var title = ''.obs;

  var applyAnim = true.obs;

  final OSNotificationService notificationService = OSNotificationService();

  @override
  void onInit() {
    initNotification();

    if (flavor == AppConstants.ENV_PROD && GetPlatform.isAndroid) {
      doPerformAppUpdate();
    }
    initMenus();
    update();
    super.onInit();
  }

  initNotification() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // L'identifiant de souscription arrive de facon asynchrone, parfois
      // plusieurs secondes apres l'init (et seulement une fois la permission
      // accordee). On s'abonne AVANT la premiere lecture pour ne pas perdre la
      // course : si l'identifiant n'est pas encore la, l'ecoute le rattrapera.
      notificationService.deviceId.addListener(_declareDeviceWhenAvailable);
      await notificationService.initializeWithConsent(oneSignalAppID, Get.context!);
      if (!isUserConnected.value) {
        var deviceId = await notificationService.getDeviceId();
        if (deviceId?.isNotEmpty == true) {
          log('deviceId is NOT NULL');
          _sendDeviceId(deviceId);
        } else {
          log('deviceId is NULL');
        }
      } else {
        // Rattrapage du parc existant : un utilisateur deja connecte avant la
        // MAJ (qui ne repassera pas par l'ecran de login) lie son External ID
        // a la premiere ouverture. Le userId est deja persiste en Hive, donc
        // aucune re-connexion n'est requise. Doit s'executer APRES l'init OneSignal.
        final userId = DB.getUserSigninInfo()?.id;
        if (userId != null && userId.isNotEmpty) {
          await notificationService.setExternalUserId(userId);
          // L'External ID ne suffit pas : les campagnes du backoffice enumerent
          // la table device du backend, qui ignore cet appareil tant qu'il ne
          // s'est pas declare. Sans cet appel, un connecte qui reinstalle ou
          // change de telephone n'est joignable qu'apres une deconnexion suivie
          // d'une reconnexion, seul chemin qui poste /devices aujourd'hui.
          final deviceId = await notificationService.getDeviceId();
          if (deviceId?.isNotEmpty == true) {
            _sendDeviceId(deviceId, userId: userId);
          } else {
            OremusLogger.warning(
                'deviceId indisponible : appareil non declare au backend pour $userId');
          }
        }
      }
    });
  }
  /// Derniere declaration envoyee, sous la forme "deviceId|userId", pour ne pas
  /// reposter en boucle. La cle inclut l'utilisateur : apres une connexion, le
  /// meme appareil DOIT etre redeclare avec son userId pour etre rattache.
  String? _lastDeclaration;

  /// Appele quand l'identifiant de souscription arrive (ou change). C'est le
  /// filet de securite du premier lancement : la lecture synchrone faite juste
  /// apres l'init renvoie null tant que OneSignal n'a pas fini de s'enregistrer,
  /// et sans cette ecoute l'appareil n'etait jamais declare de la session.
  void _declareDeviceWhenAvailable() {
    final deviceId = notificationService.deviceId.value;
    if (deviceId == null || deviceId.isEmpty) return;
    final rawUserId = isUserConnected.value ? DB.getUserSigninInfo()?.id : null;
    final userId = (rawUserId?.isNotEmpty == true) ? rawUserId : null;
    if ('$deviceId|${userId ?? ''}' == _lastDeclaration) return;
    _sendDeviceId(deviceId, userId: userId);
  }

  /// Declare l'appareil au backend. [userId] est fourni des qu'on le connait :
  /// le backend rattache alors la ligne device au compte, ce qui conditionne le
  /// ciblage par alias External ID. Sans lui, l'appareil reste anonyme.
  _sendDeviceId(String? deviceId, {String? userId}) {
    _lastDeclaration = '$deviceId|${userId ?? ''}';
    SigninRepository signinRepository = Get.put<SigninRepository>(SigninRepository(ApiClientImpl()));
    Signin request = Signin(userId: userId, deviceId: deviceId);
    final scope = userId == null ? 'anonyme' : 'utilisateur $userId';
    OremusLogger.info('_sendDeviceId ($scope) => ${request.toJson()}');

    signinRepository.devices(request).then((value) {
      OremusLogger.info('_sendDeviceId ($scope) : appareil declare');
    }, onError: (error) {
      OremusLogger.error("_sendDeviceId ($scope) en echec => ${error.toString()}");
    });
  }

  initMenus() {
    menus.value = [
      MenusItem(
        code: AppConstants.HOME,
        libelle: 'Accueil',
        icon: Assets.imagesIconNavHome,
      ),
      MenusItem(
        code: AppConstants.REQUEST_MASS_WITHOUT_WORSHIP,
        libelle: "Demande de messe",
        icon: Assets.imagesMesse,
      ),
      MenusItem(
        code: AppConstants.PROFILE,
        libelle: 'Mon profil',
        icon: Assets.imagesIconUser,
        isVisible: false,
      ),
      MenusItem(
        code: AppConstants.PRAY,
        libelle: "Prières",
        icon: Assets.imagesIconPray,
      ),
      MenusItem(
        code: AppConstants.MASS_READINGS,
        libelle: "Lectures du jour",
        icon: Assets.imagesIconOpenBook,
      ),
      MenusItem(
        code: AppConstants.DONATION_WITHOUT_WORSHIP,
        libelle: "Faire un don",
        icon: Assets.imagesVolunteer,
      ),
      MenusItem(
        code: AppConstants.ROSAIRE,
        libelle: "Rosaire",
        icon: Assets.imagesRosary,
        isVisible: true,
      ),
      // MenusItem(
      //   code: AppConstants.LIFE_PLAN,
      //   libelle: "Plan de vie",
      //   icon: Assets.imagesAssignment,
      //   isVisible: true,
      // ),
      MenusItem(
        code: AppConstants.PROMO,
        libelle: 'Codes promo',
        icon: Assets.imagesIconSettings,
        isVisible: false,
      ),
      MenusItem(
        code: AppConstants.FAQ,
        libelle: 'F.A.Q',
        icon: Assets.imagesFaqIcon,
        isVisible: false,
      ),
      MenusItem(
        code: AppConstants.CONTACTS,
        libelle: 'Contacts',
        icon: Assets.imagesIconPhone,
        isVisible: false,
      ),
      MenusItem(
        code: AppConstants.ABOUT,
        libelle: 'A propos',
        icon: Assets.imagesIconSettings,
        isVisible: false,
      ),
      MenusItem(
        code: AppConstants.CATHOQUIZ,
        libelle: 'CathoQuiz',
        icon: Assets.imagesCathoquizLogo,
        isVisible: true,
      ),
      MenusItem(
        code: AppConstants.SHARE_APP,
        libelle: "Partager l'application",
        icon: Assets.imagesShareIcon,
        isVisible: true,
      ),
      MenusItem(
        code: AppConstants.SETTINGS,
        libelle: 'Paramètres',
        icon: Assets.imagesIconSettings,
        isVisible: true,
      ),
      MenusItem(
        code: AppConstants.SIGNIN,
        libelle: 'Connexion',
        icon: Assets.imagesUserLogin,
        isVisible: isUserConnected.value == true ? false : true,
      ),
    ];
    menus.value = menus.where((element) => element.isVisible).toList();
  }

  goToFavorites() {
    Get.toNamed(Routes.FAVORITES);
  }

  bool userCanUpdateProfile() {
    return DB.getUserSigninInfo()?.isBoUser == false;
  }

  doRedirection(int index, SimpleHiddenDrawerController controller) {
    log('index selected => $index');
    selectedIndex.value = index;
    var menuCode = menus[index].code;
    if (menuCode == AppConstants.SIGNIN) {
      goToSignin();
    } else {
      if (menuCode == AppConstants.SHARE_APP) {
        requestMassWithoutWorship.value = false;
        donationWithoutWorship.value = false;
        doShareApp();
      } else if (menuCode == AppConstants.REQUEST_MASS_WITHOUT_WORSHIP || menuCode == AppConstants.DONATION_WITHOUT_WORSHIP) {
        requestMassWithoutWorship.value = true;
        donationWithoutWorship.value = true;
        controller.setSelectedMenuPosition(index);
      } else {
        requestMassWithoutWorship.value = false;
        donationWithoutWorship.value = false;
        controller.setSelectedMenuPosition(index);
      }
      update();
    }
  }

  void navigateToCathoQuizDirectly() {
    openMenuFromDeepLink(AppConstants.CATHOQUIZ);
  }

  /// Ouvre le menu demandé par un lien, ou lance le partage.
  void openMenuFromDeepLink(int menuCode) {
    if (menuCode == AppConstants.SHARE_APP) {
      doShareApp();
      return;
    }

    final index = menus.indexWhere((menu) => menu.code == menuCode);
    if (index == -1) return;

    selectedIndex.value = index;
    title.value = menus[index].libelle ?? title.value;

    final opensWithoutWorship =
        menuCode == AppConstants.REQUEST_MASS_WITHOUT_WORSHIP ||
            menuCode == AppConstants.DONATION_WITHOUT_WORSHIP;
    requestMassWithoutWorship.value = opensWithoutWorship;
    donationWithoutWorship.value = opensWithoutWorship;

    if (drawerReady) {
      drawerController.setSelectedMenuPosition(index, openMenu: false);
    }
    update();
  }

  void navigateToRosaryDirectly() {
    // Trouver l'index du rosaire dans les menus
    int rosaryIndex = menus.indexWhere((menu) => menu.code == AppConstants.ROSAIRE);

    if (rosaryIndex != -1) {
      // Mettre à jour l'index sélectionné
      selectedIndex.value = rosaryIndex;

      // Mettre à jour le titre
      title.value = menus[rosaryIndex].libelle ?? 'Rosaire';

      // Définir directement la position sélectionnée sans ouvrir le menu
      drawerController.setSelectedMenuPosition(rosaryIndex, openMenu: false);

      // Désactiver les flags pour les autres écrans
      requestMassWithoutWorship.value = false;
      donationWithoutWorship.value = false;

      update();
    }
  }

  doShareApp() {
    shareApp(
      AppConstants.APP_SHARE_MSG.replaceAll('{link}', shareAppLink).replaceAll('{info}', moreInfo),
      includeFile: GetPlatform.isAndroid ? true : false,
      filePath: Assets.imagesLogo,
    );
  }

  goToSignin() {
    Get.offAllNamed(Routes.SIGNIN);
  }

  Future<void> doLogout() async {
    // Mémoriser l'ID de l'utilisateur avant la déconnexion
    ParoisseController.prepareForLogout();

    // Effacer les données spécifiques à l'utilisateur dans DB
    DB.clearAllUserSpecificData();

    // Gérer la déconnexion dans le repository
    paroisseRepository.handleLogout();

    // Notifier le FavoriteController si disponible
    try {
      final favoriteController = Get.isRegistered<FavoriteController>() ? Get.find<FavoriteController>() : Get.put<FavoriteController>(FavoriteController(paroisseRepository: ParoisseRepository(ApiClientImpl())));
      favoriteController.handleLogout();
    } catch (e) {
      // Le contrôleur n'est pas disponible, rien à faire
      log('FavoriteController not available: $e');
    }

    // Effacer les tokens en secure storage. Bug latent corrigé : sans
    // ça, l'access/refresh restait dans le Keychain/EncryptedSharedPrefs
    // après un logout manuel et pouvait être réutilisé au boot suivant.
    await TokenStore.clear();
    // Dissocie l'External ID OneSignal du device : sans ca, l'alias resterait
    // attache et l'appareil (potentiellement partage) pourrait recevoir les
    // notifications ciblees de l'utilisateur deconnecte.
    await notificationService.logoutUser();
    DB.saveData(AppConstants.KEY_USER_LOG_INFOS, null);
    Get.deleteAll(force: false);
    isUserConnected.value = false;
    Get.offAllNamed(Routes.SIGNIN);
  }

  Future<void> performAppUpdate() async {
    log('==== perform Oremus Update ====');
    try {
      InAppUpdate.checkForUpdate().then((updateInfo) {
        if (updateInfo.updateAvailability ==
            UpdateAvailability.updateAvailable) {
          if (updateInfo.immediateUpdateAllowed) {
            // Perform immediate update
            showCustomDialog(Get.context!,
                message: 'label_update_app_available'.tr,
                positiveLabel: 'label_update'.tr, positiveCallBack: () {
              InAppUpdate.performImmediateUpdate().then((appUpdateResult) {
                if (appUpdateResult == AppUpdateResult.success) {
                  //App Update successful
                  showNotification(
                    message: 'label_update_app_successfully'.tr,
                    bgColor: colorGreenSemiLight,
                  );
                }
              });
            });
          } else if (updateInfo.flexibleUpdateAllowed) {
            //Perform flexible update
            InAppUpdate.startFlexibleUpdate().then((appUpdateResult) {
              if (appUpdateResult == AppUpdateResult.success) {
                //App Update successful
                InAppUpdate.completeFlexibleUpdate();
                showNotification(
                  message: 'label_update_app_successfully'.tr,
                  bgColor: colorGreenSemiLight,
                );
              }
            });
          }
        }
      }, onError: (error) {
        log('checkForUpdate Error performAppUpdate ${error.toString()}');
      });
    } catch (ex) {
      log('Catch Error performAppUpdate ${ex.toString()}');
    }
  }

  @override
  void onClose() {
    drawerReady = false;
    DeepLinkService.onHomeClosed();
    notificationService.deviceId.removeListener(_declareDeviceWhenAvailable);
    super.onClose();
  }

  doPerformAppUpdate() {
    log('==== Check Oremus Update ====');
    if (GetPlatform.isAndroid) {
      Timer(const Duration(seconds: 2), () {
        performAppUpdate();
      });
    }
  }
}

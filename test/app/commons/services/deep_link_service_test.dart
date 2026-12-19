import 'package:flutter_test/flutter_test.dart';
import 'package:oremusapp/app/commons/constants.dart';
import 'package:oremusapp/app/commons/services/deep_link_service.dart';

void main() {
  test('chaque page d\'accueil a un lien reconnu', () {
    const expected = {
      'https://oremus.ci/cathoquiz': AppConstants.CATHOQUIZ,
      'https://oremus.ci/rosaire': AppConstants.ROSAIRE,
      'https://oremus.ci/messe': AppConstants.REQUEST_MASS_WITHOUT_WORSHIP,
      'https://oremus.ci/lectures': AppConstants.MASS_READINGS,
      'https://oremus.ci/don': AppConstants.DONATION_WITHOUT_WORSHIP,
      'https://oremus.ci/prieres': AppConstants.PRAY,
      'https://oremus.ci/partager': AppConstants.SHARE_APP,
    };

    expected.forEach((url, menuCode) {
      expect(DeepLinkService.menuCodeFor(Uri.parse(url)), menuCode, reason: url);
    });
  });

  test('www et slash final sont reconnus', () {
    expect(
      DeepLinkService.menuCodeFor(Uri.parse('https://www.oremus.ci/rosaire/')),
      AppConstants.ROSAIRE,
    );
  });

  test('un lien de l\'accueil peut être ouvert sans quitter l\'app', () {
    expect(
      DeepLinkService.menuCodeFor(Uri.parse('https://oremus.ci/cathoquiz')),
      AppConstants.CATHOQUIZ,
    );
    expect(
      DeepLinkService.openInApp(Uri.parse('https://example.com/cathoquiz')),
      isFalse,
    );
  });

  test('un autre chemin ou un autre hôte est ignoré', () {
    expect(
      DeepLinkService.menuCodeFor(Uri.parse('https://oremus.ci/inconnu')),
      isNull,
    );
    expect(
      DeepLinkService.menuCodeFor(Uri.parse('https://prodeoquiz.com/cathoquiz')),
      isNull,
    );
    expect(
      DeepLinkService.menuCodeFor(Uri.parse('http://oremus.ci/cathoquiz')),
      isNull,
    );
  });
}

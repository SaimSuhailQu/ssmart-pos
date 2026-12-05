import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/widgets/logo_loading_screen.dart';

/// The startup loading screen (v2.7.69): the SS Mart logo centered on
/// the graphite screen base with a subtle loading indicator — and no
/// license UI of any kind. The license gate is bypassed on the owner
/// phone build (see main.dart), so startup never shows verifying,
/// trial, device-code, or lockout UI.
void main() {
  testWidgets('logo loading screen shows the logo and a subtle spinner',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: LogoLoadingScreen()),
    );

    final image = tester.widget<Image>(find.byType(Image));
    final asset = image.image as AssetImage;
    expect(asset.assetName, 'assets/images/ss_mart_logo.png');
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, GraphiteTheme.screenBase);
  });

  testWidgets('logo loading screen shows no license UI', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: LogoLoadingScreen()),
    );

    expect(
      find.textContaining(RegExp('license', caseSensitive: false)),
      findsNothing,
    );
    expect(
      find.textContaining(RegExp('trial', caseSensitive: false)),
      findsNothing,
    );
    expect(
      find.textContaining(RegExp('verifying', caseSensitive: false)),
      findsNothing,
    );
    expect(
      find.textContaining(RegExp('device code', caseSensitive: false)),
      findsNothing,
    );
  });
}

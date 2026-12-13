import 'package:flutter_test/flutter_test.dart';
import 'package:infra_assist/core/config/app_config.dart';
import 'package:infra_assist/main.dart';

void main() {
  testWidgets(
    'InfraAssistApp renders foundation title and configured API URL',
    (WidgetTester tester) async {
      final config = AppConfig.fromValues(
        supabaseUrl: 'https://example.supabase.co',
        supabasePublishableKey: 'sb_publishable_test_key',
        apiBaseUrl: 'http://localhost:8080',
      );

      await tester.pumpWidget(InfraAssistApp(config: config));

      expect(find.text('InfraAssist'), findsOneWidget);
      expect(find.text('InfraAssist Foundation Ready'), findsOneWidget);
      expect(find.text('API Target: http://localhost:8080'), findsOneWidget);
    },
  );
}

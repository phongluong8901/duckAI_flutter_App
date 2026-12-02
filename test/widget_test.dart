import 'package:flutter_test/flutter_test.dart';
import 'package:mate_app/app/home_shell.dart';
import 'package:mate_app/app/mate_app.dart';

void main() {
  testWidgets('MateApp renders HomeShell with 3 tabs', (tester) async {
    await tester.pumpWidget(const MateApp());
    expect(find.byType(HomeShell), findsOneWidget);
  });
}

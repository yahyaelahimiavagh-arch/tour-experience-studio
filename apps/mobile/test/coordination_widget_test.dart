// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/coordination/coordination_room.dart';
import 'package:tour_experience_studio/dev/coordination_panel.dart';
import 'package:tour_experience_studio/session/room_authority.dart';

void main() {
  testWidgets('director panel offers four local languages and RTL at enlarged text', (tester) async {
    final room = CoordinationRoom(RoomAuthority(), onChange: () {});
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MediaQuery(
      data: const MediaQueryData(size: Size(400, 800), textScaler: TextScaler.linear(1.5)),
      child: SingleChildScrollView(child: DirectorCoordinationPanel(room: room)),
    ))));
    expect(find.text('Group coordination'), findsOneWidget);
    await tester.tap(find.byType(DropdownButton<CoordinationLanguage>));
    await tester.pumpAndSettle();
    expect(find.text('Türkçe'), findsOneWidget);
    expect(find.text('العربية'), findsOneWidget);
    await tester.tap(find.text('فارسی').last);
    await tester.pumpAndSettle();
    final title = find.text('مدیریت گروه');
    expect(title, findsOneWidget);
    expect(Directionality.of(tester.element(title)), TextDirection.rtl);
    expect(tester.takeException(), isNull);
    room.close();
  });
}

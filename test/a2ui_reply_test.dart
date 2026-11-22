import 'package:designwear/presentation/widgets/a2ui_reply.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _button(String id, String say, String label) => {
  'id': id,
  'component': 'Button',
  'child': '${id}t',
  'action': {
    'event': {
      'name': 'choose',
      'context': {'text': say},
    },
  },
};

List<Map<String, Object?>> _sizes() => [
  {
    'version': '1.0',
    'createSurface': {
      'surfaceId': 'designbot',
      'catalogId':
          'https://a2ui.org/specification/v1_0/catalogs/basic/catalog.json',
    },
  },
  {
    'version': '1.0',
    'updateComponents': {
      'surfaceId': 'designbot',
      'components': [
        {
          'id': 'root',
          'component': 'Row',
          'children': ['m', 'l'],
        },
        _button('m', 'Size M', 'M'),
        {'id': 'mt', 'component': 'Text', 'text': 'M'},
        _button('l', 'Size L', 'L'),
        {'id': 'lt', 'component': 'Text', 'text': 'L'},
      ],
    },
  },
];

Widget _host(List<Map<String, Object?>> messages, ValueChanged<String> on) =>
    MaterialApp(
      home: Scaffold(
        body: A2uiReply(messages: messages, onChoose: on),
      ),
    );

void main() {
  testWidgets('draws the buttons and says what the tapped one stands for', (
    tester,
  ) async {
    final said = <String>[];
    await tester.pumpWidget(_host(_sizes(), said.add));
    await tester.pump();
    expect(find.byKey(const ValueKey('a2ui-reply')), findsOneWidget);
    expect(find.text('M'), findsOneWidget);
    await tester.tap(find.text('L'));
    await tester.pump();
    expect(said, ['Size L']);
  });

  testWidgets('shows nothing when the messages are not valid A2UI', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host([
        {'nonsense': true},
      ], (_) {}),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('a2ui-reply')), findsNothing);
  });
}

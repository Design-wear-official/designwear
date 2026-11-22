import 'package:a2ui_core/a2ui_core.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:a2ui_flutter/basic_catalog.dart';
import 'package:flutter/material.dart';

/// Buttons under a DesignBot answer, drawn from A2UI messages with the `a2ui_flutter` package.
///
/// This is a spike, and off unless the app is built with `--dart-define=A2UI=true`: the package is pre-1.0 and
/// changes often. The server has already checked the messages against a short list (text, rows, columns, cards and
/// buttons that only say something back); [A2uiReply] does not trust that and shows nothing if anything fails.
/// No link opener is given to the catalog, so a link in a reply can never open.
const a2uiEnabled = bool.fromEnvironment('A2UI');

class A2uiReply extends StatefulWidget {
  const A2uiReply({super.key, required this.messages, required this.onChoose});

  final List<Map<String, Object?>> messages;

  /// What the customer "said" by tapping: the button's text, sent as a normal chat message.
  final ValueChanged<String> onChoose;

  @override
  State<A2uiReply> createState() => _A2uiReplyState();
}

class _A2uiReplyState extends State<A2uiReply> {
  late final MessageProcessor<ComponentImplementation> _processor;
  SurfaceModel<ComponentImplementation>? _surface;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _processor = MessageProcessor<ComponentImplementation>(
      catalogs: [basicCatalog()],
    );
    _processor.model.onSurfaceCreated.subscribe((created) {
      if (mounted) setState(() => _surface = created);
    });
    _processor.model.onAction.subscribe((action) {
      final text = action.name == 'choose' ? action.context['text'] : null;
      if (text is String && text.trim().isNotEmpty) {
        widget.onChoose(text.trim());
      }
    });
    try {
      _processor.processMessages(widget.messages);
    } catch (_) {
      _failed = true; // draw nothing; the text of the answer is already there
    }
  }

  @override
  void dispose() {
    _processor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final surface = _surface;
    if (_failed || surface == null) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('a2ui-reply'),
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        type: MaterialType.transparency,
        child: A2uiSurface(key: ObjectKey(surface), surface: surface),
      ),
    );
  }
}

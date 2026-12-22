import 'package:material_ui/material_ui.dart';

import 'playback.dart';
import 'source_ui.dart';
import 'sources.dart';

class SourcePage extends StatelessWidget {
  const SourcePage(this.store, this.deck, {super.key});
  final SourceStore store;
  final Deck deck;

  @override
  Widget build(BuildContext context) =>
      SourcesSection(store: store, deck: deck);
}

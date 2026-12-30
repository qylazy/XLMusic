import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/mobile/library_collections.dart';
import 'package:xl_music/src/mobile/neon.dart';

void main() {
  testWidgets(
    'library shows six whole tabs or keeps the selected one beside More',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 740);
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      const labels = ['本地', '喜欢', '歌单', '专辑', '歌手', '最近'];
      var selected = labels.last;
      await t.pumpWidget(
        MaterialApp(
          theme: neonMobileTheme(Brightness.light),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => MobileLibrarySectionBar<String>(
                items: [
                  for (final label in labels)
                    MobileLibraryTabItem(
                      value: label,
                      label: label,
                      fullLabel: label,
                      icon: Icons.music_note,
                    ),
                ],
                selected: selected,
                onChanged: (value) => update(() => selected = value),
                moreTooltip: '更多',
                sheetTitle: '曲库分类',
              ),
            ),
          ),
        ),
      );
      final more = find.byKey(const ValueKey('mobile-library-sections-more'));
      for (final label in labels) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      expect(more, findsNothing);
      t.view.physicalSize = const Size(300, 640);
      t.platformDispatcher.textScaleFactorTestValue = 1.8;
      await t.pumpAndSettle();
      expect(find.text(selected).hitTestable(), findsOneWidget);
      expect(more, findsOneWidget);
      await t.tap(more);
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('歌手').last);
      await t.tap(find.text('歌手').last);
      await t.pumpAndSettle();
      expect(selected, '歌手');
      expect(find.text('歌手').hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow search controls reveal selected items without hijacking scroll',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(560, 640);
      t.platformDispatcher.textScaleFactorTestValue = 1.65;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.view.reset);
      const modes = ['Songs', 'Artists', 'Albums', 'Playlists'];
      const sources = [
        'All',
        'Local playlists',
        'Platform one',
        'Platform two',
      ];
      final selected = ValueNotifier(3);
      final outer = ScrollController(initialScrollOffset: 60);
      addTearDown(selected.dispose);
      addTearDown(outer.dispose);
      await t.pumpWidget(
        MaterialApp(
          theme: neonMobileTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              controller: outer,
              child: ValueListenableBuilder<int>(
                valueListenable: selected,
                builder: (_, i, _) => Column(
                  children: [
                    const SizedBox(height: 144),
                    NeonSegmentedControl<int>(
                      segments: [
                        for (final (index, label) in modes.indexed)
                          NeonSegment(value: index, label: label),
                      ],
                      selected: i,
                      onChanged: (value) => selected.value = value,
                    ),
                    NeonFilterChipBar<int>(
                      items: [
                        for (final (index, label) in sources.indexed)
                          NeonChipItem(value: index, label: label),
                      ],
                      selected: i,
                      onSelected: (value) => selected.value = value,
                    ),
                    const SizedBox(height: 720),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      t.view.physicalSize = const Size(320, 640);
      await t.pumpAndSettle();
      void visible(String text) {
        final label = find.text(text);
        expect(label.hitTestable(), findsOneWidget);
        expect(t.getRect(label).left, greaterThanOrEqualTo(0));
        expect(t.getRect(label).right, lessThanOrEqualTo(320));
      }

      visible('Playlists');
      visible('Platform two');
      expect(outer.offset, 60);
      final origin = Offset(42, t.getCenter(find.text('Playlists')).dy);
      for (var i = 0; i < 3; i++) {
        await t.dragFrom(origin, const Offset(232, 0));
        await t.pumpAndSettle();
      }
      visible('Songs');
      selected.value = 0;
      await t.pumpAndSettle();
      visible('Songs');
      visible('All');
      expect(outer.offset, 60);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('long consent remains scrollable with reachable actions', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(640, 320);
    t.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    t.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(t.view.reset);
    bool? confirmed;
    await t.pumpWidget(
      MaterialApp(
        theme: neonMobileTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                confirmed = await showNeonConfirmSheet(
                  context,
                  title: 'Remove the playlist “${'Late night ' * 6}”?',
                  message: 'The local files will be kept. ' * 12,
                  body: const Text('End of disclosure'),
                  confirmLabel: 'Remove',
                  cancelLabel: 'Keep',
                  destructive: true,
                  icon: Icons.delete_outline,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    expect(find.text('Keep').hitTestable(), findsOneWidget);
    await t.ensureVisible(find.text('End of disclosure'));
    await t.pumpAndSettle();
    expect(find.text('End of disclosure').hitTestable(), findsOneWidget);
    await t.tap(find.text('Keep'));
    await t.pumpAndSettle();
    expect(confirmed, isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('long setting values use a second line on small displays', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    t.platformDispatcher.textScaleFactorTestValue = 1.65;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: neonMobileTheme(Brightness.light),
        home: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(14),
            child: NeonListRow(
              icon: Icons.language,
              title: 'Interface language',
              valueText: 'Follow system',
              showChevron: true,
            ),
          ),
        ),
      ),
    );
    expect(
      t.getTopLeft(find.text('Follow system')).dy,
      greaterThan(t.getBottomLeft(find.text('Interface language')).dy),
    );
    expect(t.takeException(), isNull);
  });

  for (final bottom in [24.0, 48.0]) {
    testWidgets('dock respects a $bottom dp Android navigation inset', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 780);
      t.view.padding = FakeViewPadding(bottom: bottom);
      t.view.viewPadding = FakeViewPadding(bottom: bottom);
      addTearDown(t.view.reset);
      var selected = 0;
      var inset = 0.0;
      await t.pumpWidget(
        MaterialApp(
          theme: neonMobileTheme(Brightness.light),
          home: NeonAppScaffold(
            selectedIndex: selected,
            onSelectNav: (index) => selected = index,
            navItems: const [
              NeonNavItem(
                id: 'home',
                label: 'Home',
                icon: Icons.home_outlined,
                activeIcon: Icons.home,
              ),
              NeonNavItem(
                id: 'library',
                label: 'Library',
                icon: Icons.library_music,
                activeIcon: Icons.library_music_rounded,
              ),
            ],
            miniPlayer: const NeonFrostedSurface(
              blurSigma: 24,
              child: SizedBox(height: 58, child: Text('Player')),
            ),
            body: Builder(
              builder: (context) {
                inset = NeonDockInset.of(context);
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );
      final dock = find.byType(NeonBottomDock);
      final filters = find.descendant(
        of: find.byType(BackdropGroup),
        matching: find.byType(BackdropFilter),
      );
      expect(filters, findsNWidgets(2));
      expect(t.getBottomLeft(dock).dy, lessThanOrEqualTo(780 - bottom));
      expect(inset, greaterThan(bottom + 110));
      await t.tap(find.text('Library'));
      expect(selected, 1);
      t.view.viewInsets = const FakeViewPadding(bottom: 310);
      t.view.padding = FakeViewPadding.zero;
      await t.pumpAndSettle();
      expect(dock, findsNothing);
      expect(find.text('Player'), findsNothing);
      t.view.resetViewInsets();
      t.view.padding = FakeViewPadding(bottom: bottom);
      await t.pumpAndSettle();
      expect(dock, findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets(
    'closing an input sheet retains its controller until the route is removed',
    (t) async {
      final editor = TextEditingController();
      var released = false;
      await t.pumpWidget(
        MaterialApp(
          theme: neonMobileTheme(Brightness.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () async {
                  await showNeonSheet<void>(
                    context,
                    waitForDismissal: true,
                    builder: (sheet) =>
                        TextField(controller: editor, autofocus: true),
                  );
                  editor.dispose();
                  released = true;
                },
                child: const Text('Edit'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Edit'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Morning mix');
      Navigator.of(t.element(find.byType(TextField))).pop();
      await t.pump();
      expect(released, isFalse);
      t.view.viewInsets = const FakeViewPadding(bottom: 100);
      addTearDown(t.view.resetViewInsets);
      await t.pump(const Duration(milliseconds: 80));
      expect(released, isFalse);
      await t.pumpAndSettle();
      expect(released, isTrue);
      expect(t.takeException(), isNull);
    },
  );
}

// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/text/numbers.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/flap.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../ai/ui/ask_mail_panel.dart';
import '../../calendar/ui/calendar_view.dart';
import '../../discover/ui/discover_page.dart';
import '../../discover/ui/features.dart';
import '../../reader/ui/reader_pane.dart';
import '../../reader/ui/reader_toolbar.dart';
import '../../settings/ui/settings_page.dart';
import '../state/mail_controller.dart';
import '../state/mail_location.dart';
import 'message_list_pane.dart';
import 'offline_line.dart';
import 'search_field_controller.dart';
import 'selection_bar.dart';

/// The tabs of the phone layout, in the navigation bar's order.
enum PhoneTab {
  inbox('Inbox'),
  pins('Pins'),
  calendar('Calendar'),
  tools('Tools'),
  folders('Folders');

  const PhoneTab(this.label);

  final String label;
}

/// The phone layout: search at the top of the inbox, a navigation bar at
/// the bottom (Inbox, Pins, Calendar, Tools, Folders) and New message
/// above it. Tabs change with a fade-through ([TabFadeThrough]).
///
/// An open message, or a folder opened from the Folders tab, covers the
/// tab, and pages opened from a tab are pushed on top as elsewhere: the
/// bar shows on the tabs only. Back closes what covers a tab, then goes
/// from Pins, Calendar, Tools or Folders to the Inbox.
final class PhoneHome extends StatefulWidget {
  const PhoneHome({
    super.key,
    required this.controller,
    required this.searchFocus,
    required this.searchText,
    required this.onAddAccount,
    required this.folders,
  });

  final MailController controller;

  /// The search field's focus (the "/" shortcut, a pull at the top).
  final FocusNode searchFocus;

  /// The search field's words.
  final SearchFieldController searchText;

  /// The Folders tab: the sidebar, laid out for it.
  final Widget folders;
  final VoidCallback onAddAccount;

  @override
  State<PhoneHome> createState() => _PhoneHomeState();
}

final class _PhoneHomeState extends State<PhoneHome>
    with SingleTickerProviderStateMixin {
  MailController get _c => widget.controller;

  late PhoneTab _tab = _c.location.value is PinsLocation
      ? PhoneTab.pins
      : PhoneTab.inbox;

  /// How much of the search bar shows: 1 in view, 0 slid away.
  late final AnimationController _search = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1,
  );

  /// How far the list has scrolled one way since it last turned.
  double _drift = 0;

  /// How far the list has been pulled down past its top, in this drag.
  double _pull = 0;

  /// Pulled far enough to focus search: once per drag.
  bool _pulled = false;

  /// How far a pull at the top goes before search is focused.
  static const _pullToSearch = 64.0;

  @override
  void initState() {
    super.initState();
    _c.location.addListener(_followLocation);
    widget.searchFocus.addListener(_searching);
  }

  @override
  void dispose() {
    _c.location.removeListener(_followLocation);
    widget.searchFocus.removeListener(_searching);
    _search.dispose();
    super.dispose();
  }

  /// Places shown from elsewhere (a search from Settings, Pins from a
  /// shortcut) show on their own tab.
  void _followLocation() {
    final tab = switch (_c.location.value) {
      PinsLocation() => PhoneTab.pins,
      SearchLocation() => PhoneTab.inbox,
      // Also after a search that began in one.
      FolderLocation() => PhoneTab.folders,
      InboxLocation(accountId: null) when _tab == PhoneTab.pins =>
        PhoneTab.inbox,
      _ => _tab,
    };
    if (tab != _tab) setState(() => _tab = tab);
    // A new list starts at its top, search in view.
    _search.value = 1;
  }

  /// Search in view while typing in it (also after "/").
  void _searching() {
    if (widget.searchFocus.hasFocus) _search.value = 1;
  }

  /// What each tab shows when nothing covers it.
  static MailLocation _rootOf(PhoneTab tab) =>
      tab == PhoneTab.pins ? const PinsLocation() : const InboxLocation();

  /// Whether the tab is shown as it is (the bar is there), rather than a
  /// folder opened from it.
  bool _atRoot(MailLocation location) => switch (_tab) {
    PhoneTab.inbox =>
      location == const InboxLocation() || location is SearchLocation,
    PhoneTab.pins => location is PinsLocation,
    PhoneTab.calendar ||
    PhoneTab.tools ||
    PhoneTab.folders => location == const InboxLocation(),
  };

  void _select(PhoneTab tab) {
    widget.searchFocus.unfocus();
    setState(() => _tab = tab);
    final root = _rootOf(tab);
    // Inbox again while searching: back to the whole inbox.
    if (_c.location.value != root) _c.goTo(root);
    _search.value = 1;
  }

  void _back() {
    if (_c.selecting) {
      _c.clearSelection();
    } else if (_c.selected != null) {
      _c.closeMessage();
    } else if (_c.location.value is SearchLocation) {
      _c.clearSearch();
    } else if (!_atRoot(_c.location.value)) {
      _c.goTo(_rootOf(_tab));
    } else {
      _select(PhoneTab.inbox);
    }
  }

  void _hideSearch() {
    if (widget.searchFocus.hasFocus) return;
    // Screen readers move through the page; the bar stays put for them.
    if (MediaQuery.accessibleNavigationOf(context)) return;
    if (_search.status != AnimationStatus.reverse && _search.value > 0) {
      _search.reverse();
    }
  }

  void _showSearch() {
    if (_search.status != AnimationStatus.forward && _search.value < 1) {
      _search.forward();
    }
  }

  /// The search bar slides away while the list scrolls down and comes
  /// back as soon as it scrolls up; a pull down at the top focuses it.
  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    // The list's, not those of an answer above it.
    if (n.context?.findAncestorWidgetOfExactType<AskMailPanel>() != null) {
      return false;
    }
    final m = n.metrics;
    switch (n) {
      case ScrollStartNotification():
        _pull = 0;
        _pulled = false;
      case ScrollUpdateNotification(:final scrollDelta?):
        if (m.pixels <= m.minScrollExtent) {
          _drift = 0;
          _showSearch();
          // Bouncing scroll views (iOS) go past their top.
          if (n.dragDetails != null) _pulledBy(m.minScrollExtent - m.pixels);
          break;
        }
        if (scrollDelta.sign != _drift.sign) _drift = 0;
        _drift += scrollDelta;
        if (_drift > 24 && m.pixels > 56) {
          _hideSearch();
        } else if (_drift < -8) {
          _showSearch();
        }
      case OverscrollNotification(:final overscroll, dragDetails: _?)
          when overscroll < 0:
        _pull += -overscroll;
        _pulledBy(_pull);
      case _:
    }
    return false;
  }

  void _pulledBy(double distance) {
    if (_pulled || distance < _pullToSearch) return;
    _pulled = true;
    _search.value = 1;
    widget.searchFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _c.reader,
      _c.selection,
      _c.location,
      widget.searchFocus,
    ]),
    builder: (context, _) {
      final location = _c.location.value;
      final open = _c.selected != null;
      final selecting = _c.selecting;
      final atRoot = _atRoot(location);
      final reader = ReaderPane(
        controller: _c,
        showBack: true,
        toolbarAtBottom: true,
        replyBar: false,
      );
      final hub = atRoot && _tab == PhoneTab.calendar
          ? CalendarView(controller: _c)
          : atRoot && _tab == PhoneTab.tools
          ? ToolsHub(controller: _c, onAddAccount: widget.onAddAccount)
          : atRoot && _tab == PhoneTab.folders
          ? widget.folders
          : null;
      final Widget body;
      if (hub != null) {
        body = open
            ? reader
            : SafeArea(
                left: false,
                bottom: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OfflineLine(controller: _c),
                    Expanded(child: hub),
                  ],
                ),
              );
      } else {
        // The row grows into the message, and back; the list stays where
        // it was underneath.
        body = OpenTransition(
          message: _c.selected?.id,
          list: _list(search: atRoot && _tab == PhoneTab.inbox),
          reader: reader,
        );
      }
      final Widget? bottom;
      if (open) {
        bottom = _BottomBar(child: ReaderControls(controller: _c));
      } else if (selecting) {
        // The actions for what is selected take the bar's place.
        bottom = _BottomBar(child: MessageSelectionControls(controller: _c));
      } else if (atRoot) {
        bottom = _navigationBar();
      } else {
        bottom = null;
      }
      // Over the lists of mail, not while typing a search.
      final compose =
          !open &&
          !selecting &&
          !(atRoot &&
              (_tab == PhoneTab.calendar ||
                  _tab == PhoneTab.tools ||
                  _tab == PhoneTab.folders)) &&
          !widget.searchFocus.hasFocus;
      return PopScope(
        // From a search, back to where it began.
        canPop:
            !open &&
            !selecting &&
            atRoot &&
            location is! SearchLocation &&
            _tab == PhoneTab.inbox,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        // The headers set their own over this.
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: statusBarOn(Theme.of(context).brightness),
          child: Scaffold(
            // Every tab to every other: the same fade-through. The headers
            // run up behind the status bar.
            body: SafeArea(
              left: false,
              top: false,
              child: TabFadeThrough(tab: _tab, child: body),
            ),
            bottomNavigationBar: bottom,
            floatingActionButton: compose
                ? _ComposeButton(
                    tooltip: _c.services.settings.withKey('New message', 'C'),
                    onPressed: _c.compose,
                  )
                : null,
          ),
        ),
      );
    },
  );

  Widget _list({required bool search}) {
    final pane = MessageListPane(
      controller: _c,
      onCompose: null,
      searchFocus: widget.searchFocus,
      searchText: widget.searchText,
      controlsAtBottom: true,
      tabRoot: _rootOf(_tab),
      // Room for the floating New message button and its margins. Kept while
      // it is hidden too, so the list never shifts under the finger.
      endSpace: _ComposeButton.size + 2 * kFloatingActionButtonMargin,
      phoneSearch: search ? _slidingSearch() : null,
    );
    if (!search) return pane;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: ScrollConfiguration(
        behavior: _PullBehavior(ScrollConfiguration.of(context)),
        child: pane,
      ),
    );
  }

  Widget _slidingSearch() => ClipRect(
    child: AnimatedBuilder(
      animation: _search,
      builder: (context, child) => Align(
        alignment: Alignment.bottomCenter,
        heightFactor: Curves.easeOut.transform(_search.value),
        child: ExcludeSemantics(excluding: _search.value == 0, child: child),
      ),
      child: MessageSearchBar(
        controller: _c,
        searchFocus: widget.searchFocus,
        searchText: widget.searchText,
      ),
    ),
  );

  Widget _navigationBar() => ValueListenableBuilder(
    valueListenable: _c.counts,
    builder: (context, counts, _) {
      final unread = counts.inboxUnread;
      // The count keeps the full text size; only the labels are capped.
      final scaler = MediaQuery.textScalerOf(context);
      Widget inbox(IconData icon) => Badge(
        isLabelVisible: unread > 0,
        label: Text(
          capped(unread),
          textScaler: scaler,
          semanticsLabel: '$unread unread',
        ),
        child: Icon(icon),
      );
      final bar = NavigationBar(
        selectedIndex: _tab.index,
        onDestinationSelected: (i) => _select(PhoneTab.values[i]),
        destinations: [
          NavigationDestination(
            icon: inbox(AppIcons.inbox),
            selectedIcon: inbox(AppIcons.inboxOn),
            label: PhoneTab.inbox.label,
          ),
          NavigationDestination(
            icon: const Icon(AppIcons.pins),
            selectedIcon: const Icon(AppIcons.pinOn),
            label: PhoneTab.pins.label,
          ),
          NavigationDestination(
            icon: const Icon(AppIcons.calendar),
            selectedIcon: const Icon(AppIcons.calendarOn),
            label: PhoneTab.calendar.label,
            tooltip: 'Trips, appointments and events, by day',
          ),
          NavigationDestination(
            icon: const Icon(AppIcons.tools),
            selectedIcon: const Icon(AppIcons.toolsOn),
            label: PhoneTab.tools.label,
            tooltip: 'Found in your mail, and tools',
          ),
          NavigationDestination(
            icon: const Icon(AppIcons.folders),
            selectedIcon: const Icon(AppIcons.foldersOn),
            label: PhoneTab.folders.label,
          ),
        ],
      );
      return Stack(
        children: [
          LayoutBuilder(
            builder: (context, box) => MediaQuery.withClampedTextScaling(
              maxScaleFactor: _maxLabelScale(context, box.maxWidth),
              child: bar,
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(child: _TabEdge(selected: _tab.index)),
          ),
        ],
      );
    },
  );

  // The text scale at which the widest tab label still fits one line in
  // its slot (the bar itself stops at 1.3).
  static double _maxLabelScale(BuildContext context, double barWidth) {
    final style = NavigationBarTheme.of(context).labelTextStyle
        ?.resolve(const {WidgetState.selected});
    var widest = 0.0;
    for (final tab in PhoneTab.values) {
      final painter = TextPainter(
        text: TextSpan(text: tab.label, style: style),
        textDirection: Directionality.of(context),
      )..layout();
      widest = math.max(widest, painter.width);
      painter.dispose();
    }
    final slot =
        (barWidth - MediaQuery.paddingOf(context).horizontal) /
        PhoneTab.values.length;
    return math.max(1, slot / widest);
  }
}

/// The tab bar's top rule, with the flap's small V over the current tab.
final class _TabEdge extends StatelessWidget {
  const _TabEdge({required this.selected});

  final int selected;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Divider(height: 1, color: CitusTokens.of(context).input),
      // Inset like the bar's own destinations.
      SafeArea(
        top: false,
        bottom: false,
        child: Row(
          children: [
            for (final tab in PhoneTab.values)
              Expanded(
                child: Center(
                  child: tab.index == selected
                      ? SizedBox(
                          width: 18,
                          child: Flap(
                            color: Theme.of(context).colorScheme.primary,
                            depth: 8,
                          ),
                        )
                      : null,
                ),
              ),
          ],
        ),
      ),
    ],
  );
}

/// The app's scroll behaviour, except that the list can be pulled down
/// at its top even when it is short (to reach search).
final class _PullBehavior extends ScrollBehavior {
  const _PullBehavior(this.parent);

  final ScrollBehavior parent;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    final physics = parent.getScrollPhysics(context);
    final scrollable = context.widget;
    return scrollable is Scrollable &&
            axisDirectionToAxis(scrollable.axisDirection) == Axis.vertical
        ? AlwaysScrollableScrollPhysics(parent: physics)
        : physics;
  }

  @override
  Set<PointerDeviceKind> get dragDevices => parent.dragDevices;

  @override
  MultitouchDragStrategy getMultitouchDragStrategy(BuildContext context) =>
      parent.getMultitouchDragStrategy(context);

  @override
  Set<LogicalKeyboardKey> get pointerAxisModifiers =>
      parent.pointerAxisModifiers;

  @override
  TargetPlatform getPlatform(BuildContext context) =>
      parent.getPlatform(context);

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => parent.buildScrollbar(context, child, details);

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => parent.buildOverscrollIndicator(context, child, details);

  @override
  GestureVelocityTrackerBuilder velocityTrackerBuilder(BuildContext context) =>
      parent.velocityTrackerBuilder(context);

  @override
  bool shouldNotify(_PullBehavior oldDelegate) =>
      parent.shouldNotify(oldDelegate.parent);
}

/// New message, above the navigation bar: citrus, like the button it
/// replaces.
final class _ComposeButton extends StatelessWidget {
  const _ComposeButton({required this.tooltip, required this.onPressed});

  // Material's standard floating button.
  static const size = 56.0;

  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    // The accent button's colours, floating (it keeps its shadow).
    final (background, foreground) = CitusButton.colorsFor(
      Theme.of(context).colorScheme,
      CitusButtonVariant.accent,
    );
    return PressScale(
      child: FloatingActionButton(
        tooltip: tooltip,
        // No flight between pages (it also goes while one leaves).
        heroTag: null,
        backgroundColor: background,
        foregroundColor: foreground,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(
            Radius.circular(CitusTokens.radiusCard),
          ),
        ),
        onPressed: onPressed,
        child: const Icon(AppIcons.compose),
      ),
    );
  }
}

/// A bar at the bottom in the navigation bar's place (the open message's
/// actions, those for the selected messages), lifted above the keyboard.
final class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: Material(
      color: Theme.of(context).colorScheme.surface,
      // A top rule, as the navigation bar's.
      shape: Border(top: BorderSide(color: CitusTokens.of(context).input)),
      child: SafeArea(top: false, left: false, child: child),
    ),
  );
}

/// The phone's Tools tab: the pages the app puts together from your mail
/// ("Found in your mail") and the tools to tidy and check it (Clean up,
/// Privacy report, Files), each said in a sentence. The sidebar shows the
/// same two groups on a wider screen.
final class ToolsHub extends StatelessWidget {
  const ToolsHub({
    super.key,
    required this.controller,
    required this.onAddAccount,
  });

  final MailController controller;
  final VoidCallback onAddAccount;

  /// The groups on this tab, with the line under each title.
  static const sections = [
    (FeatureGroup.found, 'Put together from your emails, on this device.'),
    (FeatureGroup.tools, 'Tidy your mail and see who tracks it.'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final available = Features.available();
    return Material(
      color: ListColors.of(context).background,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 24),
        children: [
          for (final (i, (group, line)) in sections.indexed) ...[
            Padding(
              padding: EdgeInsets.fromLTRB(12, i == 0 ? 4 : 20, 12, 4),
              child: Semantics(
                header: true,
                child: Text(group.title, style: theme.textTheme.headlineSmall),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Text(
                line,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ),
            for (final f in available)
              if (f.group == group)
                ListTile(
                  key: ValueKey('tools-${f.id.name}'),
                  minVerticalPadding: 10,
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(
                        CitusTokens.radiusControl,
                      ),
                    ),
                    child: Icon(f.icon, color: colors.primary),
                  ),
                  title: Text(f.title),
                  subtitle: Text(f.sentence),
                  trailing: Icon(
                    AppIcons.chevron,
                    color: colors.onSurfaceVariant,
                  ),
                  onTap: () => f.open(context, controller),
                ),
          ],
          // Everything else the app does (Snooze, the Screener...).
          const SizedBox(height: 12),
          _pageRow(
            context,
            key: const ValueKey('tools-all-features'),
            icon: AppIcons.allFeatures,
            title: 'All features',
            page: (_) => DiscoverPage(controller: controller),
          ),
          _pageRow(
            context,
            key: const ValueKey('tools-settings'),
            icon: AppIcons.settings,
            title: 'Settings',
            page: (_) => SettingsPage(
              services: controller.services,
              controller: controller,
              onShowMail: controller.search,
              onAddAccount: onAddAccount,
            ),
          ),
        ],
      ),
    );
  }

  // Under the groups: a page with no sentence of its own.
  static Widget _pageRow(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required String title,
    required WidgetBuilder page,
  }) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      key: key,
      leading: SizedBox(width: 40, child: Icon(icon, color: colors.primary)),
      title: Text(title),
      trailing: Icon(AppIcons.chevron, color: colors.onSurfaceVariant),
      onTap: () =>
          Navigator.of(context).push(MaterialPageRoute<void>(builder: page)),
    );
  }
}

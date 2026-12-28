// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../accounts/ui/accounts_page.dart';
import '../../found/ui/appointments_page.dart';
import '../../found/ui/deliveries_page.dart';
import '../../found/ui/events_page.dart';
import '../../found/ui/subscriptions_page.dart';
import '../../found/ui/trips_page.dart';
import '../../organise/ui/privacy_report_page.dart';
import '../../organise/ui/sender_cleanup_page.dart';
import '../state/mail_controller.dart';
import '../state/sidebar_open_set.dart';
import 'sidebar_entries.dart';
import 'sidebar_fold.dart';

/// The id of "Found in your mail".
const _foundGroup = 'found';

/// The groups the phone shows on its Tools tab instead of the sidebar.
const _onToolsTab = {_foundGroup, 'tools'};

/// The pages below the accounts, in folding groups. Adding a page is
/// one line here (and one in features.dart, for the phone's Tools tab).
List<SidebarFeatureGroup> sidebarFeatureGroups(
  MailController controller, {
  required bool asTab,
}) => [
  for (final group in _featureGroups(controller))
    if (!asTab || !_onToolsTab.contains(group.id)) group,
];

List<SidebarFeatureGroup> _featureGroups(MailController controller) => [
  (
    id: _foundGroup,
    title: 'Found in your mail',
    pages: [
      (
        icon: AppIcons.subscriptions,
        label: 'Paid subscriptions',
        page: (_) => SubscriptionsPage(controller: controller),
      ),
      (
        icon: AppIcons.deliveries,
        label: 'Deliveries',
        page: (_) => DeliveriesPage(controller: controller),
      ),
      (
        icon: AppIcons.trips,
        label: 'Trips',
        page: (_) => TripsPage(controller: controller),
      ),
      (
        icon: AppIcons.appointments,
        label: 'Appointments',
        page: (_) => AppointmentsPage(controller: controller),
      ),
      (
        icon: AppIcons.events,
        label: 'Events',
        page: (_) => EventsPage(controller: controller),
      ),
      (
        icon: AppIcons.onlineAccounts,
        label: 'Website accounts',
        page: (_) => AccountsPage(controller: controller),
      ),
    ],
  ),
  (
    id: 'tools',
    title: 'Tools',
    pages: [
      (
        icon: AppIcons.cleanUp,
        label: 'Clean up',
        page: (_) => SenderCleanupPage(controller: controller),
      ),
      (
        icon: AppIcons.privacyReport,
        label: 'Privacy report',
        page: (_) => PrivacyReportPage(
          services: controller.services,
          onShowMail: controller.search,
        ),
      ),
    ],
  ),
];

/// A page the sidebar opens (Subscriptions, Clean up…).
typedef SidebarFeature = ({IconData icon, String label, WidgetBuilder page});

/// A folding group of pages, such as "Tools".
typedef SidebarFeatureGroup = ({
  String id,
  String title,
  List<SidebarFeature> pages,
});

/// Pages about your mail, apart from the places to read it: below the
/// accounts, under small muted headings, so they read as features, not
/// folders. Each group folds (folded at first; remembered).
final class SidebarFeaturePanel extends StatelessWidget {
  const SidebarFeaturePanel({
    super.key,
    required this.memory,
    required this.groups,
    required this.onOpen,
  });

  final SidebarOpenSet memory;
  final List<SidebarFeatureGroup> groups;
  final void Function(WidgetBuilder page) onOpen;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: CitusSpace.l),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in groups)
          SidebarFold(
            key: ValueKey('group-${group.id}'),
            memory: memory,
            id: group.id,
            header: (open, toggle) => SidebarFoldHeader(
              title: group.title,
              what: group.title,
              open: open,
              onToggle: toggle,
              heading: true,
            ),
            children: [
              for (final page in group.pages)
                SidebarEntry(
                  icon: page.icon,
                  label: page.label,
                  indent: 1,
                  onTap: () => onOpen(page.page),
                ),
            ],
          ),
      ],
    ),
  );
}

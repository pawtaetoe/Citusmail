# UI components

Citusmail's controls come from one small set of shared components in
`app/lib/src/core/widgets/ui/`, written in-house in the design language of
shadcn/ui (no package: see `tool/dependency_policy.txt`). One kind of
control has one look and one behaviour everywhere: a dropdown in Compose
is the same widget as a dropdown in Settings.

Import the barrel, not the parts:

```dart
import '../../../core/widgets/ui/ui.dart';
```

## Principles

- **Neutral surfaces, hairlines.** Controls sit on the page's surface
  with a 1px border (`outlineVariant`); fills are quiet greys. Lagoon
  (`CitusPalette.lagoon`, the theme's primary) is only for what acts:
  the main button, links, the checked filter. Citrus
  (`CitusPalette.citrus`) is only for what is time-sensitive, and for the
  one brand action, "New message".
- **One shape per role.** 8dp corners for controls, 6dp for what sits
  inside one (menu items, chips, badges), 10dp for menus and popovers
  (6 + their 4dp padding, so the corners run parallel), 12dp for cards
  and dialogs.
- **One height per density.** Controls are 36dp tall with a mouse
  (Linux, Windows, macOS) and 44dp on touch; on touch they also take
  taps over 48dp. Heights are minimums: text scaling grows them.
- **Feedback, not decoration.** A subtle wash under the pointer and while
  pressed; a 2dp focus ring (primary at 40%, 2dp clear of the control)
  for the keyboard only; no ripples with a mouse. Animations follow
  `CitusMotion` and stop when the system asks for less motion.
- **Muted secondary text.** Hints, descriptions, a select's chevron and
  menu shortcuts use `onSurfaceVariant`.

## Tokens

All in `CitusTokens` (`ui_tokens.dart`), a `ThemeExtension` built by
`CitusmailTheme` for its colours and the platform's density; read them
with `CitusTokens.of(context)`.

| Token | Mouse | Touch |
| --- | --- | --- |
| `height(sm / md / lg)` | 32 / 36 / 40 | 36 / 44 / 48 |
| `paddingX(sm / md / lg)` | 12 / 14 / 16 | 12 / 14 / 16 |
| `iconSize(sm / md / lg)` | 16 / 16 / 20 | 16 / 18 / 20 |
| `itemHeight` (menu item) | 32 | 48 |
| `tapTargetSize` | shrink-wrapped | padded to 48 |

| Token | Value |
| --- | --- |
| `radiusControl` / `radiusItem` / `radiusPopover` / `radiusCard` | 8 / 6 / 10 / 12 |
| `ringWidth` / `ringOffset` / `ring` | 2 / 2 / primary at 40% |
| `popoverPadding` / `itemPadding` | 4 / 8 × 12 |
| `border` / `input` | `outlineVariant` / a shade stronger |
| `muted` / `mutedForeground` | `surfaceContainer` / `onSurfaceVariant` |
| `hover` / `pressed` | `onSurface` at 6% / 10% (8% / 12% dark) |
| `popover` | white (light), `surfaceContainer` (dark) |
| `shadow` | a soft 16dp blur plus a 1dp contact shadow |

| Token | Where | Value |
| --- | --- | --- |
| `CitusSpace` (`xs`, `s`, `m`, …) | `core/theme/spacing.dart` | The gaps and paddings between things; use these, not literal numbers. |
| `StatusColors` | `core/theme/theme_extensions.dart`, `StatusColors.of(context)` | `success`, `warning`, `danger` with their `on…` colours, light and dark. `warning` is a tinted background with its text colour. The warning badge uses it. |

`CitusmailTheme` sets Material's own defaults (filled, outlined, text and
icon buttons, inputs, menus, popup menus, dropdown menus, chips,
dialogs, segmented buttons, switches) from the same tokens, so a Material
widget left anywhere still matches its shared counterpart.

## Components

| Component | Use it for | Notes |
| --- | --- | --- |
| `CitusButton` | Every button | Variants `primary` (the one main action), `secondary`, `outline` (actions among equals, dialog Cancel), `ghost` (toolbars), `destructive`, `link` (an inline action in a banner or line of text), `accent` (citrus: "New message"). Sizes `sm`, `md`, `lg`; `CitusButton.icon` for icon-only buttons (the tooltip is required: it is also the screen-reader label). `icon`, `trailingIcon`, `loading` (a spinner, taps ignored), `expand`, `flush` (a link lined up with the text above it), `compact` (a crowded toolbar on touch), `shape` (split buttons). Built on Material's buttons, so keyboard, semantics and long press work as usual. |
| `CitusSelect<T>` | Picking one value | A trigger with the value and a chevron, and a `CitusMenu` of `CitusSelectOption`s with the current one checked. `label` puts a form label above it; `variant: field` puts it in a text field's box with a floating label (forms of such fields); `ghost` drops the border (toolbars). `icon`, `hint`, `valueLabel`, `actions` (items after the options), `controller`, disabled when `onChanged` is null. Keyboard: Enter, Space or Down opens it on the current option; arrows, Enter, Escape. |
| `CitusSelectTrigger` | A menu that is a choice and actions at once | The select's face on its own, for a `CitusMenu` of your own items (the compose sign-off). |
| `CitusMenu`, `CitusMenuButton`, `CitusMenuItem`, `CitusMenuSeparator`, `CitusMenuLabel` | Every popover menu | `CitusMenuButton` is the "more" (⋮) button. Items take an `icon`, a `checked` state (a check mark at the end), a `description`, a `shortcut` hint, `destructive`. A right-click menu opens with `controller.open(position: …)`. |
| `CitusPopover` | A popover that is not a menu | The menu's panel (autocomplete suggestions). |
| `CitusInput` | A text field with a label above it | The theme gives every `TextField` the same box; `CitusInput` adds the label, a muted description and the error. |
| `CitusChip` | Small tokens | Removable (`onDeleted`: recipients, attachments), toggled (`selected` + `onSelected`: filters), or acting (`onPressed`: suggestions). `background` / `foreground` for a tone of its own (a risky attachment). |
| `CitusBadge` | A small label on a row or card | Tones `neutral`, `accent`, `warning`, `danger`, or a `tint`. Was `AppBadge`. |
| `CitusCard` | Cards | Hairline, 12dp corners, 16dp padding and 6dp margin unless given; `onTap`, `selected`, `muted`, `color`. |
| `CitusDialog`, `confirmDialog`, `noticeDialog` | Dialogs | Title, muted `description`, `content`, `actions` (main one last), at most `width` (512) wide; laid out as Material's AlertDialog, so moving one over is a rename. |
| `CitusSegmented<T>` | Two to four views of one list | A muted track with the chosen segment raised; `expand` to share the width. |
| `CitusSeparator` | A hairline | Across or down, with an optional label ("or"). |
| `CitusFocusRing` | A control of your own | The keyboard focus ring the components use. |
| `showNotice`, `showUndo`, `undoSnackBar` | Every snack bar (`core/widgets/motion/undo_snack_bar.dart`) | `messenger.showNotice(text)` for a plain notice, `messenger.showUndo(content:, onUndo:)` for one with Undo and its countdown ring. Both hide the one on screen and go away by themselves. Do not build a `SnackBar` in a feature (the exceptions are `mail_shell.dart` and `sender_cleanup_page.dart`). |
| `BusyIndicator` | A small spinner with a line of text | `core/widgets/busy_indicator.dart`; for in-page work such as signing in. Page and section loading use `SkeletonRows`. |
| `SectionTitle` | The title above a group of rows | `core/widgets/section_title.dart`; one style for the found pages and the privacy report. |
| `SkeletonRows` | A page or section while it loads | `core/widgets/skeleton_rows.dart`; in place of a spinner. |
| `EmptyState` | A page or list with nothing in it | `core/widgets/empty_state.dart`: icon, title and a line of help. |
| `CompactNotices` | Snack bars capped at 440dp and centred on windows 840dp or wider | `core/widgets/compact_notices.dart`; wraps the app in `app.dart`'s builder. |

Switches stay Material's `Switch` / `SwitchListTile` (all 25 are list
tiles in Settings); the theme gives them a lagoon track when on, a quiet
one when off and no outline. Plain `IconButton`s with a colour or size of
their own are themed as ghost icon buttons; new code uses
`CitusButton.icon`.

Writing a new screen: reach for these first. When something is missing,
add a variant or a parameter here rather than styling a Material widget
in place (`styleFrom` in a feature is a smell).

## Inventory (release 0.6.6)

What the app used before the shared components, grouped by role. Counts
are uses in `app/lib`.

| Role | Before | How they differed | Now |
| --- | --- | --- | --- |
| Pick one value | 9 `DropdownButton` (8 files), 3 `DropdownButtonFormField` (2), 2 `DropdownMenu` (1) | Compose's From was a bare underline-less dropdown with a Material caret; Settings rows had the same with other paddings; the sign-offs page wrapped one in an `InputDecorator`; AI settings and setup used outlined form fields with floating labels; the menus were Material's dropdown routes (48dp items, no border). | `CitusSelect` everywhere; the two model pickers that also take a typed model id stay `DropdownMenu` (a combobox), themed with the menu tokens. |
| Popover menus | 14 `PopupMenuButton` (12 files), 1 `showMenu` | Items were plain `Text`, `ListTile`s or ad-hoc `Row`s with 20dp icons and 12dp gaps, so heights and insets varied; the compose sign-off menu used `CheckedPopupMenuItem` with a leading check, other menus none. | `CitusMenu` / `CitusMenuButton`; the message row's right-click menu too. |
| Buttons | 77 `FilledButton` (36 files), 28 `OutlinedButton` (16), 156 `TextButton` (60), 27 `styleFrom` overrides (14 files) | 44dp everywhere with 10dp corners for filled and outlined, 8dp for text buttons; overrides for compact, flush, destructive (`FilledButton.styleFrom(backgroundColor: error)`), split Send, the citrus compose button, and the reader's narrow bar. | `CitusButton` (variants and sizes cover each override); no `styleFrom` left in features but the sidebar account button (sized to its rows). |
| Icon buttons | 64 `IconButton` (30 files) | Circular, 40–48dp, 24dp glyphs; compose shrank them with `VisualDensity.compact`. | `CitusButton.icon` where plain; the theme makes the rest rounded squares at control height. |
| Text fields | 30 `TextField` (20), 6 `TextFormField` (1), 18 `OutlineInputBorder` overrides (8) | Filled grey boxes with 10dp corners, a 2dp primary border on focus; some fields re-declared `OutlineInputBorder()` or a radius. | One input decoration theme (white box, 1px input border, 8dp corners, as tall as a button); overrides removed. Compose's header fields stay borderless (`ComposeFieldRow`). |
| Chips | 3 `InputChip`, 3 `FilterChip`, 1 `ChoiceChip`, 5 `ActionChip` | Material chips: 8dp corners, 32dp tall, dense on compose only; a `PopupMenuButton` wrapping an `IgnorePointer` chip for "Translate". | `CitusChip`. |
| Segmented | 3 `SegmentedButton` | Outlined pills with a tinted selection. | `CitusSegmented`. |
| Cards | 30 `Card` (18 files) | Paddings of 14–18dp, margins of 4–8dp; the Screener card replaced the border with none or a 2dp primary one and 10dp corners. | `CitusCard`. |
| Dialogs | 41 `AlertDialog` (30 files), `confirmDialog` | 20dp corners; each set its width with a `SizedBox` or `ConstrainedBox` (420–480); Cancel a text button, the main action filled, the destructive one re-styled in place. | `CitusDialog` (512dp unless given, `description`, outline Cancel; the content scrolls when the window is short); `confirmDialog` and `noticeDialog` built on it. |
| Badges | 19 `AppBadge` (10 files) | Already shared. | `CitusBadge`. |
| One-off buttons | the compose sign-off (`Container` in a `PopupMenuButton`), "Not right?" (`Padding` + `Text` in a `PopupMenuButton`), 22 `InkWell`s (16 files) | Filled grey blocks or bare text that acted as buttons. | The two buttons are a `CitusSelectTrigger` and a link `CitusButton`; the `InkWell`s are whole rows and cards (list rows, the sidebar), kept. |
| Switches | 25 `SwitchListTile` (5 files) | Material 3 switches with an outlined track. | Themed (no outline, lagoon track). |

### Compose

The header lines share one grid (`ComposeFieldRow`): a 56dp column of
muted labels and the fields after it, each line as tall as a control plus
4dp, so From and To start on the same left edge and have the same height.
From is a small outline `CitusSelect`; recipients are `CitusChip`s
centred on the same lines; the sign-off is a small `CitusSelectTrigger`
over a `CitusMenu`, so the three read as one family.

### Kept on purpose

- The calendar's day cells and the items listed in them (wide windows)
  stay their own `InkWell`s: they are the grid, not controls. Its fold
  button keeps a Material `IconButton` for its turning chevron.
- The phone's floating "New message" stays a `FloatingActionButton` (it
  floats, with a shadow) in the accent button's colours
  (`CitusButton.colorsFor`) and card corners.
- Whole list rows and cards that open something (`ListTile`, `InkWell`)
  are not buttons and keep their own shapes.

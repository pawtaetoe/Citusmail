# Citusmail design brief: "Post"

**Idea.** Mail as post: every sender is a stamp, every message a letter under an envelope flap, and the app says plainly where a letter came from and what it kept from the sender. Behaviour, navigation and gestures stay the platform's; this brief decides the look. Drawing and previews: `docs/agent/design/citusmail-post.figcraft`, `post-*.png`.

## Type
- **IBM Plex Sans** (bundled; SIL OFL 1.1) for everything: 400 body, 500 read names, 600 headings and buttons, 700 unread names and the bold domain. Body 16, secondary 14 at the smallest, titles 20 to 26.
- **IBM Plex Sans Condensed** (same family and licence; files to add) only for times, dates and stamp initials. Never for sentences.
- Text scales with the system setting to 200% with nothing clipped. A row whose text column gets too narrow stacks: stamp and time first, then name (2 lines), subject (2 lines), preview (1 line).

## Colour (light / dark; the palette is unchanged)
- **Paper** `#F4F2EC` / `#1D2321` behind lists. **Surface** `#FCFBF8` / `#171C1B` for bars and menus. **Letter** `#FFFFFF` / `#121615` behind a message. **Envelope** `#E6E2D9` / `#2A312E` for the message header. **Ink** `#1B1A17` / `#ECEAE4`, **muted ink** `#4A4842` / `#A9A79F`, **outline** `#7D7B73` / `#83857F`.
- **Spruce** `#15332E` / `#1C3E37` is the chrome: phone header and desktop sidebar, with white text.
- **Lagoon** `#0F7A69` / `#5DCAB4` strictly for what you can act on (buttons, links, the open row, the current tab) and unread marks; its container `#D6EFE7` / `#1C3E37` for the open row and the provenance panel.
- **Citrus** `#F4B740` with text `#2B1D00`, strictly for what is time-sensitive: new-mail counts, "today", "in 2 days" and the New message button. Nothing else, ever.
- **Status** keeps the present danger, warning and success pairs, always with an icon and words. The pin keeps its red, and appears on the Pinned heading only.
- **Checked contrast (WCAG, by script, light / dark).** Ink on paper 15.5 / 13.3, on envelope 13.5 / 11.1, on letter 17.4 / 14.3, on lagoon container 14.4 / 9.7. Muted ink on paper 8.2 / 6.6, on envelope 7.1 / 5.5, on lagoon container 7.6 / 4.9. Lagoon on paper 4.7 / 8.0; on its container 4.3 / 5.9, so there it colours icons only and links use the container's own text colour (11.6 / 9.3). White on spruce 13.6 / 9.7, muted 7.7 / 6.7. Citrus text 9.1. Flap line on letter 4.2 / 4.6. Pin red on paper 3.5 / 4.1 (icon). White initials on the eight stamp hues 5.1 to 6.6.
- **By script.** Stamp initials in a script Plex lacks (Chinese, Japanese, Korean, Arabic, Hebrew, Thai, Devanagari and others) fall back to the system face in bold, white on the same hues (5.1 or more); list and message text in any script is ink or muted ink on the surfaces above. Stamp hues against the dark background are only 1.8 to 3.1, so a stamp never carries meaning alone.

## Shape and depth
- Radius 10 for rows, fields and buttons, 12 for cards and the panel, 20 for dialogs and sheets, 6 for menu items. Stamps and flaps have square corners.
- Flat. No shadows except the floating New message button and overlays. No rules between rows; space and section headings separate them.
- Targets 44 or more. Spacing on the present 4, 8, 12, 16, 24, 32 scale.

## Icons
- **Phosphor, Regular weight** (MIT), vendored as a subset and reached only through the app's icon map. 20 in rows and controls, 24 in bars. The Fill weight only for an "on" state (pinned), never for decoration. Every icon-only button has a tooltip and a label.

## Signature
- **Stamp** (replaces the round avatar everywhere a sender is shown). Upright, 5:6, about 2.5 em wide (40 x 48 beside 16 px text), growing with text to 1.4 times and no further. Real perforation: half-round notches cut from all four edges, about a seventh of the width apart, so it works on any background. A 1 px white frame at 40% sits an eighth in. Initials white, Condensed Bold, about 0.42 of the width, scaled down to stay inside the frame.
  - **Initials:** first character (whole grapheme) of the first and last word of the name, upper-cased where the script has case; one-word and unspaced names (most Chinese, Japanese and Korean names) give one character; no usable name gives the first letter of the address, then "?". Never more than two.
  - **Colour:** one of the eight present hues, chosen from the address so it never changes, the same in light and dark.
  - **Pictures:** none. The app never downloads a sender's picture, since that would tell a third party who you read. There is no picture variant.
  - The name always stands beside the stamp, and screen readers skip the stamp.
- **Flap.** A shallow V closes the phone header (spruce over paper, 16 deep) and the message header (envelope over letter, about 22 deep on a phone and 28 on desktop, with a 1.5 px outline-coloured line along its edge). The current tab's small V notch is the same shape. The desktop sidebar and list have no flap.
- **Provenance panel** (the privacy notice; a lagoon-container card at the top of the letter, icon, bold fact, muted detail; hidden lines are left out, not greyed). In order:
  - **From:** the full address, local part muted, registrable domain bold. Then exactly one of: "Verified by your mail server" with the shield icon, when the server's result confirms the domain and the message has no warning; the same words without the shield when a warning banner is showing; "Your mail server couldn't confirm this came from {domain}" with a warning icon in the caution or danger colours, when the app holds that finding (the banner keeps the reason); "Not verified. No check from your mail server confirms {domain}" in muted ink with no icon colour, when there is neither (this covers a server that sent no result and one the app has not yet learned to recognise, which the data cannot tell apart). Verified speaks of the domain only: never "safe", "trusted", "secure" or a tick.
  - **Trackers:** "{n} trackers blocked" and up to two hosts, then "and others". **Images:** "{n} images held back", why, and the links Load images, Always from this sender (verified senders only) and Image settings; if the message may be a scam, the present sentence and no Load. **Links:** "{n} links carry tracking tags" and "The tags come off when you open a link." **Read receipt:** the present sentence, when one was asked for.

## States
- **Empty:** a blank stamp (grey, outlined, the view's icon), one sentence, one hint, at most one action; present wording stays. No results in search is the same with the search icon.
- **Search:** the field sits in the spruce header on phones (white at 12%) and is outlined on desktop; filters are chips on paper below. A pinned message found outside Pinned shows the pin beside its name.
- **Selection:** the row takes the lagoon container and its stamp turns to a lagoon stamp with a check; the selection bar replaces the header and the New message button steps aside.
- **Swipe actions:** the row slides whole over the present swipe colours; each side shows icon and word (Archive, Read or Unread, Trash).
- **Dialogs and sheets:** surface, radius 20, no flap or stamp ornament; one filled lagoon action, destructive ones in danger with the verb spelt out. **Menus and popovers:** surface, 1 px outline, items radius 6 and 44 tall on touch; the current item has a check, not only colour.
- **Offline:** one muted line with an icon under the header, as now. Never citrus, never red. **Errors:** said where they happened, in the warning or danger pair with an icon, what to do and "Try again"; a failed message keeps its envelope.
- **Focus:** a 2 px ring with a 2 px gap on keyboard focus, full-strength lagoon on paper (4.7 / 8.0) and white on spruce; rows get the inset ring. Never removed.

## Motion and voice
- Short and interruptible (150 to 250 ms), nothing moves under reduced motion; the flap and stamps do not animate.
- Plain sentences that say what happened and what the app did ("4 images held back"). Counts before claims. No exclamation marks, no praise for an empty inbox.

## Never
- Citrus for decoration, or lagoon on something that cannot be pressed. A stamp, colour or icon as the only cue. A claim about a sender that the mail server's result does not support.
- Round avatars, downloaded sender pictures, mono type in the panel, rules between rows, more than two signature devices on one screen, a flap on dialogs.

## Open
- **New message on phones:** floating above the tab bar, with the list given end space of the button's height plus its margins so the last row always scrolls clear. Recommended over docking it in the tab bar, which crowds five tabs at 320 wide. A row still passes under it mid-scroll.
- **Fold the panel after first read:** recommended, to the address, the verification line and one summary line, keeping Load images.
- **Dark header flap:** spruce on dark paper is 1.4:1. Recommended: keep as drawn, and add the outline line there too if it is lost on a real screen.
- **Tab labels at 200% text:** five labels cannot double at 320 wide. Recommended: let them grow to about 1.3 times and rely on the icon above.
- **Sender pictures (address book, BIMI):** recommended no; if ever added, only from pictures already on the device, filling the stamp inside its perforation.

# Design system

IronGuard's look is **original**. It borrows the *qualities* of playful learning apps (bright colours, chunky tactile buttons, a friendly mascot, small celebrations), but it reuses no shapes, characters, colours or assets from any of them. Preview it in `design/board.html`, which you can open in any browser. Every asset is regenerated with `python design/tools/make_assets.py`.

## Voice

- Warm, direct and never shaming. A slip is "a hard moment", never "failure". Coral (red) is for **technical** failures only.
- Honest. "Blocking", "Active, not yet verified" or "Couldn't verify" — never "fully protected".
- Short. The longest button label is 3 words in English; Latvian and Russian labels are checked for truncation in the String Catalog.

## Tokens (`IronGuardKit/Sources/DesignSystem/Tokens.swift`)

| Token | Light | Dark | Use |
|---|---|---|---|
| canvas | `#FBF7F0` | `#0E1420` | Background (warm paper / midnight) |
| surface | `#FFFFFF` | `#172033` | Cards |
| ink / inkMuted | `#18202E` / `#5B6475` | `#F4F1EA` / `#A9B2C3` | Text |
| guardTeal / guardTealDeep | `#0E8F7E` / `#0A6B5F` | `#3CCFB7` / `#1E9C88` | **Verified** protection, primary action, 3D button side |
| indigo | `#3D4FC4` | `#8C9BFF` | **Active** state, links |
| amber / amberFill | `#B86A00` / `#FFE3B3` | `#FFB547` / `#4A3410` | **Needs action**, gaps |
| coral | `#C2412D` | `#FF7A66` | **Failed** (technical) |
| gold | `#C08A12` | `#F2C14E` | Savings, milestones |
| foxOrange / foxCream / steel | `#E8793A` / `#FFF1DD` / `#7C8BA6` | lighter | Ferro |

Text colours on canvas and surface meet WCAG AA (4.5:1). Amber text uses the darker light-mode shade for that reason.

Spacing is 4, 8, 12, 16, 24 and 32. Corner radius is chip 10, button 18, card 22 and sheet 30. Type is SF Pro Rounded for display and numbers (tabular digits), and the system body font for reading. Everything scales with Dynamic Type.

Motion uses springs: `press` (0.22 s), `settle`, `segmentLock` (the shield ring segments lock in one after another, 0.14 s apart) and `breathe`. With **Reduce Motion** on, animations are replaced by cross-fades or removed. Haptics accompany locking, each layer locking in, and milestones.

## Components (`Components.swift`)

| Component | Notes |
|---|---|
| `LockButton` | Large round 3D button that presses down 6 pt. A tap opens lock setup (duration, layers, commitment, consent); it never locks instantly. Haptics. Its title and subtitle are read by VoiceOver. |
| `ChunkyButtonStyle` | Primary and secondary 3D buttons with at least 44 pt hit area |
| `ShieldRings` | One ring segment per layer, coloured by health |
| `ProgressRing`, `StatTile`, `IGCard`, `StatusPill` | `StatusPill.Kind` is `verified`, `active`, `confirmed`, `action`, `failed`, `unsupported` or `unknown`. It always shows an icon as well as colour, so it doesn't rely on colour alone. |
| `EmptyStateView`, `Skeleton`, `MilestoneMedal` | Loading, empty and celebration states |

## Icons (`Icons.swift`)

The app has 27 original stroke icons on a 24-pt grid with a 2-pt rounded stroke: lock, unlockClock, checkShield, pulse, handCheck, wrench, alert, slash, question, globe, dns, appGrid, safari, people, piggy, flag, flame, calendar, leaf, backup, key, card, bell, sparkle, chart, plus and minus. SF Symbols are used only for system chrome such as tab bars.

## Ferro, the mascot (`Mascot.swift`, `design/mascot/*.svg`)

Ferro is a small, round fox-like sentinel with a steel brow guard and a keyhole shield. It is drawn in code on a 200×200 grid, so no bitmaps are needed, and the SVGs are generated from the same geometry.

| Mood | Shown when |
|---|---|
| welcome | onboarding, first launch |
| preparing | setting up, permissions pending |
| activating | a lock is being applied (shield raised) |
| protected | all required layers are verified |
| celebrating | a milestone, a goal reached, a lock completed |
| concerned | a layer failed, needs action, or the profile is about to expire |
| calm | breathing tool, journal |
| resting | no lock active |

The mood is chosen by `MascotMessage.pick` from real state only. Sparkles are placed at fixed positions, and achievements are **deterministic**: no random rewards, loot or streak-freeze purchases.

## App icon

Ferro's head on a teal gradient. Light, dark and tinted 1024-pixel variants are in `Assets.xcassets/AppIcon.appiconset`, and the SVG master is in `design/app-icon/`.

## Accessibility checklist

- Every control has a VoiceOver label. Decorative images are hidden, and Ferro has a label for each mood.
- Text uses Dynamic Type styles. Layouts at the largest accessibility sizes (AX3 to AX5) still need checking on a device; this is listed in KNOWN_LIMITATIONS.
- State is never shown by colour alone: pills carry an icon and text.
- Reduce Motion is respected: the mascot's breathing, blinking and button springs switch off. Touch targets are at least 44 pt.
- Localised for en, lv and ru. Amounts use the locale's number format, with EUR as the default currency.

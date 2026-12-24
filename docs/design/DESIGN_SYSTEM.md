# CampusCore design system v9

Source of truth: `design/tokens.json`. Generated: `design/tokens.css`, `packages/ui_kit/lib/src/tokens.g.dart`, `docs/design/TOKENS_CONTRAST.md`. Build with `python3 tools/build_tokens.py`. Never hand-edit generated files.

## Principles
1. **Calm and clear.** A school office is busy. Quiet surfaces, one strong action per view.
2. **Trust shown, not claimed.** Sync, offline and audit state is always visible.
3. **Bilingual from the start.** Layouts mirror for Urdu; no icon or spacing assumes left-to-right.
4. **Touch first.** 44 px minimum targets, 48 px preferred on mobile.
5. **Tenant colour is a guest.** School brand colours replace the primary only after a contrast check.

## Colour
Palettes: emerald (brand), gold (accent), neutral, sapphire (info and links), plus status families. Semantic tokens map palette steps to roles and have a light and a dark set.

| Role | Light | Use |
|---|---|---|
| bg.canvas | neutral.50 `#F5F7F5` | Page background |
| bg.surface | neutral.0 `#FFFFFF` | Cards, inputs |
| bg.brand | emerald.700 `#0B6B58` | Primary buttons, active nav |
| text.primary | neutral.900 `#0D1F1B` | Body |
| text.secondary | neutral.600 `#4B5C55` | Supporting text |
| border.strong | neutral.500 `#667870` | Input borders (3:1 non-text) |
| status.* | success, warning, danger, info, restricted | Chips, banners; never colour alone, always with text or icon |

Contrast gate: text 4.5:1, large text 3:1, non-text 3:1. 32 checks run in `build_tokens.py` and fail the build on regression.

## Type
Inter for Latin, JetBrains Mono for codes. Urdu: Noto Nastaliq Urdu with Naskh and Sans Arabic fallbacks, line height 2.0, minimum 15 px. Scale (px / line / weight): display 36/1.12/700, h1 30, h2 24, h3 18, title 16, body 14/1.55, small 12.5, label 12/600, caption 11, numeric 26. Font files are not bundled; license and add them in `assets/fonts` before release.

## Space, radius, elevation, motion
Space steps 0,4,8,12,16,20,24,32,40,48,64,80,96. Radius xs 4, sm 8, md 12, lg 16, xl 20, pill. Three elevations. Motion 120/180/240 ms with one easing; all motion becomes 0 ms when the OS asks for reduced motion.

## Breakpoints and layout
compact 0, medium 600, expanded 1024, large 1440. Sidebar 264 px (76 collapsed), content max 1680, gutter 24. Below 900 px the sidebar becomes a drawer.

## Components
Button (primary, secondary, ghost, danger; 44 px), icon button, input, select, segmented control, tabs, chip, banner, card, KPI card, table (sticky header, tabular numbers), list row, avatar, progress bar, timeline, empty state, skeleton, ID card, phone frame, attendance toggle. Reference implementation: `design/prototype/components.css`.

## Required states
Every data view: loading (skeleton), empty (icon, one sentence, one action), error (what failed, retry), offline (cached data with age), denied (what role is needed), conflict (review card).

## Icons
70 custom icons on a 24 px grid, 1.75 px stroke, round caps. Sprite `design/icons/sprite.svg`, source `design/icons/svg`, index `icons.json`. Rebuild with `python3 tools/build_icons.py`.

## Tenant branding
A brand version holds name (Latin and Urdu), logo, primary colour and receipt/ID footer. Publishing runs the contrast gate against surface and inverse text. Only tenant-visible surfaces change; the Console and platform chrome stay CampusCore.

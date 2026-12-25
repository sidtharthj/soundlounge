# Design system

Main impression: a well-made physical portable player from about 1980-2004 with a large rotating wheel.
Secondary flavour only: a handheld-console dot screen (pixel type, 4-tone art, stepped motion).
If a screenshot reads as "retro game" before "music player", it is wrong.

## Object
- The app IS the device. Portrait: screen on top (about 52% of height), wheel below. Wide (width > height * 1.15):
  screen left, wheel right, like a landscape handheld. Must work from 260x400 to 1600x1000 with no overflow.
- On the desktop it starts within a quarter of the screen. Below 360x640 everything shrinks except YouTube's picture
  (at least 200x200), and the wheel makes room for it.
- Light comes from top-left. Shell: a two-stop gradient, one light edge, one shadow edge. No glass, no blur, no glow.
- Screen is recessed: dark bezel, inner shadow at the top, very faint 3px dot grid (max 5% opacity).
- Wheel: brushed-metal ring with fine radial lines and a visible index notch that rotates with the finger.
  Centre button is the accent. Ring carries four printed controls: top MENU, left previous, right next, bottom play/pause.

## Skins (shell / shell shadow / wheel / accent / screen bg / screen ink)
- Field Blue (default): #3D5A94 / #2A4172 / #C9CDD3 / #F0672A / #D9DECB / #1E2A25
- Putty:   #CFC8B8 / #A9A18F / #EFECE4 / #C23B2E / #D6DCC8 / #23291F
- Tomato:  #C8412F / #962C1F / #E6DED0 / #F2B632 / #E3DDC8 / #2B1E1A
- Night:   #2A2D33 / #1B1D22 / #4A4E57 / #E8794A / #20261F / #C5D3AE  (light ink on dark screen)
The screen uses exactly four tones derived by mixing bg and ink at 0, 33, 66 and 100%. The accent may appear on
screen ONLY for the playing marker and record/tape state. Text is always 100% ink, or 66%+ if contrast is >= 4.5:1.

## Type
- Pixel face for menu rows, headings, clock, numbers: Pixelify Sans (bundled, OFL). Rows 20-22, now-playing title 24-26.
- Reading face for artist lines, notes, help and errors: Atkinson Hyperlegible (bundled, OFL). Never below 14.
- Titles in other scripts must fall back to system fonts, never boxes.
- Sentence case. Only the wheel's MENU print is capitals.

## Screen layout
- Status strip: screen title left; playing glyph and time right. Rows are full width, 44px or taller; selected row inverts
  (ink background, bg text), and sub-menus show a chevron.
- Now playing: dot-art cover, title (marquee if long), artist, progress as a stepped bar with elapsed / remaining.
- Mixtape: a drawn cassette, label colour and name, with the two reels sized by tape used.

## Motion
- Screen changes slide in 6 discrete steps over 160 ms. Selection moves instantly. The wheel follows the finger 1:1.
- Reels turn while playing. Honour reduced motion: no slide, marquee or reels.

## Input
- Wheel: 24 detents per turn. Faster spinning accelerates lists of more than 30 rows. Haptic tick on Android; soft click sound optional.
- MENU = back; long-press MENU = home. Centre = select. On Now playing, wheel = volume; centre toggles to seek.
- Keyboard: arrows up/down = wheel, Enter = select, Esc/Backspace = back, Space = play/pause, Left/Right = previous/next, / = search.
- Mouse wheel over the device = wheel. Rows are directly tappable. Text entry uses the real keyboard.
- All controls have semantics labels and 44px targets; the wheel exposes increase/decrease.

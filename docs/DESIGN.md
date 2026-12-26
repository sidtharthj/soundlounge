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

## Logo
A slender player standing upright, 0.6 times as wide as high: steel rim, blue front, P and L in Pixelify Sans on the screen above a
small level meter, metal wheel, orange button. Alone on Windows, on a cream plate on Android and the Mac. Up to 32 px it has fewer and
larger parts; at 16 px the letters are set dot by dot. Drawn by `app/assets/icon/make_icon.py`, no artwork of anybody else.

## Skins (shell / shell shadow / wheel / accent / screen bg / screen ink)
- Field Blue (default): #3D5A94 / #2A4172 / #C9CDD3 / #F0672A / #D9DECB / #1E2A25
- Putty:   #CFC8B8 / #A9A18F / #EFECE4 / #C23B2E / #D6DCC8 / #23291F
- Tomato:  #C8412F / #962C1F / #E6DED0 / #F2B632 / #E3DDC8 / #2B1E1A
- Night:   #2A2D33 / #1B1D22 / #4A4E57 / #E8794A / #20261F / #C5D3AE  (light ink on dark screen)
- Tuxedo: #1A1B1E / #0C0D0F / #34373C / #C9CED5 / #14171A / #D9DEE3
- Sailor: #1F5DB8 / #153F82 / #F2F4F7 / #FFFFFF / #123056 / #F1F6FC
The screen uses exactly four tones derived by mixing bg and ink at 0, 33, 66 and 100%. The accent may appear on
screen ONLY for the playing marker and record/tape state. Text is always 100% ink, or 66%+ if contrast is >= 4.5:1.

## Type
- Pixel face for menu rows, headings, clock, numbers: Pixelify Sans (bundled, OFL). Rows 20-22, now-playing title 24-26.
- Reading face for artist lines, notes, help and errors: Atkinson Hyperlegible (bundled, OFL). Never below 14.
- Printed face for keys, knob names and MENU: Righteous (bundled, OFL), its letters set 7% of the size apart so that they do not run
  together.
- Titles in other scripts must fall back to system fonts, never boxes.
- Sentence case. Only the wheel's MENU print is capitals.

## Screen layout
- Status strip: screen title left; playing glyph and time right. Rows are full width, 44px or taller; selected row inverts
  (ink background, bg text), and sub-menus show a chevron.
- Now playing: dot-art cover, title (marquee if long), artist, progress as a stepped bar with elapsed / remaining.
- Mixtape: a drawn cassette with its name on a label in the tape's color, the two reels sized by how much of the side has played.
- A playing tape is seen in the deck: a dark well behind glass, a lamp that is lit while it runs. It goes in from above in steps,
  is lifted out and turned for the other side, and its reels run backwards while it rewinds. Each move takes 1.5 to 2.5 s.
- Back: an arrow in the title strip and the last row of every list. Only the user goes back; a choice never closes its page.

## Motion
- Screen changes slide in 6 discrete steps over 160 ms. Selection moves instantly. The wheel follows the finger 1:1.
- Reels turn while playing. Honour reduced motion: no slide, marquee or reels.

## Input
- Wheel: 24 detents per turn. Faster spinning accelerates lists of more than 30 rows. Haptic tick on Android.
- Sound: small hard things touching. Presses are ceramic tiles, the wheel a nail along a tile's edge, the volume knob a metal
  ratchet, the scroll knob a rounder detent; stereo keys sound going down and coming up. Three takes of each, none longer than
  0.11 s, all synthesised. On at first on a computer, off on a phone.
- MENU = back; long-press MENU = home. Centre = select. On Now playing, wheel = volume; centre toggles to seek.
- Keyboard: arrows up/down = wheel, Enter = select, Esc/Backspace = back, Space = play/pause, Left/Right = previous/next,
  + and - = volume, / = search, F11 (also Control-Command-F on a Mac) = pocket size or full screen.
- Mouse wheel over the device = wheel. Rows are directly tappable. Text entry uses the real keyboard.
- All controls have semantics labels and 44px targets; the wheel exposes increase/decrease.

## The stereo (Windows and Mac, full screen)
Small it is the pocket player, filling the screen it is a digital radio / hi-fi receiver. Same app, same library, same
page, same song: switching never stops the music and never loses the place. It always starts small.
- One physical object fills the whole screen: a wide receiver front in the skin's shell colour, brushed trim in the
  wheel colour, light from the top left, screws, engraved labels, fabric or slotted speaker grilles at the sides.
  No glass, no glow, no neon, no wheel, and not a scaled-up iPod. The pixel type stays on the displays only.
- Main display, the largest part: the browsing pages (home, search, mixtapes, settings) in the four screen tones.
- Station display, above it in a frame of its own: title and artist large, times, shuffle, repeat, sleep, and a radio tuning scale whose needle is the
  place in the song. Always light print on dark glass, so that it is the first thing one sees. The needle can be dragged to seek.
- Picture (YouTube, cover or cassette): ALWAYS top right, at the top of the right-hand screen, about a fifth to a quarter of the width and never
  more. Clearly larger than on the pocket player, never the centre of attention. YouTube's rules hold: at least
  200x200 real pixels, nothing over it.
- Up next: the queue stays in view below the picture, on the same screen.
- With a tape in the deck, Now playing shows the deck in one half of the main display and its controls in the other. The picture
  then shows the song's cover.
- Controls that turn and press: a large volume knob, a scroll knob that moves through the list (press to select, hold
  for options), transport keys, shuffle, repeat, like, sleep, back, and a row of preset keys for the home entries.
- Nothing decorative may pretend to measure something: no level meters, because YouTube gives no sound levels.
- Every feature of the pocket player can be reached, by mouse and by the same keys. F11 switches, and so do the
  middle one of the three small buttons on the pocket player and the one on the stereo.
- Print on the front (keys, knobs, name) is the reading face. The accent is for lamps, the needle, the play key and
  the playing marker.
- Works from 1024x576 to 3840x2160 and on ultrawide and portrait screens, without overflow and with text of 100-150%.
  In a window smaller than about 700x640 the pocket player stays.

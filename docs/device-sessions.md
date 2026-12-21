# Headset checklist

Nothing here can be checked in the Simulator. Use a Release build:
Product > Scheme > Edit Scheme > Run > Build Configuration > Release.

## First session: does it work? (about 45 minutes)

- [ ] The app asks for photos, surroundings and hands, and still works if hands or surroundings are refused
- [ ] Cards face you and sit at a comfortable height
- [ ] Tap opens an event, then a photo; drag moves a card
- [ ] The photo has gentle depth, is the right way up and looks right in both eyes
- [ ] A spatial video looks 3D and shows the Spatial label
- [ ] Sound fades in, scrubbing is smooth, playback stops when you leave the space
- [ ] A card dropped near a wall lies flat on it with the picture facing you
- [ ] A card dropped near a table lies flat with its top edge away from you
- [ ] The wrist button follows your left wrist while a video is open
- [ ] All three layouts work; Wall timeline finds a real wall

## Second session: persistence and access (about 30 minutes)

- [ ] Pin 10 memories, quit, relaunch: how many return to the right place?
- [ ] VoiceOver on: do all study tasks, including the "Pin to nearest wall or table" action
- [ ] Reduce Motion on: cards no longer glide

## Third session: numbers (about 90 minutes)

Work through [measurements.md](measurements.md) from top to bottom. Connect Xcode for Instruments first.

## Tuning

`EventClusterer` holds the values to adjust: `maxGap`, `maxJumpKm`, `mergeDistance` and `absorbWindow`.
`mergeDistance` of 0.6 is a starting guess, not a tuned value.

# FFX Recomp 1.0.14

**Japanese voices, with the texts in your own language, from your own discs.** Also new: **cross-save** between the discs of every language, real 16:9 and 16:10, the Japanese International disc, and a game that is much lighter to draw.

**New**
- **Japanese voices:** with your own copy of the first Japanese disc (2001, SLPS-25050) everyone speaks Japanese, in the scenes and in battle, and the texts stay in the language of your
  other disc: English, French, German, Italian, Spanish, or Japanese with the International one. That disc is needed only once: the launcher copies its voices to your PC (about 700 MB).
  F1 > Game options changes the voices while you play. What has no voice on that disc, such as the Fayth in the temples, is shown with its subtitles only. The scenes with the Dark Aeons came later and only exist with English voices:
  **English Audio for Bonus Content**, right below the voices, lets you hear them; off, they have subtitles only too.
- **Cross-save between every disc:** start in one language and go on in another, with the same save. The English, French, German, Italian and Spanish discs, and the Japanese International one, now show, load and
  save over each other's memory card saves. The memory card is an ordinary 8 MB one (a `.ps2` file, as PCSX2 uses), so your old saves of any of these discs can come along. In it each save keeps the name of the disc that made it:
  nothing changes for the ones you have, and they still open with that disc.
- **Real 16:9 and 16:10:** the 3D scenes show more at both sides, and nothing is stretched: people and places have their right width (the widescreen of 1.0.13 made them 7 % too thin). In battle the commands, the turn order and your party sit at the edges of the
  screen; menus and shops fill it, with a margin at each side; the Sphere Grid shows more of itself; the minimap stays in its corner. Painted backgrounds and films
  are cut a little at the top and the bottom to fill the screen. It is in Display > Picture shape in the launcher, and in F1 > Display (or F3) while you play. 16:10 is the shape of the Steam Deck's screen and of many laptops'. New installations start with the one that suits the screen; if you already have the game, it stays as you had it (on a Steam Deck, Stretch becomes 16:10). 4:3 and Stretch are still there.
- **The Japanese International disc:** Final Fantasy X International as it came out in Japan (SLPS-25088) now works too, at its own 60 Hz, with its English voices and
  the text in English or Japanese. It has everything this version has: 16:9, the HD options, 60 FPS, the achievements, the cheats. As in Japan, circle confirms and cross cancels.
  Two mistakes of that first edition are mended as in the European one: in the village of Besaid, the scene of Dark Valefor could stop for good, and the Al Bhed at the door of Home could let you back into a part of the story that was over.
- **A Discs tab in the launcher:** the voices, the language of the texts, and the number of the disc each one needs. The launcher finds your discs by itself, and the game built for each of the last three
  is kept: going back to one takes a second. In RecompLauncher the disc of the voices is an add-on of the setup.
- **Lighter to draw, above all the big effects.** Spells, summons and overdrives lay dozens of sheets of smoke, fire and light over one another, and some copy the screen hundreds of times in one picture: at 4x they could fill a good card.
  Nearly everything is now drawn by a much shorter program, and those copies take only the part they need. On an RTX 4090 at 4x, an ordinary picture of a battle takes the card 2 ms instead of 2.8, and the heaviest one of Demi 5.9 instead of 9.4.
  On a small AMD chip of the same family as the Steam Deck's, at 2x, that one takes about half the time.
  The picture stays the same: 2,750 pictures of 82 battles were compared point by point with the way it was drawn before, and nearly all are identical; in the others at most 150 points in 3.4 million differ, by one or two steps in 255.
- **Smoother on slower PCs and laptops:** in most of its scenes the game makes one new picture every two refreshes, and shows it again in between. The drawing used to stop until the exact moment of that second showing, so a slower
  processor lost up to half of the time it had for the next picture. Now it goes on drawing. On a PC slowed down on purpose to about a laptop's speed, the title scene of the opening went from about 44 to 50 pictures a second, which is full speed.
  Fast PCs see no difference. The log now also says which part of the PC was waiting for which, so a slow scene can be looked into.
- **The automatic resolution leaves room for the heavy moments.** On many good cards (RTX 3060 and 4060, RX 6600, for instance) 4x with 60 FPS filled the card, and every big spell or change of camera slowed the game down, with its sound. Auto now
  gives 4x only to a card the game has measured as fast, 3x to the others, and goes a step down if there is still no room. A resolution you chose stays as it is. The launcher and F1 also show the real size of each one: 2x is 832 lines, 3x is 1248
  (more than 1080p), 4x is 1664 (between 1440p and 4K).
- **Better letters:** the letters and numbers that come with the HD options are drawn again, with the width, the shapes and the raised look of the game's own, and
  with their shadow right behind them: the same text, only sharp. **HD letters** (HD tab in the launcher, F1 > Picture) is now a choice of its own, used at once: the PS2's letters, the new ones, or the slimmer ones of 1.0.13 if you
  liked them better. The launcher shows them all side by side, in a picture of your own game, with the PS2's letters in each of the text filters.
  The names on the map of the airship are drawn again too, and the icons of the items and of the equipment are in HD whichever controller you play with.
- **Mods:** a new tab in the launcher, for mods that change the pictures of the game: characters, clothes, menus, portraits. Each mod goes in a folder of its own inside `mods` and has its own switch. They never change the game itself,
  your saves or the achievements, and nothing is on until you turn it on. Texture packs made for PCSX2 work as they are. To make a mod, see `mods\README.txt`: the game can save its textures with the right names for you.
- **No random battles:** walk around without being stopped, as with an armour that has No Encounters. The battles of the story stay, and the achievements are not affected. It is beside the Al Bhed
  subtitles in the launcher and in F1 > Game options, and **R3 (the right stick, pressed in) turns it on and off while you play**.
- **Three new cheats, for the hardest side quests.** Thunder Plains: the character dodges the lightning by himself, and the game counts each bolt as always. Macalania: the butterfly hunt has no time limit.
  Calm Lands: the birds and the balls go through you in the chocobo training. They are with the other cheats in the launcher and in F1 > Game options, off until you turn them on. As with the others, what you earn with one on counts as casual.
- **A platinum, "The Whole Story":** a 42nd achievement, for those who have the other 41, in as many saves as it took. It counts from this version on: opening your save finds nearly all of yours at once. Only the ending and
  the hit of 99,999 have to be done again, because a save does not keep them.
- **The launcher and the quick menu in Japanese**, beside English, Portuguese, French, Spanish, German and Italian.

**Fixed**
- **The picture after "Restart the game" (F1)**, or after loading an older quick save: if a film had been shown before, the game could stay smoothed, cut, or with shadows of earlier pictures over it, for as long as you had played.
- **Achievements that came with the wrong thing or at the wrong moment.** All 41 were checked against the game's own programs. *Wing Chaser* now comes with the butterflies (it came with the Cactuars), *Nemesis* with the
  fight (a bag full of items was enough), *Monster Maker* with any creation of the arena, *Break the Limit* in any battle (it was seen in few places besides the arena), and *Hidden Treasures* no longer waits for Baaj too. *Welcome to Luca*, *The Highroad*, *Temple Showdown*, *No Rest for the Wicked*,
  *The Mountain Pass* and *The Final Summoning* come at the moment itself. What you already have stays yours.
- **Short stops on slower PCs as a place loads:** the disc image is now read in the background, and is there when the game asks for it.
- **Stops of up to a third of a second on AMD cards in Windows,** in the first minutes after installing or updating: the game and the card's driver, which was still preparing the programs that draw the picture, waited for each other's memory.
  The game now asks Windows for the newer kind of memory, where they don't.
- **Too much memory on AMD cards in Windows,** in those same minutes: the driver took about 2 GB of the PC's memory for each program it prepared, up to 10 GB in all, and on a PC without that much free the game could close.
  Now only as many are prepared at a time as there is room for.
- **Changing the resolution while you play,** by hand or when Auto goes a step down, no longer stops the picture for several seconds the first time: what the new one needs is prepared first, while the game goes on, and the F1 menu says so until it is there.
- **60 FPS that switched itself off.** After one long stop (half a second without the screen taking a picture, for instance) the pictures in between never came back until the game was started again. They do now. And the first minutes after
  installing or updating, while the card's programs are still being made, no longer count as a PC that cannot keep up.
- **The picture cut in two when it moves (tearing)** on AMD cards in Windows: only whole pictures go to the screen now. It is a new option, **V-Sync** (Display in the launcher and in F1), on unless you switch it off for a little less delay.
- **Direct3D 12 with the HD films on:** the game closed as soon as it started. Vulkan, which is what the launcher uses unless you change it, was never affected.
- **Choosing the disc of another language** after the game was built: Play now builds the game again for that disc. It kept the one built from the first disc, and a German
  or Spanish disc could then stop or go wrong.
- **A save that looked like an empty slot:** after loading an older quick save (F8), a save made at a save sphere since then could show as empty in
  the game's list, and saving there replaced it without asking. The game now reads the memory card again.
- **Quick saves (F5) of another language's disc** no longer show up in F1 > Quick load, and F8 no longer takes them: they could stop the game. A quick
  save is the whole game as it was at that moment, so it only works with its own disc.
- **Thin lines and dots** in the menus with the HD options on, and beside the first logo.
- **60 FPS:** two letters of the title jumped for an instant as they came in.
- **If the game ever stops because of an error,** its window now closes by itself instead of staying on the screen, frozen. The log says what happened, as before.

**Notes**
- The first start after updating builds the game again from your disc (a few minutes, once).
- Something wrong? Please send the newest file of `recompdata\savefiles\logs`, with a line on what happened and where: a GitHub issue, or a report in RecompLauncher.

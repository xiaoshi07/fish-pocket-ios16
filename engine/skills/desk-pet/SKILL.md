---
name: desk-pet
description: Make or change the app's desk pet, the animated cat at a little keyboard over the app. Its look is a KuroCat skin (a `.kurocat` JSON file) and its keyboard a `.kurokb` JSON file of colors; you write the file, look at it in the workbench browser, and hand it to the app with the `desk-pet` command. There is no image to generate. Load this skill before making or changing a desk pet or its keyboard, or switching which one is shown.
---

# Desk pets

The app's desk pet is the KuroCat cat, drawn live at a little keyboard and mouse: it blinks, turns its head, paws at the keys. So a new pet is not a picture. You can make two things, each a JSON file you write and the app draws:

- **The cat's look**, a **skin** (`.kurocat`): part colors, curve regions, vector markings, body-shape numbers, and optionally small PNG stickers and part textures.
- **The keyboard** (`.kurokb`): eight colors for the keyboard and the mouse. The app has one keyboard for all its pets.

Both formats are KuroCat's, from the KuroCat Skin Workshop (kurocat.cc, by chanke17), and they keep growing.

## Read the format first

- **Skins:** read the latest official description, `curl -fsSL https://raw.githubusercontent.com/chanke17/KuroCat/main/docs/skin-format.en.md` (on GitHub: https://github.com/chanke17/KuroCat/blob/main/docs/skin-format.en.md). It has the fields, the part coordinate spaces, the limits and a full example. When GitHub cannot be reached, read `references/skin-format.md`, a copy at the level this app draws.
- **Keyboards:** read `references/keyboard-format.md`. The workshop describes this format only in the 投稿键盘 section of its submission guide (https://workshop.kurocat.cc/#guide), and it is short: a `name`, `formatVersion` 1, and a `colors` object.

Read it each time before you write a file, rather than working from memory: a wrong coordinate or a missing color gets the file refused.

## What this app draws

**This app draws:** `formatVersion` 1–2, KuroCat features up to `minAppVersion` 1.6.0, which includes `partTextures`.

- Not drawn here: `renderStyle` `"beagle"`, `"damiao"` and `"naimi"` (they need artwork the app does not have). Leave them out. `"douni"` and `"dazed"` work.
- The official description may be newer than this app. Its version table (§1.1) says which KuroCat version each feature needs. A feature newer than 1.6.0, or a `formatVersion` above 2, is not drawn here: leave it out, make the rest, and tell the user that part is not supported in this app yet. When you are unsure whether a feature is too new, leave it out.
- Set `minAppVersion` to the newest version among the features you use, the way §1.1 says; leave it out if you use nothing newer than 1.4.0.
- Unknown fields are ignored; a broken field, or an unknown part name, gets the whole file refused.
- Keyboards: `formatVersion` 1, with all eight colors.

## Making one

- Design an original look from what the user asks for. Do not copy a workshop author's skin or keyboard.
- Skins: start from the full example and the built-in coats in the description, and change colors, regions and marks from there. Regions and marks are where the character comes from: patches, stripes, a face mask, socks, a tail tip.
- Keep a skin small: well under the 2 MB limit. Stickers (`decorations`) and `partTextures` are optional base64 PNGs; use them only when vector shapes cannot do it.
- Keyboards: pick the eight colors so the keys read against the deck, and set `darkText` to `true` for light keycaps and `false` for dark ones (the app assumes `true` when it is left out).
- Colors are `"#RRGGBB"` (skins also take `"#RRGGBBAA"`).

## Look at it before adding it

The workbench browser shows a file the way the app will draw it: load `browser-cli`, then

```
browser open "fishpet://preview/?cat=$PWD/desk-pets/dusk.kurocat"
browser screenshot
```

- `cat=` takes a skin file and `keyboard=` a keyboard file, by full path (`$PWD/...`; keep spaces out of file names). Give both to see them together; leave one out and the page shows the pet or keyboard the user has now, so a new keyboard is seen under the user's own cat.
- Under the pet, the keyboard and mouse are shown again close up, so a keyboard can be judged from the screenshot as it is. The legends are upside down on purpose: the keyboard faces the cat.
- The pet goes through its motions: typing, thinking, a hop, sleeping. Add `&pose=resting` to hold one for a screenshot; the others are `coding`, `thinking`, `searching`, `playing`, `celebrating`, `waiting` and `standby`.
- It is the renderer the app draws desk pets with, so what it shows is what the user will get. When it cannot draw a file, the page says why instead (`browser read`): fix the file and `browser reload`.
- After every change, `browser reload` and look again. Compare it with what the user asked for: colors, where the markings sit, whether the keys can be read.
- The user can watch the same page in the workbench's browser tab; tell them it is there, by the names the app shows in their language (工作台 → 浏览器 in Chinese). A screenshot needs a model that takes images; without one, ask the user how it looks.

## The command

```
desk-pet list                      the desk pets on this phone (id, kind, which one is selected) and the keyboard
desk-pet add FILE [--replace ID]   add the KuroCat skin (.kurocat JSON) in FILE; the app checks it first
desk-pet use ID                    show this pet as the desk pet (kurocat is the built-in one)
desk-pet keyboard FILE|default     switch the keyboard to the KuroCat keyboard (.kurokb JSON) in FILE, or back to the default
```

1. Write the file in the working directory, such as `desk-pets/<name>.kurocat` or `desk-pets/<name>.kurokb`, and keep it there: later changes start from it.
2. Look at it in the browser (above) and fix what is off before handing it over.
3. A skin: `desk-pet add FILE`. The app checks the file with the renderer that draws it. If it cannot draw it, nothing is added and the error names the problem: fix the file and run `add` again. Once added, the user gets a notice in the app to preview the pet or use it now. Run `desk-pet use ID` only when they asked to have it shown right away, or later asked to switch.
4. A keyboard: `desk-pet keyboard FILE` switches to it at once, since the app keeps one keyboard, so run it when the user wants it, after they have seen the preview. The notice in the app can undo it. `desk-pet keyboard default` goes back to the default; the app does not keep the keyboard it drops, only the file in the working directory does, so `desk-pet keyboard FILE` brings it back.
5. To change a pet you or another conversation made, edit the file and run `desk-pet add FILE --replace ID`. `desk-pet list` shows which pets were made in a conversation, and which one in this one; only those can be replaced. To change a keyboard, edit the file and run `desk-pet keyboard FILE` again. The Keep editing button (继续修改 in Chinese) on a pet or keyboard made in a conversation brings the user back to that conversation, to ask for changes.

The user finds their pets and keyboard under Desk Pet on the app's Explore tab, where they can rename, delete and export pets and go back to the default keyboard.

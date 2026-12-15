<!-- From chanke17/KuroCat-Workshop index.html, the 投稿键盘 section of the workshop's submission guide, at b6e313ed8df72815e14e2df3bc54cc81c9fa121e (MIT, Copyright (c) 2026 chanke17). Written out by hand in English: check it again when scripts/update-kurocat.sh moves to a newer workshop. -->

# KuroCat keyboard format (`.kurokb`)

> The KuroCat Workshop describes this format in the 投稿键盘 (keyboard submissions) section of its submission guide, https://workshop.kurocat.cc/#guide, and its keyboard packer (投稿到广场 → keyboard) has a picker for each color. This is that description, with what this app checks.

A keyboard is one JSON object. The workshop stores it as `keyboard.json`; KuroCat and this app call the file `.kurokb`.

| Field | Required | What it is |
| --- | --- | --- |
| `formatVersion` | yes | `1` |
| `name` | yes | The keyboard's name, such as `"樱花奶盖 65%"`. |
| `author`, `authorUrl` | no | Who made it. |
| `colors` | yes | The colors below. |

`colors`, each `"#RRGGBB"`:

| Color | What it paints (the packer's label) |
| --- | --- |
| `base` | the keyboard's case (键盘底座) |
| `deck` | the plate the keys sit on (键盘面板) |
| `key` | the keycaps (常规键帽) |
| `keyBorder` | the keycap outlines (键帽描边) |
| `accent` | Esc and Enter (强调主键), always with dark legends |
| `mouseBody` | the mouse (鼠标机身) |
| `mouseBorder` | the mouse's outline (鼠标轮廓) |
| `wheel` | the mouse wheel (滚轮颜色) |
| `darkText` | `true` for dark legends on light keycaps, `false` for light legends on dark ones |

The guide's example:

```json
{
  "formatVersion": 1,
  "name": "樱花奶盖 65%",
  "author": "your name",
  "colors": {
    "mouseBody": "#FFF6F8",
    "mouseBorder": "#6B4252",
    "wheel": "#F28BA8",
    "base": "#5C3A48",
    "deck": "#7D5264",
    "key": "#FFF9FA",
    "keyBorder": "#EBC8D4",
    "accent": "#F28BA8",
    "darkText": true
  }
}
```

## In this app

- Every field marked required, and all eight colors, must be there; a color may also be `"#RRGGBBAA"`.
- `darkText`: set it. Left out, this app draws dark legends; KuroCat's desktop app decides from how light the keycaps are.
- Up to 64 KB (the workshop takes 128 KB, KuroCat's desktop app 256 KB); a keyboard needs far less.

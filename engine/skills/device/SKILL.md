---
name: device
description: The phone's own services are the `device` command, run through bash. Calendar, Reminders, contacts, photos, location, maps, music, Apple Health, HomeKit, Files, alarms, the clipboard, weather, mail and message drafts, image and text analysis, transcribing audio, device info and opening links. Load this skill before the first `device` command in a conversation.
---

# The phone's own services

Run `device <capability> [action] [--flag value]` through `bash`. `device <capability> --help` lists the flags of every action and says what comes back; a wrong call prints the same page. Values with spaces go in quotes; arrays and objects are quoted JSON (`--ids '["a","b"]'`). Relative file paths are from the working directory.

| Capability | Actions | For |
|---|---|---|
| `calendar` | list, calendars, create, update, delete | Their events: read, check whether they are free, add, change, delete |
| `reminders` | list, create, complete, delete | Their Reminders app |
| `contacts` | search, get | Look someone up when another step needs a number or address |
| `photos` | list, albums, export, save, delete, favorite, hide, createAlbum, renameAlbum, deleteAlbum, addToAlbum, removeFromAlbum | The photo library |
| `location` | current, geocode, reverse | Where the phone is; addresses to coordinates and back |
| `maps` | search, eta, route | Places, and travel between two coordinates |
| `weather` | current, hourly, daily | Forecast for a coordinate (not a place name) |
| `music` | search, playlists, play, pause, next, previous, now, catalog, charts, subscription, play-catalog | Their music library, the Apple Music catalogue and playback |
| `health` | types, read, aggregate | Apple Health, read only |
| `homekit` | list, get, set, scenes, trigger | Their HomeKit home |
| `alarm` | list, create, cancel | Real alarm clocks |
| `files` | pick, export | A file from their Files app, or hand them one you made |
| `compose` | mail, message | A prefilled email or text in Apple's compose sheet |
| `clipboard` | get, set, clear | What they last copied |
| `image_analysis` | text, barcodes, classify, faces | Read an image file on this device |
| `text_analysis` | similar, language, entities | On-device ranking by meaning, language, names and places |
| `transcribe_audio` | file, languages | What is said in an audio file |
| `device_info` | (none) | Model, iOS version, battery, thermal state, free storage |
| `open_url` | (none) | Take the user to a map, a draft, the dialler, the App Store, a web page |

Local notifications are not here: they are the `notify` tool, the answer to "remind me in 20 minutes" (it alerts the user with the app closed). An agent's own work at a later time is `schedule_create`.

Rules:

- A capability that needs permission starts switched off, and calling it does not turn it on. It comes back refused, and the refusal says what to tell the user: when they are in the app it points at the card the app puts under the command, which switches it on in a tap; otherwise (a chat app, an automation) it says where to switch it on themselves. Say that in a line and stop; do not run it again until they say it is on.
- A write just happens by default, with no confirmation, and the user can see it afterwards. Say which item you are about to delete before you delete it.
- They are for you, not for plugins: do not build a plugin on them, and do not offer to.

Which capability fits which request when two could, what each returns, its limits (units, time zones, what is not built), and credit lines you must keep: `references/device-capabilities.md`. Read it before relying on a capability's results in a way the help page does not cover.

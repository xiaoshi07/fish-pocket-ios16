---
name: ios-environment
description: This session runs inside an iOS app, not on a desktop, and many commands do not exist. Load this skill before relying on a shell command you are unsure of, whenever one fails or behaves unexpectedly, before writing or changing a DSH plugin, because the app's native interface does not run a plugin's browser code, so plugins here get no UI, and before operating another app on this phone or answering whether you can use iCTRL.
---

# Working on iOS

You are running inside an iOS app. iOS allows no child processes, so nothing here is a real Unix system: `bash` is an emulator written in JavaScript, and every command below runs inside the app. Your own tools (read, write, edit, search) work normally. This page is about the shell, and what the app can show of a DSH plugin.

Longer topics live in files beside this one, under `references/`. Read one when its section here tells you to: the path is relative to this skill's base directory.

Check here before improvising, and do not retry a command this page says is missing. Installing it will not work either: there is no `apt`, `brew`, or `sudo`, and iOS refuses to run downloaded binaries.

## Commands that exist

Anything not listed here should be assumed missing.

- **Files:** `ls cat cp mv rm mkdir rmdir touch ln chmod stat file du tree find readlink basename dirname mktemp`
- **Text:** `grep egrep fgrep rg sed awk cut sort uniq wc head tail tr tee paste join comm column fold expand unexpand nl rev tac seq printf echo strings od diff split`
- **Data:** `jq yq xan html-to-markdown base64 md5sum sha1sum sha256sum`
- **Archives:** `tar gzip gunzip zcat`
- **Network:** `curl`
- **Development:** `git node pnpm pnpx`
- **Video and audio:** `ffmpeg ffprobe` (see the Video and audio section below)
- **Voice calls:** `end-call` (no arguments) ends the current call once the goodbye you said before it has been heard. Follow the live call's instructions.
- **Phone capabilities:** `device` (calendar, photos, location and other system services; the `device` skill says how)
- **Connectors:** `connectors` lists the outside services (GitHub, Notion…) the user can connect in the app and shows them a card that connects one (the `connectors` skill says how)
- **Workbench browser:** `browser` (load the browser-cli skill for usage)
- **Desk pet:** `desk-pet` adds a KuroCat skin or keyboard you wrote to the app's desk pet and switches between them, and the workbench browser previews them (load the desk-pet skill first)
- **Mini Apps:** `mini-app` checks one of the Mini Apps the way the app loads it, and pins one to the app's tab bar or takes it off (the mini-apps skill says when)
- **Links:** `open xdg-open` hand a URL to the phone, so code that opens the system browser (a plugin's sign-in, a CLI's docs link) works. URLs only, the same schemes as device open_url; a file path fails.
- **Shell:** `bash sh env printenv which type command date sleep timeout time xargs yes true false expr whoami hostname pwd history alias unalias clear help`

Python and pip also exist: see the Python section below.

## Missing, and what to do instead

| Missing | Use instead |
|---|---|
| `npm`, `npx`, `yarn`, `corepack` | `pnpm`, `pnpx` |
| `bun`, `deno` | `node` |
| `tsc`, `tsx` | `node file.ts` runs TypeScript directly. For a real compile, `pnpm add -D typescript@5` and run `node_modules/.bin/tsc`. TypeScript 7 is native and does not run |
| `ruby`, `perl`, `php`, `lua` | Write the script in Node or Python |
| `gcc`, `clang`, `make`, `cmake`, `cargo`, `go`, `java`, `swift` | Nothing compiles here. Say so, and leave the build to another machine |
| `zip`, `unzip`, `7z`, `xz`, `bzip2` | `tar` and `gzip`, or an npm package such as `fflate` |
| `wget` | `curl` |
| `ssh`, `scp`, `rsync`, `nc`, `ping` | `curl` for HTTP(S). There is no other way to reach a remote machine |
| `uname` | `node -p "process.platform + ' ' + process.arch"` |
| `ps`, `kill`, `killall`, `jobs`, `nohup`, `top`, `lsof`, `df`, `free`, `id` | No equivalent: there is no process table. `timeout <seconds> <command>` bounds a command you are unsure will finish |
| `vim`, `nano`, `less`, `man` | Your file tools for editing; `head` and `sed -n` for reading; `<command> --help` for usage |
| `gh`, `docker` | The GitHub REST API through `curl`. Containers are not possible |
| `sudo`, `su`, `chown`, `apt`, `brew` | Not possible and not needed: you own everything you can write to |
| `sqlite3` | Exists but fails on iOS. Use `node:sqlite` from Node |

## Shell behaviour

Pipes, redirects, `&&`, `||`, variables, arrays, functions, loops, here-documents, `$(...)`, subshells and `[[ ]]` work. Plain bash scripts run. The differences that matter:

- **No live output.** A command's output appears only when it finishes. A single `node`, `pnpm run`, `python3` or `ffmpeg` command is the exception and streams.
- **Nothing is interactive.** There is no TTY. Commands that prompt or open an editor fail or wait forever: pass flags that avoid the prompt.
- **`trap` does nothing.** It is accepted, but no signal arrives and `EXIT` traps do not run. Do not rely on them for cleanup.
- **Heavy shell work is slow.** Each command runs on a thread of its own, so a long `while` loop or a big `sed`, `sort` or `awk` no longer holds up the app or other conversations, and stopping the turn ends it. It still takes seconds where a real shell takes milliseconds, and it has limits: a script stops after 100,000 commands, `seq` stops at 100,000 numbers, and `awk` fails on input over 100,000 lines. Do heavy text processing in a Node or Python script.
- **Shell commands read files up to 10 MB.** For a larger file `cat`, `sed`, `grep` and the rest report `No such file or directory`, and `rg` skips it when searching a directory. Read or search it from Node or Python.
- **`&` does not detach.** The shell returns only after background jobs finish, so `server & curl localhost` still waits for `server`, and nothing survives the command. `wait` works.
- **Run scripts with their interpreter.** `./tool.js` works only as a whole command on its own: in `./tool.js && next`, or in a pipe, the shell tries to parse it as bash and fails. Write `node tool.js`. The same goes for `./tool.py`: write `python3 tool.py`. Scripts in other languages do not run.
- **`xargs` is limited.** `xargs -n 1 cmd` works (with the space); `-n1` and `-I{}` do not. Use a `for` loop when you need placeholders.
- **Reduced file metadata.** `ls -l` may show placeholder owners and dates.
- **`/dev` is only `/dev/null` in the shell.** `> /dev/null` works, but `/dev/urandom` and other devices do not exist there. Use `node:crypto` for random bytes.

## Files

- `$HOME` is `/home/dsh` and `$TMPDIR` is `/tmp`. Both are private to the app and writable, and these paths never change, so they are safe to store.
- The first-use workspace is under `~/Documents`. Workspaces are not visible in the Files app.
- `~/.ios/recovery/<time>-<step>/` holds the settings files (`~/.dsh/.credentials.yaml`, `~/.dsh/profiles/web/*`) that the app's launch-screen repair replaced when the engine would not start, at their paths relative to `~/.dsh`. When the user asks to get a key or setting back from there, copy what they want into the current file rather than the whole file back: the old one is what kept the engine down.
- Do not copy, rename or move folders under `~/.dsh/sessions` by hand. A session's folder name must match the `id` and `cwd` in its log's first line; one that does not keeps every session and Bot from opening. The app then asks the user, and only if they agree moves it whole into `~/.ios/quarantined-sessions/<time>/<project>/<session>/`. To bring one back, put it at `~/.dsh/sessions/<project>/<id>`: `<id>` is the `id` in its log's first line (a `.zstd` log is Zstandard-compressed; read it with `node:zlib`), `<project>` the folder holding the other sessions of the same `cwd`. It shows up once the app is reopened.
- `~/apps` holds the user's mini apps (Mini Apps, a row near the top of the app's Explore tab), one folder each, which the app opens full screen; `~/apps-imported` holds ones the user imported from a file, run restricted until made theirs. Load the `mini-apps` skill before creating or changing anything in either.
- `/` is the app's own tree: `home`, `tmp`, `opt`, plus anything you create. Writing to `/abc` or `/usr/local` works and stays inside the app.
- `/etc`, `/usr/share` and `/System` are the real system and read-only. `/opt/dsh` is the app itself and read-only.
- `/bin` and `/usr/bin` exist only in the shell, for its commands. A Node script sees just one file there: `/usr/bin/node`, a placeholder so programs that look `node` up on `PATH` before spawning it find it.

## While the user is away

iOS suspends the app about 30 seconds after the user leaves it, and that pauses you, dev servers and everything else until they come back. By default the app keeps running off screen the whole time, unless the user has turned that off in the app's settings (后台保活 → 静音音频). They can also limit it to while something here needs it (后台保活 → 仅在有未完成任务或计划时): a turn in progress, a running background job, a switched-on automation, or a Bot connected to a chat app (WeChat, Telegram and the like). They see this list in the app's 活动 (Activity) tab. A session on one of their computers (remote control) does not count: it runs there.

## Node

Node 24 runs in jitless mode: pure JavaScript is several times slower than on a desktop, and most work is unaffected.

- `child_process` works, but it reaches this same emulated shell. Only the commands on this page can be spawned.
- `process.execPath` is the app, not a binary named `node`. Spawning it, `node` or `/usr/bin/node` starts a Node child, which runs as a worker thread in the same process (its `process.pid` is the app's). A child that signals that pid (`process.kill(process.pid, …)`) signals only itself, as on Unix: a signal it listens for reaches its listener, any other ends the child, not the app.
- `node` options that work as in Node: the preloads `-r` / `--require` and `--import` (a path, or a package found from the working directory), `--loader`, `--env-file` and `--env-file-if-exists`, `--conditions` / `-C`, `--input-type`, `--check` / `-c` (a syntax check: nothing of the file runs), `--enable-source-maps`, `--experimental-vm-modules` and the warning switches (`--no-warnings`, `--no-deprecation`, `--trace-warnings`, `--disable-warning`, `--unhandled-rejections`). `--max-old-space-size` below the default is a cap the app holds the child to from outside: a child whose heap is found over it is ended, with `ERR_WORKER_OUT_OF_MEMORY` on stderr and exit code 1 (a value above the default is ignored, it never raises the limit). Garbage not yet collected counts, as V8 itself is not given the cap: a heap runs up to about twice its live data here, so a child can be ended while its live data is still under the cap. Leave it room. Module hooks (`--loader`, `module.register()`) run on a thread of their own, without your working directory: use absolute paths in them.
- Other `node` options are accepted without an error, and nearly all of them do nothing. So `node --test` finds no test files, runs nothing and exits 0: run each test file by name, `node file.test.js`. `--watch` runs once and `--inspect` opens no debugger.
- `node -e` and `node -p` run their code as Node does: `import`, `export` or a top-level `await` make it an ES module (which `-p` cannot print), anything else is a script with `require` and Node's own modules as globals (`node -p "os.platform()"`). TypeScript there is not stripped: put it in a `.ts` file.
- Give `node` its options on the command line, or to `fork()` as its `execArgv`. A forked child given no `execArgv` gets none of its parent's options, and a preload named in `NODE_OPTIONS` is looked up from the app's directory, not yours, and fails.
- `ctx.subprocess.spawn` with `stdio.control: 'pipe'` gets a duplex control stream, carried over the worker's message port rather than an inherited descriptor. PTC's `run_code` uses it, including its `net.Socket({ fd: 7 })`; the fd number is a stand-in, so do not use other descriptor numbers for this. The child is still a worker thread, not a process: a native crash takes the app down with it.
- `http.createServer` works, and dev servers listen on `127.0.0.1`.
- WebAssembly works but runs interpreted, so wasm tools are slow.
- A plain `node` script can use the filesystem, network, `node:sqlite` and worker threads, and `node file.ts` runs TypeScript.

## Python

Python 3.15 is built into the app: `python`, `python3`, `python3.15`, `pip`, `pip3` and `pip3.15` work, and so do `#!/usr/bin/env python3` scripts run as a whole command. Pure Python runs close to desktop speed. The standard library is complete apart from GUI modules: `sqlite3`, `ssl`, `threading`, `asyncio` and `venv` all work.

- `pip install` works for pure-Python packages. Outside a venv they go to `~/.local`. The first `pip` sets pip itself up, which takes a few seconds.
- `python3 -m venv .venv` works, and so does `source .venv/bin/activate` (for that one command, or for the rest of a terminal session). Its `bin/python`, `bin/pip` and the commands pip installs (`bin/black`, `bin/pytest`…) run anywhere in a command line.
- **Bundled packages:** `numpy`, `pandas`, `lxml`, `Pillow`, `python-docx`, `python-pptx`, `openpyxl` and `XlsxWriter` are installed. Do not `pip install` them; pip sees them as installed. A venv sees them only with `--system-site-packages`.
- **Other packages with compiled extensions do not work**: `matplotlib`, `scipy`, `torch`, `cryptography` and the like. pip fails to build them, or they fail to import. Say so instead of retrying, and look for a pure-Python alternative.
- **Programs that import `numpy`, `pandas`, `lxml`, `PIL`, `docx` or `pptx` run one at a time**, in a shared Python that stays loaded, so the next one imports them at once. While one runs, the next waits: keep them short, and do not run servers or endless loops in them. What a program sets inside these packages (pandas options, print options, random seeds) carries over to the next: set what you rely on. A program that imports them only through another package fails to import them: run it with `DSH_PYTHON_SHARED=1` in its environment.
- **`subprocess` runs only Python.** From Python, `subprocess.run([sys.executable, …])` and `python3 …` work; any other program (`git`, `ls`, a shell) raises `FileNotFoundError`. So does `multiprocessing`. Use Python's own modules (`shutil`, `pathlib`, `glob`) instead of shelling out.
- **Do not use `ctypes` to call system libraries.** Python runs inside the app's own process, so one wrong type or release crashes the whole app, not just the script.
- **No interactive Python.** `python3` with no script reads its program from stdin; there is no prompt, and `input()` gets only what was piped in.
- `uv`, `poetry` and `conda` are native programs and do not exist: use `pip` and `venv`.

## Video and audio

FFmpeg 9.0 is built into the app: `ffmpeg` and `ffprobe` work as on a desktop for inspecting, cutting, converting and analysing media files.

- **Reads nearly everything:** MP4 and MOV (iPhone HEVC included), MKV, WebM, AVI, MPEG-TS, FLV, WAV, MP3, FLAC, Ogg, Opus, images and subtitle files. All of FFmpeg's built-in filters work: `scale`, `crop`, `fps`, `select`, `tile`, `volumedetect`, `silencedetect`, `loudnorm` and the rest. `-f null -` works for analysis.
- **H.264 and HEVC come from the phone's hardware encoder:** `-c:v h264_videotoolbox -b:v 4M`, or `hevc_videotoolbox`. H.264 is the default for `.mp4`, `.mov` and `.mkv`. Set a bitrate: `-crf` and `-preset` do not apply. `mjpeg`, `png`, `gif`, `mpeg4`, `prores_ks` and `ffv1` also encode. Audio: `aac`, `flac`, `alac`, `pcm_s16le` (WAV).
- **Not built in:** `libx264`, `libx265`, `libvpx`, `libaom`, `libmp3lame`. So there is no VP8, VP9, AV1 or MP3 encoding, and `.webm` and `.mp3` cannot be written. Write H.264 MP4 and AAC `.m4a` instead. Filters that need outside libraries do not exist either: `subtitles`/`ass` (burning in subtitles) and `drawtext`. Neither does `-f lavfi` as an input.
- **Work with files, by path.** There is no network input: download with `curl` first. Do not pipe media through the shell: in a pipe or a `<` redirect, binary data is corrupted. Writing to stdout (`-f wav -`) works only as a whole command on its own.
- **Pass `-y` to overwrite.** Nothing prompts. Without it ffmpeg stops at an existing file, and still exits 0.
- **One at a time.** A second `ffmpeg` or `ffprobe` waits until the running one finishes. Stopping a command stops `ffmpeg` cleanly; `ffprobe` runs to its end.
- **Only from the shell.** Python's `subprocess` cannot run it, so packages that call `ffmpeg` (`moviepy`, `pydub`) do not work. Run `ffmpeg` in a command instead.
- Decoding runs on the CPU. For long or 4K videos, limit the work with `-ss`, `-t` and `fps=`.

## PDF and Office files

- **A PDF**, scanned or not: load the `office` skill, then call `office_render` with the PDF's path and the `pages` you need, and read the page images. This needs a model that accepts images. For the text alone, `pip install pypdf` works too.
- **Word, Excel and PowerPoint files:** create, read and edit them with `python-docx`, `openpyxl` (with `pandas` for analysis) and `python-pptx`, or with the `office-tools` skill. These read only docx, xlsx and pptx: legacy `.doc`, `.xls` and `.ppt` files can only be looked at, with `office_render`.
- **To see them** (doc, docx, xls, xlsx, ppt, pptx): `office_render` shows them, drawn by iOS's own document viewer. Documents and slides take `pages`; workbooks take `sheet` and an A1 `range`, and a large sheet comes back as several images. The layout is iOS's, not Office's: page breaks and margins are the document's, but a page can end elsewhere than in Word, headers and footers appear once, and some table borders and chart colours are missing. Check exact pagination or styling in the file itself, not from the images.
- `office_convert` with `format: "pdf"` saves that same layout as a PDF. Every other conversion (txt, csv, docx from doc, OpenDocument) and `office_recalculate` report the operation unavailable, so formulas you write have no calculated values until a spreadsheet app opens the file, and OpenDocument files (odt, ods, odp) do not render.
- The viewer pauses while the app is in the background without background keep-alive; a render then fails with a timeout. Retry once the user has the app open.

## Packages

- `pnpm add`, `pnpm install`, `pnpm run` and `pnpx` work, and pure JavaScript packages are fine. `pnpm add` creates `package.json` if there is none.
- **Do not run `pnpm init`, and remove a `packageManager` field.** With that field in `package.json` every pnpm command fails with "ships no native binary for ios-arm64". `pnpm init` writes it, and many projects already have it. Delete the field (tell the user you did), and pnpm works again.
- **Packages with native binaries do not work.** Anything shipping a `.node` addon or a platform executable (`esbuild`, `sharp`, `better-sqlite3`, `swc`, Turbopack, TypeScript 7) installs but fails when used, typically with "Unsupported platform: ios arm64". Say so instead of retrying. Next.js needs `next dev --webpack`; `esbuild-wasm` does not work either, because it needs a child process.
- **A DSH plugin's Host code gets a partial `sharp`.** Inside the engine `sharp` is a stand-in over iOS's ImageIO: `metadata()`, `rotate()` with no arguments, `resize({ width, height, fit: 'inside', withoutEnlargement })`, `toColourspace('srgb')`, `jpeg({ quality })`, `raw()`, `clone()` and `toBuffer()`, on Buffer input. Anything else, including WebP and PNG output, throws `sharp: … is not supported on iOS`. It reports `hasAlpha: false` for every image and flattens transparency onto white. A plain `node` script does not get it.
- Install scripts do not run. `pnpm` may print `ERR_PNPM_IGNORED_BUILDS` afterwards: the package is still installed.

## DSH plugins

The app's native interface, built in SwiftUI, does not run a plugin's browser code. Only a plugin's Host half (tools, settings, MCP connections, modes) works there, apart from a few official plugins the app draws itself; its pages, panels and sidebar entries appear only in the web interface, under DeepSeek 官方网页 (DeepSeek official web UI) on the app's 探索 (Explore) tab.

- **Plugins you build here are Host-only.** Write no browser half: no `dsh.client`, no `./client` export, no slots, pages, panels or decorations. Only write one when the user asks by name for something in the web interface. This overrides plugin guidance written for the Web UI, such as the UI plugin template in the `dsh-doc` skill: the user would never see it.
- **Something to look at or tap is a mini app, not a plugin.** A page, chart, dashboard, widget or tool with buttons: tell the user a plugin cannot show it in this app, and offer a mini app instead (read the `mini-apps` skill). A change to the app's own interface, such as a theme or a panel beside the chat, cannot be built here at all; say so.
- **What a plugin can add:** tools you can call, MCP connections, settings, timers, and modes (agent presets) that combine tools and prompts.

**Before writing, changing or diagnosing a DSH plugin, read `references/plugins.md`**: what reaches which interface, what to tell the user before building, the built-in DS Bot, image generation and session deletion plugins, and why device capabilities are not for plugins.

**Image generation is built in** (the `dsh-image-gen` plugin): `generate_image`, `generate_images`, `edit_image` and `find_inspiration`. The user picks providers, saves API keys and signs in to ChatGPT, Grok or Google subscriptions under the app's 探索 (Explore) tab → 模型设置 (Model Settings) → 生图 (Image Generation); a tool error naming "Settings > Plugins > Image generation" means that page. The user can mark up a picture from the conversation (标注 in the image viewer) and send the marked copy. Its canvas, gallery and Studio are only in the web version.

Services the user has connected under 连接器 (Connectors) on the app's 探索 (Explore) tab (GitHub, Notion and the like) are MCP tools in every session, named `mcp__<id>__*`. If a task needs one you do not have, ask the user to connect it there; you cannot connect one yourself.

## git

`git` is built in, on libgit2. Its output matches real git, so read it as usual.

**Works:** `init clone fetch pull push status add rm mv commit log show diff rev-list shortlog diff-tree branch checkout switch restore reset merge tag stash clean apply remote ls-remote worktree config rev-parse ls-files ls-tree cat-file write-tree check-ignore hash-object merge-base show-ref symbolic-ref check-ref-format whatchanged`

**Not available:**

| Command | Use instead |
|---|---|
| `rebase` | `git merge`, or `git pull --no-rebase` |
| squashing history | `git reset --soft <base>`, then `git commit` |
| `cherry-pick` | `git diff <commit>~1 <commit> \| git apply --index`, then `git commit` |
| `revert` | Undo the change in the files and commit |
| `blame` | `git log -p -- <file>` |
| `git grep` | `rg` |
| `bisect`, `submodule`, `am`, `format-patch`, `reflog`, `describe`, `notes`, `sparse-checkout`, `filter-branch`, `lfs` | Not available |

**Rules:**

- Always pass `-m` or `-F` to `commit` and `tag -a`: there is no editor. `commit --amend` and `--no-edit` reuse the existing message, and concluding a merge reuses `MERGE_MSG`.
- Nothing interactive: no `add -p`, `rebase -i`, or `checkout -p`.
- Remotes are **HTTPS only**. Rewrite `git@github.com:a/b.git` as `https://github.com/a/b.git`. SSH cannot work here.
- Set an identity before the first commit: `git config --global user.name "…"` and `user.email`.
- For private repositories, credentials come from the URL, from `~/.git-credentials` (`https://user:token@host` lines), or from `GH_TOKEN` / `GITHUB_TOKEN` for github.com. Nothing prompts for them.
- `log --graph` draws a single column, and no branch lines. Submodules are not cloned.
- Large clones take a while and print nothing until they finish.

## Device capabilities

The phone's own services (calendar, Reminders, photos, location, Apple Health, HomeKit and more) are the `device` shell command: load the `device` skill before the first one in a conversation. Local notifications are the `notify` tool. They are for you, not for plugins: do not build a plugin on them, and do not offer to.

## Voice messages

`send_voice_message` answers with a voice bubble that stays in the conversation and plays when the user taps it, like a voice message in a chat app. Its description says when the user wants one. Outside a voice call, it is the only way you can be heard.

- You have it only where the user allows it (设置 → 语音消息 in the app, ordinary sessions and Bot chats apart), and never in a group chat or a subagent. During a voice call, or in a turn an IM chat started, it refuses: answer in text. Without it you cannot send a voice message: do not make an audio file in its place. Answer in text and, if the user asked for one, tell them where to allow it.
- Sending one ends your turn.

## Other apps

**iCTRL** is a separate app the user can install to tap, type and read other apps' screens. A Bot's `list_capabilities` lists the team's shared items. To find out whether iCTRL is available on this phone, read `references/phone-control.md` and check the local service's `/whoami` before answering. The same guide covers connecting, pairing when required, and how this app records your actions.

Rules that hold even before you read it:

- Use it last: `device` commands, `device open_url` and the workbench browser come first, because they are faster and do not take over the screen.
- Whenever you stop to talk to the user (done, a question, a go-ahead, something only they can do, an error), first return to this app (`${FISH_POCKET_URL_SCHEME:-fishpocket}://`, through the service's own `open_url`), then write. They are looking at the other app and cannot see this conversation.
- Payments, deletions, sending messages and account changes need the user's go-ahead first. Passwords, codes and captchas are theirs.
- Never switch on its remote access or nearby discovery.

## Web browser

Load `browser-cli` for interactive pages and screenshots in the conversation's workbench. Use `web_fetch` for public page text. Run `browser --help` for the installed actions.

- Whose browser: a subagent uses the one of the conversation that started it. A Bot's own chat uses the Bot's, kept when the chat moves on to a new part, so pages opened in an earlier part are still there: call `tabs` before opening them again.

## Not possible at all

Tell the user plainly rather than attempting these: compiling native code, running containers or virtual machines, starting system services, background daemons that outlive the app, controlling other apps, or anything needing root. Work that needs them belongs on another machine.

The device capabilities above are the exception to "controlling other apps": they are system frameworks the app is allowed to use, not other apps being driven. The other exception is iCTRL, when the user has set it up (see Other apps above).

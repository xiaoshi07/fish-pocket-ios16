---
name: browser-cli
description: Use the workbench browser for interactive sites, logins, forms, tabs, screenshots, downloads and PDFs, and to look at a site or Mini App you are building. Load this skill before running the `browser` command.
---

`browser` is a shell command (run it through `bash`) that drives this conversation's own browser: real WebKit pages, the ones the user sees in the workbench's browser tab (工作台 → 浏览器 in Chinese: name app places in the user's language). JavaScript runs, so use it where `curl` and `web_fetch` fall short: pages that render with scripts, logins, forms, anything that takes several clicks, and a site you are building (start its server, then `browser open localhost:<port>`). For public page text, `web_fetch` is enough.

`browser --help` lists the actions; `browser help ACTION` gives an action's arguments. Required arguments go in order, the rest as `--name value`. Arrays and objects are quoted JSON: `browser upload 3 '["report.pdf"]'`.

- `browser open URL`, `browser read` and every action return the page as text, with each element you can act on numbered like `[3]`. Use the latest numbers: `browser click 4`, `browser type 7 'some text'`, `browser select 2 'an option'`. Numbers change whenever the page does.
- `browser screenshot` shows the visible part as an image (`--full-page true` for all of it): for layout, pictures and charts, not to read text. It needs a model that takes images; otherwise use `--out page.jpg` to save it, or `evaluate` to measure what you need.
- `evaluate` runs a script once (`browser evaluate 'return document.title'`); `addScript` keeps one running before the site's own scripts on every page load, listed by `scripts` and removed by `removeScript`. `logs` returns console output, uncaught errors and the requests the page's scripts made.
- `request` sends an HTTP request as this browser (its cookies and user agent, no CORS) and can save the body with `--path`. `cookies`, `setCookie` and `deleteCookie` reach every cookie, HttpOnly and other sites' included. What they return can include sign-in tokens: use them for the task, never repeat them to the user.
- Files: a response the page cannot show is downloaded into `downloads/` of the working directory (`downloads` lists them); `upload` puts workspace files into a numbered file field; `pdf --path page.pdf` saves the page. Relative paths are from the working directory.
- `type` and `click` are script events, which a site that checks `isTrusted` ignores. `keys` types through the system keyboard instead: trusted `beforeinput` and `input` events (no `keydown`), and a newline presses Return. Real taps are not possible.
- Tabs are shared with the user. `tabs` lists them (`t1`, `t2`…), which one is in front and which you last used. Every action works in the tab you pass with `--tab`, or else the one you last used; your first `open` takes a blank tab or opens a new one, never replacing a page the user is on. `select_tab` brings one to the front, to take over a page the user opened or to hand one to them. Call `tabs` before opening a page again.
- Whose browser: a subagent uses its parent conversation's. A Bot's chat uses the Bot's, kept across chat parts.
- Sites usually send their mobile version. `--desktop true` with `open` or `reload` asks for the desktop one, kept for that site.
- Sign-ins are kept across launches and shared by every conversation's browser, not with Safari. If a site wants a login, ask the user to sign in in the workbench. Never type a password, card number or other secret yourself.
- The user can watch and take over at any time; when you stop, say what is on the page. A web link they tap in your reply opens in a new tab of this browser, so a Markdown link to `http://localhost:<port>` shows them a server you started.

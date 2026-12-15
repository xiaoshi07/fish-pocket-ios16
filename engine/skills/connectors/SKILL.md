---
name: connectors
description: Outside services such as GitHub, Notion, Slack, Linear, Figma or Stripe reach you through connectors the user connects in this app; a connected one's tools are mcp__<id>__*. When a request needs a service whose tools you do not have, load this skill before saying you cannot. The `connectors` command lists them and shows the user a card that connects one. A Bot chat uses list_connectors and request_connector instead.
---

# Connecting an outside service

Run these through `bash`:

- `connectors` lists every service the user can connect: its id, whether it is connected, and what it offers. A connected one's tools are `mcp__<id>__*` in your tool list.
- `connectors connect <id> --purpose '<what you need it for>'` puts a card right under the command that connects the service in a tap or two. Write the purpose as one short line in the user's language. The id or the service's name both work.

What to do:

- Offer only what the request needs, one service at a time, and only when `connectors` shows it is not connected.
- After `connectors connect`, follow what it prints: in the app, one short sentence pointing at the card, then stop. Do not explain where to tap. The card sends you a message once it is connected; then use its tools.
- When the user is not looking at the conversation in the app (a chat app, an automation), it prints that instead, and you tell them where to connect it.
- Some services sign in on their own website, and some need a key the user pastes. The card handles both: never ask for a password, token or key in the chat.
- In a Bot chat the command refuses: use `list_connectors` and `request_connector`, which show DS Bot's own card.

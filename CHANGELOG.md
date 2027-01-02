# Changelog

User-facing changes are recorded here. See [release policy](docs/development/releasing.md).

## [Unreleased]

### Added

- **Chat shows Markdown.** Messages of pots in direct chats, groups and **See as** are drawn with headings, bold, lists, tables, formulas and code with **Copy**. HTML in them shows as text and an image as its address, and nothing is loaded. Your own messages stay as you typed them, with addresses marked as links.
- **Pictures drawn by an agent.** An SVG in a message shows as a picture, and scripts and outside addresses in it are never used. In Work it is part of the page. In a chat pictures and diagrams stand between the texts as if the pot had sent them, and several together are an album. A tap opens them on the whole screen, with zoom and **Show source**.
- **Links in messages open.** A tap shows the site and the whole address first; **Open** hands it to the browser and **Copy address** copies it. An address of your own Gateway can only be copied.
- **A way back to the newest message.** A round button with an arrow shows in Chat and Work once you are more than a screen away, with the number of new messages.
- **Write to a pot while it answers you.** A message in the same chat goes into the running reply and says **Added to the running reply**. While the pot works on something else the message waits, says so and can be taken back.
- **Swipe between Chat, Work, Activity and Calendar** on a phone. The page follows your finger. On Chat a swipe to the right opens the menu. **Settings → General** can turn it off.
- **Settings → General** chooses whether each tab opens where you left it, as before, or with its list. Drafts stay either way.
- **Nothing you changed is lost by accident.** Leaving the settings of a pot, the limits, project checks, the name of this device, your profile or a group with changes asks whether to save or discard them, also when you close the browser tab.
- **Settings → General** on Android chooses the refresh rate: the system's, 60 Hz or the highest. Android may still use another.
- **Choose a folder instead of typing its path.** A new project lets pirc create its folder, in `~/pirc/projects` on the host, or takes one you find with **Browse**: one level at a time, with search, hidden folders on request and **New folder**. Folders with sign-in data are never shown. Adding a folder to a conversation has the same **Browse**. The host needs this version too; with an older one you type the path as before.
- **Work without a project.** **New conversation** on the Work page opens a standalone one at once; the row at the top chooses another host or a project. It gets a folder of its own in `~/pirc/work` with the first message, and nothing is made when you leave without one. Its agent sees only that folder, the system's programs and the usual developer tools, and the conversation says **Only its own folder** and leads to adding another. The list shows **Standalone** above the projects. **Settings → General** sets where the folders are for each host. The host needs this version too.
- **Give a conversation more folders.** **Add a folder** takes any folder in the home folder of the host, without a setting there first: read only, unless you choose **May write**. An agent can ask for one with its reason, and only you can agree. Pots cannot ask. A folder that you add or remove counts from the next message, so nothing that runs is stopped; **No access** still stops it at once.
- **Trash.** What you delete, a Work conversation, a pot or a group, stops at once and stays in **Settings → Data → Trash** for 30 days. **Restore** brings it back with its messages, memory and settings; a pot comes back paused, and works it handed over stay with their new owner. **Delete now** and **Empty the trash** remove things for good, on a host that is away once it is back. Deleting standalone Work asks whether its folder goes too; it stays unless you say so, and goes only at the final removal.
- **Files up to 100 MiB in Work.** They travel to the host in pieces, with how far they are and **Cancel**, and go on by themselves after a break. A file that is too large, or a host without room, is named before anything is sent. `PIRC_FILE_MAX_BYTES` on the Gateway changes the limit. A host with an older version takes files as before.
- **Files in chats.** The **+** in a direct chat or a group sends up to 16 files with a message, also by dropping or pasting them. A pot sees pictures as pictures and finds other files in its own folder; in a group only its members can read them. They are kept on the Gateway, so every device can open and save them. A chat node with an older version gives the pot a note in place of the files.
- **Agents hand over files.** In Work and in chats an agent can give you a file as a card with its name, its size and **Save**, or as a picture. It is a copy: what the agent changes later does not reach it.
- **All files in one place.** **Settings → Data → Files** lists what was sent in chats and, for a connected host, in Work: by conversation, kind and size, with search, **Save**, **Go to message** and **Delete**. A deleted file leaves its name in the message. The files of chats may take 5 GB for each user, which you can change there; at 80% and 95% you are told. Nothing is removed by itself, and once the space is used up new files are refused.
- **Commands that would erase everything are refused**: the home folder, a disk or the folders of the system, in every approval mode and also outside the sandbox after an approval, with a sentence that says why. Emptying a whole workspace asks in every mode, full access included. Claude Code and Antigravity follow the same rules. A script that deletes from inside cannot be recognised for sure.
- **Agents read PDF files** where `pdftotext` is installed, as it now is in the Docker image of the chat node. On your own hosts install `poppler-utils` (Linux) or `poppler` (macOS).
- **Save files.** The files and pictures of a message and everything in the **Files** panel have **Save**, folders as a zip of up to 1 GiB. Android saves to Downloads or a place you choose, or shares; macOS asks where; a browser downloads. `.git` and links are left out of a zip. Files and pictures you sent stand below the words of the message, files as cards instead of their path.
- **Activity** lists what you deleted, restored and removed for good, when and on which device. These entries stay at least 90 days.
- **New conversation on a project's page** starts one in that project.
- **Any colour for avatars.** After the given colours of a pot, a group and your own avatar stands a multicoloured one. It opens a picker, or takes a code such as `#5D7FDB`. Eyes and letters turn light or dark so that they stay readable. An older app shows the nearest given colour.
- **Edit a picture before you send it.** Tap a waiting picture and choose **Edit**: crop it, turn it or draw on it. Only the edited picture is sent, without the place and camera data of the original, and **Restore original** brings that back until then.
- When a pot asks you something in a chat, or its reply fails, its avatar shows a question mark or an exclamation mark for a moment.
- With very large text on a phone held sideways, the keyboard no longer covers Send in Work: the title bar steps aside while you type.
- A long answer that you open while it is being written stays open when it is finished.
- Your own messages have the same menu as the others. In Work it also opens on the edge of a message and on its pictures.
- **How long a pot answers** is a setting of each pot: **Short**, **Normal** or **Detailed**, under **Look and personality**. Every pot starts with **Short**.
- **Reply language.** **Settings → General → Replies** chooses the language pots and agents write to you in: that of the app, which is the default, Traditional Chinese or English. Each user has their own. When you write in another language or ask for one, they use that.

### Changed

- Pots answer as people do in a chat: the result first, and separate things in separate short messages, which arrive as they are written. One reply sends one notification, however many messages it has, also when a pot writes to you by itself.
- The reply language replaces **Agents' questions**. What you chose there is kept.
- A pot that you remove for good takes its direct conversation with it. It used to stay as a read-only conversation. Its messages in groups stay, with its name and look.
- **Removing a project frees its place on the host**, which has 200. Until now it was only hidden and went on counting. Its folder, files and conversations stay, and adding the same folder again brings it back as it was. If something still runs there the app says what. A host that is away is waited for, which the menu shows under **Hosts**. Projects you removed before count no longer either once the host has this version.
- The form for a new project lists only hosts that take projects, and asks for none when there is one. Without any it says how to add one.
- Models you use through a ChatGPT plan are listed under **OpenAI (ChatGPT subscription)** everywhere, and the list of providers no longer shows technical names.
- The three dots show from the moment a pot has your message until its answer is there, also while it uses tools. A pot that works on something else has a small gear instead of dots.
- After **Stop** in a chat nothing runs by itself. Messages that still waited stay in the chat as **Not sent**, with **Put back** into the message box and **Remove**. They used to run after the stop.
- The month in the calendar moves by weeks: drag it up or down, as far as you like. A sideways swipe changes the tab and no longer the month.
- On Android the edges of the screen belong to the system. Its Back gesture works on every page and previews the page it goes back to.
- Everything that opens moves in one way. Pages slide in from the right on a phone, also the ones that used to jump, sheets slide up from the bottom, and dialogs and menus fade with a slight scale. Closing goes back the same way. With reduced motion they only fade.
- Messages that one sender writes in a row stand close together, with one name above the first and one avatar beside the last. A pause of five minutes starts a new row.
- A folded message fades out above a button **Show full message** in its middle, in Chat and Work alike.
- The search in a conversation looks through the text as you see it, so it finds a phrase that is partly bold or code.
- Flowcharts are drawn with every node shape, subgraphs and several nodes joined by `&`. A theme or front matter in a diagram no longer keeps it from being drawn, and every kind of diagram can be read in both themes.
- Tables, diagrams and task lists have a quieter look without frames, and the columns of a table keep the side their author chose.
- The menu of selected text shows copy, select all and share. What other apps on the phone add is behind **More**, and every text field has the same menu.
- Every copy is confirmed in the same way, and the app says when it did not work.
- Opening the app or coming back to it says nothing about the connection for five seconds, as it is usually there by then.
- Your own picture and a group's are placed in the same editor as a pot's: move it, zoom and set its brightness.

### Fixed

- The sign that a pot works ends with its work. It could stay until something else changed.
- An empty message box goes back to one row when the keyboard closes or you click elsewhere. Spaces alone count as empty.
- Closing the menu of a message no longer brings up a keyboard you had put away.
- The agent's browser no longer refuses a page because an embedded frame is still loading.

## [0.11.0-alpha.2] - 2026-12-30

Mostly corrections: this version goes through the first alpha area by area. Read the upgrade notes first.

### Added

- **Message box.** Pictures waiting to be sent show as previews and other files as cards with name and size, each with a button to remove it. A tap opens a picture on the whole screen, with zoom and the other pictures beside it; pictures in a conversation open the same way.
- **While a run works**, hold **Send** and drag up to choose **Steer** (the agent sees the message after its present step) or **Queue** (after its work). A tap steers; **Settings** can make it queue. Waiting messages can be sent now, taken back into the message box one by one, or cleared.
- **Work settings**, in the panels of a conversation, hold its approval mode. The shield in the message box shows only while a conversation has full access; **Settings** can show it always or never.
- A pot's question is a card in its chat that you can answer there, and it counts in **Needs you**.
- The first message of a conversation is kept when it cannot be sent, with **Send again** and **Discard**. A message that an update refused is sent once the update is over.
- **Settings** shows what pirc has learned about each repository and can forget it.
- A model at your own address can be given a price, and a provider can be marked as one whose server sends no end signal.
- An answer of a pot up to 32 KiB is kept whole, and a longer one opens in full. A reply that was cut off is marked as interrupted, with a way to ask again.
- The event form sets reminders. A finished or undone update of pirc has an entry in **Activity**.
- The devices page says when the reverse proxy hides where pairing requests come from ([Pairing routes](docs/deploy/reverse-proxy.md#pairing-routes)).
- A new character, the slime, and two more expressions.

### Changed

- **Message box.** No shadow, one round button in one place: **Send** when there is something to send, **Stop** when the box is empty and a run can be stopped. When the box grows, the text stands above one row with attach, model and Send. The **Steer / Queue** switch of wide windows is gone; hold Send or use the right mouse button.
- Clearer icons for the four tabs, with a soft pill behind the chosen one.
- Sending from a device takes control of the conversation by itself. When it cannot, the app names the device that has it.
- The **Reply detail** of a signed-in ChatGPT account is **Medium** by default, no longer **Low**. An earlier version did not save **Low** when you chose it, so choose it again after the update if you want the shorter replies.
- The launcher icon on Android and macOS stays the dark one unless you turn on following the app's look. A choice you made before is kept.
- A new pot is limited to 5,000,000 tokens a day unless you set another limit. Pots that already have a limit keep it.
- A pot's allowance is checked when a request starts. While it does not cover the next request the message waits, and an approved increase works at once.
- When a provider answers that there is no balance or no such model, the run goes on with the fallback model and says why.
- A node takes up to 200 workspaces, and a workspace up to 100 roles. Removing a workspace in the app hides it; to free its place, [archive it on the node](docs/deploy/node.md).
- An agent that has done nothing for 30 minutes is ended, and starts again with the next message.
- Usage details are kept for 400 days, and each day's totals after that.
- An unanswered question ends by itself, after an hour in Work and after a day from a pot; the run goes on and says so.
- The app words the Gateway's and the node's messages, activity, confirmations and refusals in its own language. What is still English: answers of slash commands and a few details of background work.
- When no Chromium was found at start, or the one found is gone, the node looks for one again; it needs no restart.

### Fixed

- **Stop** ends everything a run started, tools, hooks and checks included, starts nothing more, and returns waiting messages to the draft. A run that was cut is recorded as interrupted, with what it had written.
- **Conversations** stay current after a lost connection, a restart of the Gateway or a failed reload, long ones open and scroll faster, and older pages join without gaps or repeats.
- **Checks of a project** belong to the version they ran on. A run whose files changed meanwhile stays unverified, and every finished run has a round of checks or a reason why not.
- **Switching the folder of a conversation** ends the running agent first, can be cancelled while the host is away, and leaves nothing of the old folder in use.
- **Pots** keep messages while they are paused or their host is away, sum up what they missed, and never answer twice. Retiring a pot or handing over its work shows what will be left behind, and a deleted pot's name stays in the record.
- **Calendar and schedules** use named time zones and hold through clock changes, events of several days show on each of them, editing one occurrence changes only that one, and a form stays open until it is saved.
- **Files written by an agent** replace the old one only when complete. Files that are not UTF-8 keep every byte that was not changed. A tool call that arrived incomplete is not run.
- **Checkpoints** no longer stop an agent when their space is full, and the panel can carry out a whole recovery.
- **Terminal, browser, Files and Git panels** attach again after a lost connection and say when they cannot refresh.
- **Models.** Refusals and cut answers are recognised for every provider, cached tokens and long prompts are counted by each provider's own rule, and compaction no longer repeats a request that cannot succeed.
- **Connections.** The app reconnects at once when the network returns, replaces a silent connection, and says "not sure it arrived" when an answer was lost instead of guessing.
- **Notifications** on Android and the Web are registered once and survive short failures.
- **The Web app** uses only the files of its own build, loads its fonts as a group and stays readable in Chinese offline.
- **Typing, touch and screen readers.** Enter and Escape belong to the input method while a word is being composed; large text stays whole on small phones; small controls are easier to hit.
- **Updates** across several hosts finish or go back after an interruption, check for free space first, name each host and its state, and can be cancelled until the new version starts.

### Removed

- The one-time pairing link. A device pairs through a signed-in browser only: scan the QR code under **Settings → Devices → Pair a phone** or type the Gateway address, approve in the browser, then type the 6-digit code. **Pair a new device** and **Use a pairing link** are gone, and a `pirc://pair` link or its QR code from an older build no longer pairs. Devices that are already paired stay paired. For clients of the API: `POST /api/devices` and the `devices:pair` capability of a management grant no longer exist; an older app loses only **Pair a new device**.

### Upgrade notes

- **Back up first.** The Gateway steps its database from schema 1141 to 1151 and a node from 2104 to 2105 at the first start, and an older version refuses the result: to go back, restore the backup. The node protocol (22) and the API version (2) stay. State of a 0.11.0 pre-release is not carried to 0.11.0 itself.
- **Every node takes part in this update**, because a node's database changes. On each other host the [updater must be registered and running](docs/deploy/upgrades.md#native-installs-the-updater); it backs up that node, updates it and reports back. The app names a node that is missing, and the update does not start without it: update such a node by hand together with the Gateway. A release that changes neither the protocol nor a node's database does not wait for an absent node, which then has 14 days from the moment the Gateway was updated to catch up.
- **A node on the Gateway's own host** needs its state directory registered with the updater (`--state`), or the update is refused.
- **System mode.** After the update the updater itself is moved by the account `pirc-updater`, and the administrator only restarts its service. The updater of 0.11.0-alpha.1 still logs its earlier command: do not use that one, but the two commands in [Upgrades](docs/deploy/upgrades.md#updating-a-system-mode-install-by-hand).
- **Traefik.** If you copied the earlier example, take over the new one: set `PIRC_IDENTITY_HEADER=remote-user` on the Gateway and let every other router remove `Remote-User` ([Traefik](docs/deploy/reverse-proxy.md#traefik-authelia-forward-auth-middleware)).
- `PIRC_PROXY_SECRET_REQUIRED` is turned off only by `0`, `false`, `no` or `off`. With any other value and no secret the Gateway does not start.
- A `config.json` that is a link to a file that does not exist is reported as an error, no longer read as "no settings".
- Known limits: Antigravity conversations and the new ChatGPT sign-in have been tested against stand-ins only, not with a real account. The macOS app is not notarized. In the Web app, a panel whose connection is refused keeps trying to reconnect.

## [0.11.0-alpha.1] - 2026-12-25

### Added

- **Settings → Model providers and default model → Compaction** sets how full a model's context window gets before a conversation is compacted automatically: 25% to 95% in steps of 5, one value for Work sessions and pots alike. Until you move the slider it is automatic: 80%, or 400,000 tokens when that comes first (40% of a window of a million), because models lose track of details in a very long context. Below the slider the app says how many tokens that is with your default model. Until now compaction came only when 16,384 tokens (a quarter of a small window) were left, so long conversations are now compacted earlier. Lower costs less but compacts more often and forgets details; higher remembers more, but every request costs more. Room for the reply always stays, and an agent takes a new value when it next starts ([Built-in tools](docs/guides/tools.md)).
- Releases carry the macOS app, `pirc-app-v<version>-macos-arm64.zip`, for Apple silicon and macOS 13 or later. It is ad-hoc signed, not signed with an Apple Developer ID and not notarized: [pirc for macOS](docs/deploy/macos-app.md) says how to verify, open, update and remove it, and why macOS asks for the keychain password after an update. On a Mac, **Settings → About and updates** names a newer release with the app and opens its page.
- Adding a provider in the app lets you choose which of its models to add, with a search, and change its address. The Gateway takes at most 200 models from one provider: up to that, all that were found are chosen; beyond it only the preset's default model, so OpenRouter and Vercel AI Gateway can now be added. **Base URL** starts as the preset's: change it for Ollama or LM Studio on another machine or outside the Gateway's container, or for a proxy that speaks the preset's API. When saving is refused, the dialog stays open with your choices and says why ([model backends](docs/guides/model-backends.md)).
- A provider added in the app has **Edit models** in its menu. It lists what the address serves with the saved key and saves your choice: models that stay keep their saved settings and order, new ones follow them, and a saved model the address no longer lists stays, marked, until you clear it. Removing the default or the reader model is said before saving ([model backends](docs/guides/model-backends.md)).
- For a Compose install with the Web service, a release that fixes a security advisory for the Web app waits 24 hours instead of 48, in the updater and in what the App offers, and **Settings → About and updates** lists that advisory on every client (**Affects the Web app**). A `compose.yaml` you keep yourself needs the `PIRC_WEB_IMAGE` line of the `gateway` service ([Docker Compose](docs/deploy/docker.md#in-the-app)).
- The Compose install can serve the Web app itself: a `web` service on `127.0.0.1:8788`, behind your reverse proxy, with an image that is updated and rolled back together with the Gateway and the chat node. An install you already have keeps updating without it; [add it](docs/deploy/docker.md#adding-the-web-app-to-an-install-made-before-it) once it runs a release that lists a `pirc-web` image.
- On the Web, **Settings → Devices → Pair a phone** shows the Gateway's address as a QR code and as text for the app to scan (pairing v2), with what to do on the phone, and says when a phone cannot use that address (it names your own computer, or it is not HTTPS).
- Work conversations can run your own, installed Claude Code on a Linux node. The owner switches "Run Claude Code" on in Settings, with the model providers, where each node's state is shown; a node with Claude Code 2.1.354 or newer that is signed in reads as ready, and a new conversation there offers it in the model choice. It runs in the node's sandbox, asks through pirc's approval and question cards ("Ask" or "Full access"), shows only the controls that apply, notes Claude Code's own token count and cost estimate after each turn, and is never used by pots, schedules or delegated work. pirc does not sign in for you or store any credential ([guide](docs/guides/claude-code.md)).
- Work conversations can run your own, installed Antigravity CLI (`agy` 1.6.4 or newer) on a Linux or macOS node, after you accept a notice about the risk of suspension. Sign in on the node with `pirc-node antigravity login` ([Antigravity](docs/guides/antigravity.md)). It has not yet been tried with a real account.
- A new app icon: a violet mark on a dark rounded square, on Android (adaptive and themed icon), the Web favicon and installed Web app (including the maskable icon) and the macOS app. There is a light version too. On Android and macOS the app follows its own look (**Settings → General → Appearance**, which can itself follow the system): the light icon while the app looks light, the dark icon otherwise. **Settings → General → App icon** turns that off and keeps the dark or the light icon. Android changes the launcher icon after you leave the app, and some launchers take a moment to show it; macOS changes the Dock icon at once and shows the dark icon again after the next launch. The Web app, whose installed icon cannot change, always shows the dark icon and has no such setting.
- The Android app updates itself. **Settings → About and updates → Update the app** shows when the Gateway's report holds a release with an APK that is newer than the app and has the Gateway's API version (a pre-release only while **Also offer pre-releases** is on, never a withdrawn one, inside the waiting period only after an extra confirmation). The app downloads the APK from the GitHub release into its private cache, with progress and **Cancel**, refuses a file larger than the release file's `size` or with another SHA-256, and only then hands it to Android's package installer, which checks the signing certificate and asks you to confirm. It asks you to allow "Install unknown apps" for pirc the first time, and says plainly when an APK is signed with another key (uninstall first). Android only; not on Web, macOS or the Tailscale build ([Upgrades](docs/deploy/upgrades.md#the-android-app)).
- The app opens with what it last showed. The chat and group list, the pots with their faces, the newest 50 messages of the 20 conversations you opened last, the work list, activity, the calendar around today and the Gateway's capabilities are kept on the device per Gateway and account, paint before the connection is up, and are replaced in place when the Gateway answers, without losing your place or a draft. While you see saved content the connection status says so ("Not connected to the Gateway · showing 10:42", "Updating…"), a pending approval (in the lists, and in a conversation shown from saved content) waits for the Gateway's own answer before it can be opened, and nothing you do runs from saved content. Saved content is deleted on sign-out, unpair, a changed Gateway and an account switch, is capped at about 20 MB, and is dropped by an app update. Nothing else is cached: no full history.
- A message that cannot be sent is not lost or queued. The conversation keeps the draft and says "Not sent" with **Try again** and the reason: "No internet connection" when the device reports no network, "Not connected to the Gateway" when the network is up but the Gateway does not answer. Nothing is sent until you tap.
- On the Web, **This is a shared computer, do not keep data on this device** (on the sign-in page and in **Settings → Account**) keeps the saved content in memory for the session only.
- The Web app opens with no network or a bad one: a small service worker keeps the app's own files (never API answers, sockets or sign-in) per build, and the app then paints from its saved content. A new build takes over when the old one's tabs are closed ([reverse proxy](docs/deploy/reverse-proxy.md#web-bundle)).
- **Settings → About and updates** shows how long the first chat list, conversation and work list took to appear at the last start, with the source (saved or from the Gateway).
- The app labels security advisories **Security**: under **Known problems**, on the warning banner and among what an update plan fixes. A release that waits 24 hours because it fixes one reads **Security fix** in **Settings → About and updates**.
- The macOS app notifies you while it is open and its window is not in front: a question, an approval, a budget request, a handover or a missed schedule run. A question includes the confirmations the Gateway itself asks for (a schedule, a calendar change or a memory) when the Gateway is new enough to list them. A click opens it. **Settings → Notifications** asks macOS for the permission and has a switch for each of the two categories.
- Gateway, node and updater logs now name the session, command and request involved, record runs, retries, compactions, lost node links and agent crashes, and can also be kept in rotated files with `PIRC_LOG_DIR`. They hold IDs, states, codes and durations, not what conversations say.
- The Compose install limits each service's container log to five files of 10 MB, and the Gateway, the chat node and the updater also write log files in their volumes, which stay across updates and rollbacks. A `compose.yaml` you keep yourself needs the new lines ([Logs](docs/deploy/docker.md#logs)).
- `deploy/docker/setup.sh` prepares a Compose install: it asks for the address, the user and the time zone, writes the image digests, settings, secrets and an nginx configuration, and can start pirc and check it. `docker compose` commands no longer need `--env-file pirc-images.env`; in an install you have, run the script once to add the link that makes this work ([Install](docs/deploy/docker.md#install)).
- The app keeps a short diagnostic record on the device: connection changes, failed or slow requests, commands and app errors, without messages, file names or addresses. **Settings → About and updates → Export diagnostics** saves it as a file, and nothing is sent. A failed request shows an ID that can be found in the Gateway's log.
- A message or result whose HTML holds scripts says so above it: "This content holds scripts. They do not run." The app shows such HTML without running it, as before.

### Changed

- ChatGPT sign-in now uses OpenAI's official Sign in with ChatGPT. An existing sign-in keeps working; the app asks you to sign in again to move to the new one. The account is now called "ChatGPT" in the app.
- A fallback model now steps in only after the current model has been retried (after 2, 5 and 15 seconds), and only for the rest of that run. This holds for a pot's fallbacks and for a role's model list. The next message or wake starts on the model you chose again, where a fallback used to take over at the first failure and then stay. Each switch of a pot is still logged in its activity ([Built-in tools](docs/guides/tools.md)).
- Without a default model of your own, a new conversation, pot or schedule now starts on a chosen model of the provider instead of whichever stood first in its list: for example DeepSeek V4.1 Flash on DeepSeek and OpenCode, Claude Opus 5.6 on Anthropic and GPT-6.2 Sol on OpenAI, Codex and Copilot. A default model you set still wins, a `models.json` list keeps its own order, and so does a provider you added earlier; remove it and add it again, or set **Default model**.
- A provider added in the app from a preset follows the built-in model list: after a Gateway update the models that list knows take its current thinking levels, request settings and routes, with nothing to do. The key, the endpoint, the model selection and its order, and names stay as saved; no model is added, and one the list no longer has keeps its saved settings. A custom proxy keeps its endpoint and API. `models.json` providers are used as written ([saved providers](docs/guides/model-backends.md#saved-providers-and-the-built-in-list)).
- The app pairs through a signed-in browser first (pairing v2): scan the QR code under **Settings → Devices → Pair a phone** or type the Gateway address, approve in the browser, then type the 6-digit code. The one-time pairing link still works as a second way. The macOS app opens the browser itself.
- The installed Web app follows the device's orientation instead of holding portrait.
- On Linux, only the node and the agent hold the channel between them: the builtin agent's stdin and stdout are socket pairs, and the sandbox's bridge is the init of the agent's PID namespace and keeps no copy of them; a Claude Code conversation and its status check use the same channel. A custom `PIRC_AGENT_COMMAND` keeps pipes ([sandbox](docs/deploy/sandbox-and-browser.md#private-process-channels-and-state)).
- The built-in model lists are refreshed (pi-ai 1.11.0; OpenCode Zen and Go as of 2026-12-23). Models their providers have retired are gone; dropped models their providers still serve stay. A conversation, pot, reader setting or default model that names a model the Gateway no longer serves shows it as **Unavailable** (or **Not connected** when its whole provider is signed out or removed) and says where to choose another. No other model is picked for you; the fallbacks you configured yourself still take over ([Built-in provider model lists](docs/guides/model-backends.md#built-in-provider-model-lists)).
- Long prompts are now counted at what the provider charges for them. Some models cost more once a prompt, cached tokens included, passes a threshold, and then for the whole request. The usage page, API-equivalent prices and pot budgets use those rates, and a budget sets aside the highest price a request can reach. Usage already recorded keeps its cost.
- A `cost` in `models.json` is now used, for usage and budgets, and checked: an invalid one stops the Gateway at startup, and a reload keeps the previous providers. Check that any `cost` you already have there is in US dollars per million tokens, with all four rates ([model prices](docs/deploy/gateway.md#model-backends)).
- Compatibility is by API version, not release version (P71). The Gateway also keeps and reports the release file of its own version (never as an update for itself), so an app older than an updated Gateway is offered an update. The Android app installs the newest release whose `apiVersion` is the Gateway's own, even one newer than the Gateway: an app-only fix ships as a patch release the Gateway need not install, and a release with another API version is never offered to the app. Release CI refuses a patch release (`X.Y.Z`, Z > 0, pre-releases included) whose `apiVersion` differs from that of the published `X.Y.0`, or one whose `X.Y.0` is not published.
- The Android release APK is built for `arm64-v8a` only: it runs on 64-bit ARM phones (Android 10 or later), not on 32-bit ARM or x86 devices, and is about a third of the size (36 MB against 100 MB). The asset keeps its name and the platform `android` in `pirc-release.json`. Release CI keeps the Dart debug symbols as a workflow artifact, not a release asset.

### Removed

- The Claude subscription sign-in (Claude Pro/Max) is gone: Anthropic does not permit third-party applications to offer it. The first start of this version erases the saved sign-in; other providers are untouched. The default model, pots, schedules and conversations that used it say that the model is no longer available until you choose another; nothing switches to another model by itself. A subscription token (`sk-ant-oat`) given as an API key, in Settings, in `models.json` or through an environment reference, is refused and never sent. Claude with an API key, GitHub Copilot and ChatGPT/Codex are unchanged ([Claude](docs/guides/model-backends.md#claude)).

### Fixed

- A goal pauses when its run is stopped or fails, even if a finished background task starts a new run at that moment. The notice is still delivered; it no longer keeps the goal going.
- Stopping a new conversation after its first message was sent again works. It answered with an internal error.
- A message whose attachments are too large to save in the conversation is refused with the reason, and the next message can be sent. The conversation took no more messages after it.
- On the Web, **This is a shared computer** also keeps message drafts and an unsent first message in memory only, and deletes what the browser had saved of them. Signing out, a sign-in that expires and a change of account delete them on every computer.
- A model may answer for longer than ten minutes: a request now ends when nothing new has come for ten minutes. When a reply breaks off after its text began, the text stays and the request is not sent again; one that broke off while thinking is retried as before.
- When a model request is stopped, times out or loses its node, the usage the provider had already reported is recorded once. Only a request without any report still counts with its upper bound.
- In Work, a message that may not have arrived stays above the composer with its text and files, also after you leave the page, and you can write the next one meanwhile. If it turns out not to have been sent, "Restore" puts it back into an empty composer. A node whose agent stopped while it took a message no longer reports that message as refused.
- When the answer to a chat message is lost, the app says "Not sure it arrived" and keeps the draft, instead of "Not sent". "Check status" reads the conversation again; "Send again" sends the message once more, only when you press it.
- Reordering, adding or removing entries of `PIRC_WORKSPACES` keeps each workspace's ID, so its conversations stay with their folder. An `id` that is already registered for another folder, or a folder listed twice, now stops the node from starting, with a message that names the entry ([Node](docs/deploy/node.md)).
- Work that is running goes on when the node loses its connection to the Gateway for a moment. A mode that was changed or removed meanwhile still stops its work once the node is back.
- A conversation can be written to again after a tool result with a number such as `5.0`.
- A pot whose tool was cut off by a restart can compact its conversation and go on with its next task.
- A run you stop is recorded as interrupted, not as finished, and its checks do not start.
- The Gateway answers when a client closes its connection and releases it at once, also while a write to that client is stuck.
- A model whose output limit is about as large as its context window can be used. A reply is limited to the room the conversation leaves, less a small margin, instead of keeping the whole output limit free.
- Pressing Stop ends a conversation's work also when its agent no longer answers: after 10 seconds the node ends that agent. A command that leaves a program behind holding its output no longer keeps the conversation waiting.
- A slash command you send ends when the command does, also when it starts no model turn. It could stay shown as running.
- A long conversation whose history is larger than 16 MiB opens again, up to 80 MiB. A larger one is refused with that limit, and the node stays connected.
- Messages with large images reach the agent. A message that is too large is refused with the limit it exceeds, before it is accepted, instead of stopping the agent. The default of `PIRC_RPC_MAX_LINE_BYTES` is now 8 MiB.
- A node with more than 100 workspaces, or a workspace with more than 50 roles, is told which limit it exceeds and what to do, instead of only being refused. `pirc-node archive` takes workspaces out of use and brings them back while the node is stopped, and deletes nothing ([Node](docs/deploy/node.md#archiving-a-workspace)). Only one node can use a state directory at a time; a second one does not start.
- A conversation that has collected many large images keeps going. When a model request would exceed the 8 MiB inference limit, pirc leaves the oldest historical images out of that request only, puts a text placeholder where each one was, and tells you; the saved conversation, the latest turn's images and active tool images stay. If the request still cannot fit, it says why and suggests `/compact`.
- Chinese, Japanese and Korean text counts as at least one token per character when pirc estimates whether a conversation still fits the model.
- A model request that could not reach the node's inference socket, and so was never sent, is tried again instead of ending the run.
- A model provider's HTTP status is no longer lost when it refuses a request, so a busy or failing provider (408, 409, 429, 5xx) is tried again or its fallback model used.
- New work of a pot takes its budget from the day and month of the Gateway's time zone, as the budget check does, not from those of UTC.
- Stopping a conversation while it is being created takes effect at once. It could wait up to five seconds.
- A node no longer stops answering when a session's memory is written at the same moment a command is sent to its agent: the two could wait for each other for ever.
- A node keeps at most 8 MiB of recent events per session in memory. Only their number was limited, so large tool results could add up.
- A message with a Markdown table whose delimiter row has another number of columns than its header shows that table as text. It could not be shown at all.
- The folded preview of a long message keeps the space after bold, italic or linked text.
- A reply a model provider cuts short on the OpenAI Responses API counts its tokens, and is recorded as stopped by the length limit.
- On the Web, typing in a chat no longer stalls because the message field measured the draft in another text style than the one it draws. The first use of some characters can still make a short pause while their font loads.
- The app's licence page now has the notices of the KaTeX math fonts and the Lucide icons.
- Where `pirc-updater` installs updates (Compose and release archives), a release that fixes a security advisory for coding nodes waits 24 hours instead of 48, whether or not one is connected, as one for the Gateway or the chat node does, and the App and the updater count alike. Before, a fix for coding nodes alone was shown as ready after 24 hours while one was connected, and the updater held it for 48. A fix for the chat node now shortens the wait in the App also while the chat node is disconnected, as in the updater. The advisories listed are unchanged.
- The update sheet and its confirmations state the waiting period of the release offered: 24 hours for one that fixes a security advisory, not "normally wait 48 hours". "1 hour ago" is no longer written "1 hours ago".
- A provider added in the app keeps the context window, output limit and image input that were found for its models. Only their names and thinking were saved, so every model was taken to hold 200,000 tokens, write at most 32,000 and read text alone. An output limit of more than half the context window is saved as 32,000 tokens, or a quarter of the window if that is less, so that the request has room. When an older app adds a preset, an updated Gateway takes the limits and image input of its models from the built-in list. For a preset's provider added before, it does the same, and turns thinking on where the list has it, for each saved model that holds all three of 200,000 tokens, 32,000 tokens and text alone; other saved limits are kept.
- Ollama and LM Studio can be added in the app. It sent their names as presets with a built-in model list, which the Gateway refuses. Their preset addresses (`http://localhost:11434/v1` and `http://localhost:1234/v1`) are as seen from the Gateway: for a server elsewhere, and for a Gateway in Docker Compose, change the **Base URL** when you add it.
- Replacing a provider's API key changes the key and nothing else. The app saved the provider again from its model IDs alone, which dropped its preset, model names and limits, thinking, image input and the routes of OpenCode models; an updated Gateway keeps them when an older app replaces a key too. If you replaced a key before, an updated Gateway gives the preset's settings back by itself when the provider's ID is still the preset's (such as `deepseek` or `openrouter`) and its endpoint is the preset's own; model names are not restored. Under another ID, remove that provider and add it again under the same ID, then set **Default model** again if it was one of its models. The app can add only its presets, each with the preset's API: do not remove a custom endpoint that uses another API, but define it in `models.json` under the same ID ([model backends](docs/deploy/gateway.md#model-backends)).
- **Replace the API key** no longer accepts an empty key, which removed the saved one. A refusal or a lost answer stays in the dialog with what you typed, and closing an account sign-in before the Gateway has answered cancels it.
- Claude and GPT models on OpenCode Zen and Go offer the thinking levels their makers give them and are asked to think in the form those models accept. Claude 4.7 and later could be refused with `"thinking.type.enabled" is not supported`, and GPT models offered **Minimal**, which some refuse, and lacked **Extra high** and **Max**. A level you chose that a model no longer offers is sent as the nearest one it has. An OpenCode provider you added earlier gets these too.
- **Medium** on DeepSeek V4.1 Flash now thinks at high, as DeepSeek defines it; on DeepSeek's own API it was sent as **Low**. On OpenCode, DeepSeek V4.1 Flash (Zen and Go) and V4 Pro (Zen) now stop thinking when thinking is off, as it is for titles, summaries and other short requests (they went on thinking), and offer DeepSeek's levels, **Max** among them. A DeepSeek or OpenCode provider you added earlier gets these too.
- GLM-5.3, GLM-5.3-Flash and GLM-5.4 on **Z.ai Coding Plan** now think at the level you choose, and offer **Medium**, which Z.ai runs at high; a provider you added earlier gets both. Until now no level reached Z.ai, so every request ran at its default, **Max**: **High** now runs at high and **Low** at low. These models cannot stop thinking, so thinking **off**, as used for titles, summaries and other short requests, now asks for low. GLM models saved from an older list are asked in Z.ai's form too: off can stop GLM-4.7 and GLM-5.2, and GLM-5.2 takes your level. In `models.json`, a model on `api.z.ai` with `compat.supportsReasoningEffort` now sends its level: Z.ai's standard API takes only low, high and max for GLM-5.3 and later, so map the other levels in `thinkingLevelMap`. A `zai` format server that is not Z.ai is sent `enable_thinking` as before. This follows Z.ai's documentation and has not been tried against Z.ai.
- Thinking **off** on MiMo V2.6 models on OpenCode Zen and Go now asks them to stop thinking in Xiaomi's own form; they went on thinking, for titles, summaries and other short requests too. These models offer **High** alone, as Xiaomi gives them no other level, and a level you chose before is sent as High. An OpenCode provider you added earlier gets this too.
- The red note about a model that is gone names the model, or every model it is about, instead of saying "this model": under the default model and the reader model, in the model choice of a Work conversation and in a pot's model settings.
- Model providers go by their names everywhere: the model choice of a Work conversation, its context panel, the providers page and the model approval sheet showed IDs such as `openai` (or `Openai`) where other pickers said **OpenAI**. A provider you named yourself now shows exactly as you wrote it.
- A new Work conversation whose first message said **Not sent** can be changed and sent. Changing the text, model, thinking level, project or attachments was refused from then on, and so was sending the same message with its attachments again. The same message still goes out only once; a changed one replaces it (an empty conversation made for the unsent one is deleted), and when the earlier message turns out to have been sent, its conversation opens and your change stays in the draft. The saved draft is also what you see again after restarting the app.
- On the Web, the approval links `/?pair=<id>` and `/?nativeManagement=<id>` open their approval page. The built app showed its start tab instead. A link with a value that cannot be decoded no longer breaks the page it opens.
- The QR code of a one-time pairing link is named in the app's language to a screen reader.
- The Linux quick start's nginx example has the proxy rules a phone needs to pair and to stay paired.
- A screen reader now gets the approval page's 6-digit code, digit by digit, and a new device's one-time link without pressing them.
- A time on another day in another year now shows its year, and the expiry of a new device's one-time link shows its date: it showed the clock time alone.
- The Web app can pair a phone again. **Settings → Devices** is shown on Web, which has had no page to make the first pairing link since the old Web app was deleted: the browser is the owner, so it lists and removes devices and does **Pair a new device** with no management grant to ask for. The link and QR code (`pirc://pair?url=<the page's origin>&token=…`) show once, with the new device's lifetime, and the token is not stored or logged. The native app still needs an approved management grant. This is pairing v1; M11 replaces it with pairing v2.
- When the app cannot read its saved sign-in (the Android credential store fails, or the macOS keychain prompt is refused), it says so and offers **Try again**, and keeps the pairing. It stayed on its loading page until it was restarted.

### Security

- Update the bundled QuickJS, which runs `ptc` scripts, through `rquickjs` 0.15 (RUSTSEC-2026-0709). With the newer engine a script can no longer catch an `InternalError`: it ends the script.

### Upgrade notes

- Back up first. The Gateway steps its database from schema 1136 to 1141 at its first start, and an older Gateway refuses the result: to go back, restore the backup. The node's database, the node protocol (22) and the API version (2) are those of 0.11.0-dev.2. State of a 0.11.0 pre-release is not carried to 0.11.0 itself.
- The step to schema 1137 replaces each pot's old colour or picture with a default creature and releases the old pot pictures. Save pictures you want to use again before upgrading. Group, thread and user avatars keep their appearance.
- On Linux, upgrade a `0.11.0-dev.2` native **system-mode** installation [by hand](docs/deploy/upgrades.md#native-installs-the-updater). The new backup job runs as the service account and needs a new unit and polkit rule.
- Update the Gateway, the chat node and every coding node. An older node stays connected, but what this version adds for conversations needs the node's update too.
- `PIRC_WORKSPACES`: a folder listed twice, or an `id` already registered for another folder, now stops the node from starting. So does an invalid `cost` in `models.json` for the Gateway. Check both before you update.
- Restore archived workspaces before you go back to an older node: it does not read the archive list and registers them again.
- Behind your own reverse proxy, let the proxy state the client's address and name that header in `PIRC_CLIENT_ADDRESS_HEADER`; pairing limits and the approval page use it ([Client address](docs/deploy/reverse-proxy.md#client-address)).
- Known limits: Antigravity conversations and the new ChatGPT sign-in have been tested against stand-ins only, not with a real account. The macOS app is not notarized.

## [0.11.0-dev.2] - 2026-12-14

### Added

- A Linux quick start, [`docs/deploy/quickstart-linux.md`](docs/deploy/quickstart-linux.md): one path from a blank Debian 12 or Ubuntu 24.04 host to the first pot, with the accounts, environment files, systemd units, nginx and Authelia settings, and every environment check in one place.
- An AppArmor profile for bubblewrap, [`docs/deploy/apparmor/pirc-bwrap-native`](docs/deploy/apparmor/pirc-bwrap-native), for native Linux nodes on Ubuntu 23.10 and later, where AppArmor restricts unprivileged user namespaces and no agent can start. It allows user namespaces to `bwrap` alone, the way the Chromium profile does for the browser, so the Ubuntu 24.04 advice to turn `kernel.apparmor_restrict_unprivileged_userns` off for the whole system is gone from the deploy docs. CI loads the same file under the restriction and runs the native sandbox tests with it ([sandbox-and-browser.md](docs/deploy/sandbox-and-browser.md#ubuntu-2310-and-later-an-apparmor-profile-for-bubblewrap)).
- Releases ship Linux archives for x86_64 and arm64 (`pirc-v<version>-linux-x86_64.tar.gz`, `pirc-v<version>-linux-arm64.tar.gz`) next to the macOS one, with the same layout: `pirc-gateway`, `pirc-node`, the Web client and the notices. They are built on Debian 12, so they need glibc 2.36 or newer (Debian 12, Ubuntu 24.04 or newer), and the agent sandbox needs bubblewrap. All native archives are now built with the `archive` install kind.
- Management grants can be bound to one stored object (an update plan or an export selection, `plans/updates.md` step 6b). The browser approval shows a summary the Gateway wrote from that object, the requesting device claims the grant once and must name the object's digest, and the grant is spent once, only for an object with the same digest. A grant without a binding is unchanged. Nothing creates a bound grant yet; updates and exports will.
- Five secrets can be given as files: `PIRC_NODE_TOKENS_FILE`, `PIRC_NODE_TOKEN_FILE`, `PIRC_PROXY_SECRET_FILE`, `PIRC_VAPID_PRIVATE_KEY_FILE` and `EXA_API_KEY_FILE` name a file that holds the value, which is read once at start ([Secrets in files](docs/deploy/secrets.md#secrets-in-files)). The node closes those files to agents. Setting both forms, or a file that cannot be read, stops the start with the variable's name.
- Docker images of the Gateway and the Node (`ghcr.io/mozufu/pirc-gateway`, `ghcr.io/mozufu/pirc-node`), built and smoke-tested by CI. Release CI pushes them and lists their digests in `pirc-release.json` once the owner turns image publishing on; until then a release lists no images.
- A Docker Compose install for an always-on Linux host, with the Gateway and the chat node ([Docker Compose](docs/deploy/docker.md)). The images are referenced by digest from `pirc-images.env`; the chat node runs its agent sandbox in the container with the documented seccomp and AppArmor settings.
- `pirc-updater`, run by hand on a Compose install (`docker compose --env-file pirc-images.env run --rm updater compose update <version>`, also `status` and `rollback`), updates the Gateway and the chat node to a release it checks on GitHub itself, keeps the previous image file, and returns to it when a new service does not keep running. Each update is recorded as a plan in a journal, so an interrupted one is finished or rolled back. Before swapping it backs up the Gateway's and the chat node's state into the `pirc_updater` volume (the last three snapshots are kept), and restores it when the update rolls back. Existing Compose installs: take the new `compose.yaml`, whose updater mounts `pirc_gateway` and `pirc_chat`, and run `docker compose --env-file pirc-images.env up -d updater`; without those mounts the updater refuses to update.
- The Compose `updater` service now runs all the time and answers the Gateway on a Unix socket that only the Gateway and the updater can reach (`PIRC_UPDATER_SOCKET`). Through it the Gateway can prepare an update plan (the updater checks the release on GitHub and pulls the images itself), open a management request bound to that plan, pass on the owner's consent once the grant is spent, and cancel (`/api/updates/plan`). An approved plan drains the Gateway: it reads the release on GitHub again, then the Gateway stops starting runs (a message is refused with `409 update_draining`, wakes and schedules wait) until no run is in progress, and lifts the fence when the plan ends. Once drained, the updater backs up, swaps and recreates the services, and the new Gateway lifts the fence when the plan is done. Existing Compose installs: run `docker compose --env-file pirc-images.env up -d` from the install directory to start it.
- The App approves updates on a Compose install. **Settings → About and updates → Install an update** prepares the offered release through the updater and opens an update sheet: the plan's summary and digest, the waiting period, **Update now** or **Update when idle** with a deadline, and what to do if runs take longer than 10 minutes to finish. The approval is a browser approval bound to the plan's digest. While the Gateway drains, the Chat and Work tabs show a banner, and a message refused with `409 update_draining` stays in the composer to be sent again.
- **Stop at the next tool boundary** now works for an update whose drain runs past 10 minutes: each run finishes its running tool call and stops; the update is cancelled if runs still go on 5 minutes later.
- `pirc-updater` updates native installs too (a release archive under systemd or launchd), in same-user mode or, on a Linux server, in system mode, where it runs as its own account and the services cannot rewrite their executables. `pirc-updater install` registers each service; an update unpacks the new release into `<root>/releases/<version>`, backs up the state, moves the `current` link and restarts the services, and moves the link back and restores the state when a service does not keep running. The App approves native updates as it does Compose ones once the Gateway has `PIRC_UPDATER_SOCKET` ([Upgrades](docs/deploy/upgrades.md#native-installs-the-updater)). Release archives now hold `bin/pirc-updater`.
- After an update is done, the updater updates itself to the release's updater as a step of its own, and goes back to the previous one if the new one does not answer within 60 seconds: on Compose through a one-off container of the new image, on a same-user native install through a job outside its service. A system-mode native install logs the one command to run as root ([Docker Compose](docs/deploy/docker.md#the-updater-itself), [Upgrades](docs/deploy/upgrades.md#native-installs-the-updater)).
- The updater updates the Gateway host only, so the App refuses to prepare or approve an update that changes the node protocol or a node's database while another node is registered (`422 update_refused`, naming the nodes); update those by hand with the Gateway. Updates that change neither go ahead.
- The Web app approves updates in the browser itself when the owner has no paired device: it asks to confirm the version, and the Gateway takes that consent only from the signed-in browser (`POST /api/updates/plan/browser-consent`). Once a device is paired, updates are approved on it only.
- An update plan that expired before it started can be approved again without downloading it again (`POST /api/updates/plan/renew`, **Approve the update to … again** in the App): the updater reads the release again and checks that the images are still on the host.

### Changed

- A new pot that only answers now starts with its automatic review off, instead of every 2 days; "Watch and suggest" and "Can start work" keep 2 days. In the create form the review follows the reach you pick until you choose a review interval yourself; after that, changing the reach leaves your choice alone. You can still turn the review on for a pot that only answers. `POST /api/pots` applies the same default when `autonomy` is left out. Pots that already exist are not changed.

### Fixed

- Settings → About and updates (and `GET /api/updates`) now follow a Chromium that is installed or upgraded while the node runs. The node told the Gateway about its host Chromium only when it connected, so the old status stayed until the node reconnected. The node now looks at its Chromium every hour and after each browser launch check, and tells the Gateway when the status changed; an open About page refreshes. It needs no node protocol bump, and no Chromium is started for it.
- On a device set to Simplified Chinese (zh-CN, zh-Hans, zh-SG) or plain Chinese, the app's own text was Traditional Chinese but Flutter's built-in strings (dialog buttons such as OK and Cancel, search, tooltips, date pickers) and weekday and month names were Simplified. Every Chinese system locale, Hong Kong and Macau included, now shows Traditional Chinese (Taiwan) for both. The app has no Simplified Chinese text.
- The page that asks to update the app links the release a newer Gateway runs even when that release is a pre-release and pre-releases are not offered: it is already installed, so the link is not an offer.

### Removed

- The old Svelte Web client (`apps/web`) is deleted from the source tree. It was already refused by the Gateway with `426` and not packaged; the Web bundle is the Flutter Web build of the app.

### Upgrade notes

- A Docker Compose install made before `pirc-updater` existed needs one more line in `pirc-images.env`: `PIRC_UPDATER_IMAGE=ghcr.io/mozufu/pirc-updater@sha256:<digest>` from the release's `pirc-release.json`. Without it the new `compose.yaml` refuses every `docker compose` command, `up` included ([Docker Compose](docs/deploy/docker.md#updating)).

## [0.11.0-dev.1] - 2026-12-09

### Added

- Release versions may carry a stage: `0.11.0-dev.N`, `-alpha.N`, `-beta.N` or `-rc.N` (in that order, all before `0.11.0`). A staged version is published on GitHub as a pre-release and is offered only with **Also offer pre-releases** on; the updater, the apps and the release scripts read versions by one rule.
- Explicit pots Start in Web and Android: authorize a written instruction in a dedicated same-workspace execution conversation, with backend-attributed “From pots” messages, progress/results, takeover fences and execution-scoped Stop. Tracking and reading still never execute work; autonomous observation/dispatch remain unavailable.
- Durable one-shot dispatch identities and fail-closed recovery. Uncertain sends are never automatically replayed; pending Stop is reconciled when its Node reconnects.
- The Gateway checks GitHub for new pirc releases and advisories every 12 hours and serves what it found, with its own version and each node's, on `GET /api/updates`; the Gateway settings `checkForUpdates` and `alsoOfferPrereleases` and a check on demand are in the API (`PATCH /api/updates/settings`, `POST /api/updates/check`). Nothing is installed. Requests are plain GETs that send nothing about your installation.
- The apps show it in **Settings → About and updates**: the app, Gateway and node versions, the advisories that apply, the newest release with its summary, **View release** and the manual steps for the Gateway's install kind, and the two check settings with **Check now**. An advisory that asks to update now or is high or critical shows a banner on the Chat and Work tabs, which can be hidden per advisory. An app refused with `426 client_upgrade_required` names the release that matches the Gateway and links it; the Web page offers to reload.

- Each release's node carries the oldest Chromium it starts (131.0.6778.0 in this release; the owner raises it when a Chromium fix matters). The node reads the version with `<chromium> --version` before starting a browser. A Chromium that is older, or whose version cannot be read, is not started: the browser tools and `web_read` page reads (each starts the same Chromium) fail with "Could not start the browser" and the reason, and **Settings → About and updates** shows each node's Chromium and that its browser tools are off. The node keeps working otherwise; `web_search` starts no browser and is not affected. Nodes report it in their host report (`chromium` on `GET /api/updates` nodes); no node protocol change. If your Chromium is a wrapper that does not print its version, set `PIRC_BROWSER_EXECUTABLE` to the Chromium binary itself.

### Changed

- The web bundle in the release archives and the Nix package is now the Flutter Web build of the new app (the old Svelte client, which this Gateway refuses with `426`, is no longer packaged). It loads CanvasKit and its fonts (Roboto, Noto Sans TC, emoji, symbols) from the bundle, with a content security policy without inline scripts, registers no service worker, and the NixOS nginx virtual host revalidates its files (`Cache-Control: no-cache`). Release builds need the pinned Flutter SDK (`PIRC_RELEASE_FLUTTER`); the Nix package no longer needs the Bun dependency hash.
- Every outbound connection of the Gateway (model calls, provider logins, web search, Web Push, update checks) now follows one proxy rule: `HTTPS_PROXY`/`HTTP_PROXY`, falling back to `ALL_PROXY`, with `NO_PROXY` exceptions; loopback is never proxied and an invalid proxy variable stops the Gateway from starting. Update checks, web search and Web Push previously always connected directly.
- Remove the legacy per-session observational memory and its `features.observationalMemory` settings, panel state and commands. Session handoffs, repository memory (`features.workspaceMemory`), workspace search and `recall` remain; compaction uses the regular compaction thresholds.

### Fixed

- Report failed or uncertain initial message admission truthfully, and allow Stop while admission hooks are pending. The complete first-send recovery flow is still in progress.
- On Linux hosts that pipe kernel core dumps to systemd-coredump or apport, a crashed browser renderer no longer keeps its tab or iframe hanging for minutes while the kernel dumps its memory; Chromium now starts with core dumps disabled and the page fails as a crash.
- Include the project AGPLv3 license in native/Web release archives and Nix packages, alongside existing third-party notices.
- Pots and model approvals accept the `max` thinking level that sessions already accept.
- Provider prompt caching works again after a conversation is compacted: the source envelope keeps the same boundary on every request of a session.
- The Gateway answers an unknown route with 404 in its usual error body (`{"error":{"code":"not_found","message":…}}`) instead of a differently shaped one.
- The Gateway reads and validates the models file before it opens the database, so a bad `models.json` fails startup at once with its own message. A schema migration logs one info line with the old and new version, and a node refused for another protocol logs a warning naming both versions (once a minute per node).
- A node's attempt to connect to the Gateway gives up after 10 seconds instead of waiting for the kernel's retries. A node whose protocol the Gateway rejects retries with a delay that doubles from 6 seconds up to 5 minutes (it logs an error the first time and warnings after); the delay resets once the node registers.
- The Web and Android apps' hints socket reconnects after any close except a refusal of credentials, and shows Connected only while it is open. The Gateway accepts the `client` query on that socket, since a browser cannot send the `X-Pirc-Client` header on a WebSocket.
- A message a pot could not answer (for example because the model's context window is too small for the reserve) now gets a notice in its thread with the reason, instead of silence.
- The node creates its private state directories with mode 0700 whatever its umask is, and starts the shells, terminals and tools it runs with default signal handling, so Ctrl-C works in a terminal of a node started by `nohup` or an init script.

### Security

- Update the bundled SQLite to 3.54 through `rusqlite` 0.43 (RUSTSEC-2026-0459), and `p256` to 0.14, which no longer uses `crypto-bigint` 0.5 (RUSTSEC-2026-0387).
- Update the other Rust dependencies (among them `tokio` 1.54, `rustls` 0.23.47, `serde_json`, `url`, `zerocopy`) and Dart packages (among them `go_router`, `vector_graphics`, `lucide_icons_flutter`, `qr`) within their compatible versions.
- Update the Android app's libraries within their compatible versions: OkHttp 5.4.0 and the UnifiedPush connector 3.3.6; build with Gradle 9.3.1, the newest version the Flutter SDK supports.
- Check RustSec advisories, licenses and crate sources with `cargo deny` in CI; allowed exceptions are listed in `deny.toml` with a reason and an expiry date.
- Check the Dart and Flutter packages (`pubspec.lock`), the Bun lockfile and the Android Gradle dependencies against the OSV advisory database with `osv-scanner` in CI; allowed exceptions are listed in `osv-scanner.toml` with a reason and an expiry date, and an expired exception no longer hides its advisory.
- Gradle verifies the downloaded dependencies of the Android build against `apps/app/android/gradle/verification-metadata.xml` and the Gradle distribution against `distributionSha256Sum`.
- Update the Web client's `dompurify` (3.5.0), `vite` (7.3.7) and `vitest` (3.2.6) and the lockfile's `undici`, `ws`, `ip-address`, `source-map-js` and `zod` within their compatible ranges, for known advisories.
- Add `SECURITY.md`: report vulnerabilities privately through GitHub.
- Work a pot opened never reads or writes the user's assistant memory (notes, USER proposals, memory search and remote recall) while the pot directs it, also when its mode gives full assistant access; it reads only the approved USER entries. Once the user takes the work over, the usual rules apply.
- Pots and every work session a pot opens browse with a temporary profile that starts with no logins and is deleted once its browser exits. A pot setting, **Keep browser logins** (off by default), keeps one profile per pot instead; it counts as sensitive access when pirc checks a pot's capability combination. Approval cards for a pot's page and browser calls say which of the two the call uses.
- When a pot is deleted, work it opened that is still open is handed to the user and stays under the approval gate with the Strict preset at the trust it had; its approval cards name the deleted pot.
- A pot that changes its own autonomy review or thinking level no longer ends the user's pending approval cards, time-limited approvals or admitted instructions; these changes and reminders show the origin and trust of the run that made them in the pot's activity.
- A pot reads and notes observed events only while it is active and its reach and observe scopes still cover the event.
- Pushes about pots carry fixed text: none carries a work title, model, note or other text a pot wrote or chose.
- The field that sends typing to a browser you took over (Web and Android) no longer autocorrects, suggests words, changes quotes or dashes, or lets the keyboard learn what you type, since it can carry passwords.
- The agent's browser refuses every address that is not `http`, `https`, `ws` or `wss` at its host check, also for frames and requests a page starts (for example `file:` and Chromium's own pages); documents a page makes itself (`about:blank`, `data:`, `blob:`) still load.
- Repository memory learned from a pot's session or its work is recorded as external. It is never placed in a session's prompt or recalled by an agent; it stays listed in the repository memory view so you can forget it. A Node of an earlier version does not read a repository memory ledger that holds such an entry.
- A pot's session retires only repository memory learned from pots; entries learned elsewhere stay until another session replaces them or you forget them.
- The assistant's memory search and recall never return repository memory learned from a pot's session: the Gateway keeps no copy of it.
- A pot's own session never reads or writes the user's assistant memory (notes, USER proposals, memory search and remote recall), also when its mode gives full assistant access; it reads only the approved USER entries.
- A work session's first instruction from a pot runs only on a model the pot may still start directly, or one the user approved for that start.
- Titles, targets, reasons and names a model chose appear in the Gateway's messages to a model as a quoted value, so they cannot pass for the Gateway's own words.
- A pot no longer reads the answer of work it may not direct any more (the pot paused or archived, the work taken over, or its location removed, narrowed or made read-only); it sees only where the run stands. A pot removed from a group gets none of the group's queued wakes and posts no reply into it.
- Sandboxed commands get their own IPC and host-name namespaces on Linux (and a cgroup namespace where the kernel has one), and cannot use POSIX shared memory on macOS.
- The node turns off core dumps of itself and everything it starts as soon as it starts, and on Linux other processes of the account can no longer read its memory or attach to it.
- Every message a model sees that is not your own words, including scheduled runs, interruption notes, background task notices and compaction summaries, is shown inside the source envelope with its origin and trust.
- The app loads a message's remote images only from public addresses, checks every redirect the same way and sends no cookies or referrer with them (Android and macOS; the Web build follows with the Web cutover).
- A node with a missing or wrong token is refused with HTTP 401 before its connection becomes a WebSocket.
- A pot's instruction into work runs only while the work is still that pot's; after a handover to another pot, the first pot's queued instructions are refused.
- A schedule keeps who proposed it: runs of a schedule you made start in your clean context, and runs of one a pot proposed start at the trust the pot had when it proposed it.
- A review interval or thinking level a pot set for itself keeps the trust of the run that set it, so its autonomy reviews are not treated as clean until you save the setting yourself.
- Approving a pot's budget request raises its limit for the window it asked about only; the limit you set stays as it was.
- Revoking a paired device ends the terminals it opened on every node and releases the control it held, also on a node that was offline when you revoked it.
- Continuing a checkpoint recovery checks the same things as starting a conversation, including that the workspace's mode is available.
- On the OpenAI Chat route, images a tool returns reach the model behind the source envelope, naming the tool calls they came from.
- A session's repository memory reads and writes are limited to its own workspace's ledger, also among sessions on the same node.
- A pot's instruction into work is decided again just before it runs, also after it waited in a queue behind a running turn: if the user took the work over, paused, archived or deleted the pot, or narrowed its permissions in the meantime, the instruction is not run, and the session notes that. A first instruction's model and thinking level are applied only then.

### Upgrade notes

- Back up Gateway, Node and client draft state before the next upgrade. Gateway schema 1135 and Node schema 2104 include durable first-message preparation, attachments, admission, Stop/delete recovery and explicit retries. Web/Android recovery is integrated but remains gated pending full acceptance; private draft formats are version 3. The seven-day expiry applies only to unaccepted Gateway staging. Node protocol 22 requires updating Gateway and all Nodes together. A node now also reports its version, platform, schema and install kind when it registers; a node built before that is listed as "version unknown". Browser profiles of pots now live under `pots.d/` (temporary) and `pots.kept.d/` (kept); the earlier shared `pots` profile is not removed automatically and may hold logins, so delete it by hand. These changes are not part of the 0.10.0 tracking-only release.
- A node whose token the gateway refuses now sees HTTP 401 on the handshake instead of a WebSocket close 4401; its log still says the gateway refused its credentials. Older nodes log the 401 as a connection error and keep retrying, so check `PIRC_NODE_ID` and `PIRC_NODE_TOKEN` if a node does not appear.
- The Gateway now refuses to start when an entry of `PIRC_TRUSTED_PROXIES` is not an exact IP address: ranges such as `127.0.0.0/8` and host names are refused with a message naming the entry. They never matched a peer, so every request through such a setting was already refused; list the proxy's exact peer addresses (for example `127.0.0.1,::1`).
- A browser WebSocket upgrade (the events, hints, terminal and browser-view sockets) without an `Origin` header is now refused with HTTP 403 before the upgrade, as one with a disallowed `Origin` already was. Make sure a reverse proxy passes `Origin` through unchanged. Connections that use a device token and node connections are unaffected.
- Every outbound connection of the Gateway now follows `HTTPS_PROXY`/`HTTP_PROXY` (or `ALL_PROXY`) and `NO_PROXY`. Web Push and web search used to connect directly; with a proxy set, add hosts that must stay direct to `NO_PROXY`, for example a UnifiedPush or ntfy server on your own network ([Outbound proxy](docs/deploy/gateway.md#outbound-proxy)).

## [0.10.0] - 2026-10-25

### Added

- Remove idle Work workspaces from the Gateway without deleting node files, sessions or memory. Adding the same canonical path again restores its existing identity; linked projects retain the offline link.
- Opt-in, progress-only pots tracking in Web and native Android: durable responsibilities with finite budgets, sourced suggestions, canonical tracking tasks and fenced pause/takeover controls. Tracking never starts an agent; automatic execution is not available in this checkpoint. Gateway schema 1010 requires a state backup before upgrade.
- Unpublished Rust foundations: pure `pirc-llm-types`, explicitly configured `pirc-llm` transports with optional default-off OAuth, and a host-driven `pirc-agent-loop` state-machine checkpoint. Production agents drive their existing run through `pirc-agent-loop` without changing events, persistence or the authenticated inference route.
- Reusable overlapping tool waits, snapshot-bound history rewriting independent of the memory backend, and standalone `pirc-tool-schema` validation/documentation helpers. Existing tool policy and memory storage remain host-owned.

### Changed

- LLM transports now use catalog-free runtime requests and structured completion, cancellation and failure outcomes. Provider wire formats, partial streaming snapshots and cancellation behavior stay compatible; tool argument ownership and SSE buffering avoid unnecessary copying.

### Fixed

- Saturate aggregated LLM usage counts instead of overflowing on extreme provider values.
- After a session write fails, later prompts end at once instead of calling the model for a reply that could not be saved.
- Android removes already-missing terminal tabs correctly in Traditional Chinese while preserving genuine close errors.
- Android keeps standard keyboard event names and key codes in Traditional Chinese, restoring native document shortcuts and remote browser Enter/Tab/Escape, deletion and IME submit.
- Android native modal dialogs with author `inset:auto` position independently of their former DOM parent layout, keeping controls aligned with their hit targets.

### Upgrade notes

- Back up Gateway state before schema 1010 migrations; older Gateways cannot open the migrated database. Update Gateway, Nodes and client assets together. Node protocol 14 and Node schema 2002 are unchanged from 0.9.3. Pots tracking remains opt-in and cannot execute tasks automatically. See [upgrades](docs/deploy/upgrades.md).
- The Rust libraries remain unpublished on crates.io. Android remains a beta preview; macOS archives are not Developer ID signed or notarized.

## [0.9.3] - 2026-10-23

### Added

- Web and Android calendars with month/week/day views, ordinary events, reminders and confirmed Agent proposals.
- Agent checkpoints and reviewed recovery into an isolated workspace, with Web/Android previews and continuation; the original workspace is never overwritten.

### Changed

- Session handoffs and repository memory use separate, provenance-checked journals. Existing repository memory requires explicit activation after stopping older writers.
- Web and Android show one collapsed activity row per response; thoughts, scripts and tool results expand on request. Answers, confirmations and failure summaries stay visible.

### Fixed

- Avoid memory activation deadlocks between concurrent agents and support large repository histories without exhausting the shared parse cache. Memory panels report activation state explicitly.
- Update Rust TLS verification dependencies for distrusted emSign certificate paths (RUSTSEC-2026-0382 and RUSTSEC-2026-0383); rebuild and restart the gateway and all chat/coding nodes.
- Android native HTML documents handle modal dialogs, backdrop dismissal, authored dialog positions and partial document roots; scripted focus reveals off-screen controls again.

### Upgrade notes

- Upgrade Gateway and all Nodes together (node protocol 14); back up state before Gateway schema 1008 and Node schema 2002 migrations. See [upgrades](docs/deploy/upgrades.md).

## [0.9.2] - 2026-10-20

### Added

- English and Traditional Chinese settings for Web and Android, including native notification and quick-reply controls.
- New conversations open immediately and stay local until the first message is sent; abandoned drafts do not enter the session list.
- Android app icon update, terminal pinch/Ctrl-key zoom and mobile extra keys.

### Fixed

- Harden sandbox process channels and private state/cache protection; new sandboxes also isolate registered same-account node/gateway directories. Restart existing sessions to apply the policy changes.
- Improve Android keyboard stability, loading indicators, agent labels and interactive document rendering, forms, dialogs and navigation.
- Add approval-mode warning icons, fix Web source-file line/gutter alignment, and make automatic session naming retry with a fallback.
- Refresh built-in provider model catalogs and preserve native API routes on supported official endpoints.

### Notes

- Android remains a beta preview using the existing Release signing identity. Real-device keyboard behavior and remote background push still need acceptance testing.

## [0.9.1] - 2026-10-19

The first published release with the 0.9.0 changes below (0.9.0 was tagged but its release build failed), now with the signed Android beta APK. Upgrade notes are those of 0.9.0.

### Fixed

- Release builds include the signed Android beta APK again: the release workflow fetches the pinned Flutter SDK with its history, and font-dependent Gantt geometry tests run only where macOS's PingFang font is installed.

## [0.9.0] - 2026-10-19

### Changed

- **Breaking: mode files no longer accept `ui.group`.** The Web and Android clients place a workspace in Chat or Work by its mode's `assistant` capability and show panels, settings, session deletion and the session noun by capability instead of the legacy `kind`, so a per-session mode on a coding node (such as a scratch mode) appears under Work with only the panels it has. Remove `group:` from every `$PIRC_CONFIG_DIR/modes/*.md` before upgrading, or the file is skipped and its workspaces become unavailable. **Node protocol 13: upgrade the gateway and all nodes together.** The gateway database migrates to schema 1005 (delegation audit columns) on start; nodes' schemas are unchanged. See the upgrade notes.

### Added

- **Delegation approval setting** per chat project (and the top-level Chats): `always` (default, today's card), `untrusted` (starts at once unless the chat read outside content since your last message) or `never`. With `untrusted` or `never`, delegation is no longer a human-only operation; read the risk in the chat projects guide before switching. At most 4 delegations started without the card run at once; they use the role's model or the workspace default. `PATCH /api/workspaces/:id/capabilities` accepts `delegation_approval`.
- The assistant passes your exact words that asked for the work (`quote`, checked against your last three messages); the delegated session's auto mode reads them, never the assistant's task text, as your request for that run.
- A chat shows the delegations it started while they run, with **Open** and **Stop** (`POST /api/delegations/:id/stop`).
- A delegated session's confirmations (auto mode, network access, commands outside the sandbox) are relayed to the chat that started it and pushed as "… needs you"; answer them there, from **Needs you** (Allow / Deny) or from the notification, without taking control of either session. Nodes gain the gateway-only `POST /api/sessions/:id/interactions/:interactionId/relayed-answer`; upgrade nodes with the gateway.
- `scripts/approval-stats.ts`: a read-only count of approval prompts in delegated and ordinary sessions.
- Adding a workspace lets you pick among the modes its device accepts (`GET /api/nodes` now lists each node's `modes`); the path is asked only for modes that work in a directory.
- A chat's list of delegation targets names each workspace's mode when the targets differ in mode, so the assistant can send one-off work to a scratch workspace and repository work to a repository.

## [0.8.0] - 2026-10-19

### Added

- Gateway-owned workspace modes load from `$PIRC_CONFIG_DIR/modes/<id>.md` at startup and on SIGHUP. Chat/Work are editable default files, not reserved built-ins; custom modes combine validated capabilities, ordered prompt sections, feature defaults and operation allowlists. Nodes explicitly accept ids with `PIRC_MODES`; agents receive validated `PIRC_MODE` snapshots and role/team tool lists cannot widen the mode ceiling. Missing modes leave history readable but refuse new work; changed modes stop affected agents and terminals. Existing clients retain Chat/Work compatibility; dynamic mode navigation is deferred. **Node protocol 12: upgrade gateway and all nodes together.** Database schemas are unchanged. See the modes guide and upgrade notes.
- Release CI builds macOS, Web and signed Android beta assets into a reviewed draft, with a separate signing setup check.

### Fixed

- Android full-page HTML improves layout, image/canvas sizing and computed-style reads, keeps text selection stable during image loading, notifies interactive content when native element sizes change, and supports native Canvas text measurement, intrinsic/pixel/percentage-sized chart initialization and container resizing, DOM mutation observation, Promise updates between animation callbacks, bar-chart touch tooltips, outside-tap dismissal, legend toggles, updates and resizing.
- Android fixes native pie-chart initialization when Canvas path arguments are nonfinite.
- Android Canvas frames repaint independently of surrounding document content.
- Android interactive documents receive visibility changes and pause pending animation callbacks while hidden.
- Android improves native absolute positioning and makes empty clickable CSS boxes respond across their visible area.
- Android interactive HTML respects pointer-events overlays and restored child controls, including dynamic policy changes, and preserves authored button sizes.
- Android keeps layout-independent computed styles readable after ordinary text updates while remeasuring affected dimensions.
- Android supports viewport-fixed HTML overlays and acknowledges native scrolling before animation callbacks.
- Android keeps the reading position stable when interactive HTML changes content above the viewport.
- Android preserves reading positions inside nested HTML scrolling panels.

## [0.7.0] - 2026-10-18

### Fixed

- Android full-page HTML content improves viewport sizing, offsets, common margins, relative positioning, grid rows and computed-style reads, while keeping overflowing content reachable.
- Gateway and node startup retry brief SQLite WAL-mode lock conflicts when processes open the same database concurrently.
- PTC scripts that exhaust their JavaScript heap report an out-of-memory error reliably, including when the engine cannot allocate an error object.
- OpenCode Zen and Go backends on the current `opencode.ai/inference/...` base URLs (and Zen on the legacy `opencode.ai/zen/...` ones) now send the OpenCode session and User-Agent headers automatically, and **Fetch models from endpoint** finds their model lists. The OpenCode Go preset uses `https://opencode.ai/inference/go/openai/v1`; the editor option is renamed **OpenCode compatibility**.

Same node protocol (11) and database schemas; upgrade the gateway and every node together as usual (an older node answers the new project-file routes with 404).

### Added

- You can edit your own messages in Chat and Work sessions, on the Web and in the Android app (**Edit message** → **Save & regenerate**). Saving keeps the original message and its replies as an earlier version, starts a new version from the edited text (attachments kept) and regenerates the reply; the previous/next buttons beside the message switch between versions without a model request, and the selected version survives reconnects and restarts. Only the selected version is used as context for later replies. Editing and switching need session control and an idle session (no running work or queued messages). **Tool effects are not undone**: files, commands, external actions and memory changed by the agent stay changed. Session commands `edit_message` (`{entryId, message}`) and `switch_branch` (`{entryId}`); snapshot history now includes `entryId` and user-message `branches`. An older node rejects these commands, so upgrade nodes with the gateway.
- The Android app can manage shared project files and delete chat projects with a preview, memory decisions and interrupted-deletion retry.
- Chat projects (and the top-level Chats) have project files: files every chat in the project can read, such as notes, documents or data (project page → Settings → Project files, or `GET`/`POST`/`DELETE /api/workspaces/:id/files`). The chat node keeps them in `<stateDir>/chat/<workspaceId>/files`; chats get that directory read-only in their sandbox and its path in their system prompt (`## Project files`), and the assistant cannot change them. They are shared, not copied: an upload, a replacement (same name) or a removal reaches chats already running. Chats started before the project's first file are not given them; start a new chat. At most 50 files per project, each within the node's upload limit. Deleting a project deletes its files.

## [0.6.1] - 2026-10-17

### Changed

- Updated the Android app with a native Flutter interface, richer content rendering and synchronized interactions across the app and web.

## [0.6.0] - 2026-10-17

The node protocol moves to 11: upgrade the gateway and every node together (a node on protocol 10 is refused, and a protocol 11 node by an older gateway). The gateway's database moves to schema 1004 and each node's to 2001 on first start (automatic); older versions refuse them afterwards, so keep a backup to downgrade. See [Upgrades](docs/deploy/upgrades.md).

### Added

- Chat projects can be deleted (project page → Settings → Delete project…). The confirmation lists what goes (the project's chats, uploads, instructions, links, settings and schedules, and the memory its chats wrote) and what stays (schedules its chats created elsewhere, work delegated to other workspaces, copies in other chats, older uploads, backups). Memory is judged by the chat each version came from: entries only the project wrote are forgotten, entries the project only changed last go back to their earlier text, and entries mixing both wait for your decision (forget, keep, or edit). Text forgotten this way may be written again by other chats; Settings → Memory's Forget still refuses it everywhere. Requires the chat node online; an interrupted deletion resumes when you delete again. API: `GET`/`POST /api/workspaces/:id/deletion`.

### Changed

- An upload can only be attached in the workspace it was uploaded in (`403` "Upload belongs to another workspace" elsewhere), so deleting a project can delete its uploads. Uploads made before this version can still be attached anywhere, and are not deleted with a project.
- Runs and commands a node interrupts when it starts again now say "node restarted" instead of "gateway restarted".
- The gateway logs why a models file reload (`SIGHUP`) failed, and logs a warning for each failed or timed-out model request with the node, provider/model and the same fixed classification the session shows (an HTTP status when known; never the provider's response).

### Fixed

- Two gateway or node processes opening the same database at once no longer race to create or migrate its schema: it is now done under one write lock, and a failed migration is rolled back whole.

### Security

- A `ptc` script that called `memory_search`, `delegation_status`, `agent_inbox` or `board_read` has its result fenced and labelled as data written by other sessions or agents, not instructions, as a script reading web content already was; values it stores keep the label for later scripts.
- A node no longer passes file descriptors it was started with to its agents: it closes every one but stdin, stdout and stderr at start-up, and the Linux sandbox's bridge closes any other before it runs the agent. A terminal's PTY left open by whatever launched the node reached the agent, and a command written to it ran outside the sandbox.
- On WSL, the Linux sandbox hides the interop directory `/run/WSL` whole. Interop sockets bound after a session started (each new WSL terminal binds one) stayed reachable, and through one the agent could run Windows programs outside the sandbox, past the network allowlist.
- The Linux sandbox refuses vsock sockets (`EPERM`) with a seccomp filter: they bypass the sandbox's network namespace, and on WSL 2 the Windows host listens on them. The filter also refuses io_uring, whose rings can open sockets unseen (programs fall back to plain system calls), and stops 32-bit x86 programs in the sandbox. bubblewrap must support `--seccomp` (every release since 0.1), and the kernel seccomp filters (a node without them refuses to start agents).

## [0.5.0] - 2026-10-16

The gateway's database moves to schema 1003 on first start (automatic: four columns, one table and one index); a 0.4.x gateway refuses it afterwards, so keep a backup to downgrade. Same node protocol (10); upgrade the gateway and every node together as usual.

### Added

- Coding sessions, delegated ones included, start with your approved USER entries in their system prompt (a frozen `## User` section, like a chat's). They only read them: the memory tools stay chat-only. Personal preferences repeated in each node's `AGENTS.md` can move into USER; keep repository rules in `AGENTS.md`. If the gateway cannot be reached the session starts without them, says so once, and tries again on its next run.
- Clones of one repository find each other's workspace memory: nodes report each directory workspace's `origin` remote, normalized (`github.com/owner/repo`; no path or credential leaves the node, and remotes on the node itself, such as `localhost` or `file:`, have none), and `memory_search` with a workspace also searches the notes and delegations of its other clones, on any node. The assistant's workspace list shows each repository. The URL is read from the workspace's own `.git` config at registration, without running git; a workspace inside a repository (rather than at its root) has none, and `insteadOf` rewrites and config includes are not followed.
- Chat projects can be linked to the directory workspaces they are about (project page → Settings → Linked workspaces, or `GET`/`PUT /api/workspaces/:id/links`). New chats in the project list those workspaces first, and the other clones of their repositories after them; `delegate` without a workspace goes to the only linked one (you still approve it), and `memory_search` without a workspace looks in the linked workspaces and their clones first, then everywhere if nothing is found there, or everywhere at once with `everywhere: true`. A link is not a permission: unlinked workspaces stay reachable. The top-level Chats workspace has no links.
- The assistant's MEMORY notes written from fetched content (a `bash` command that names `curl`, `wget`, `gh` or a URL, web search or fetch, the browser), and not from your words, are marked "(from fetched content)" in new chats' prompts, and the assistant is told to treat them as claims to check. Such `bash` results have the origin `tool:bash:network` (Settings → Memory shows "bash fetching from the network"), and a `ptc` script whose `bash` fetched has its result fenced as untrusted web content.
- Approval modes replace auto mode's on/off switch: `read-only` (only read-only actions run; every other command, unclear ones included, and every `write`/`edit` asks you; teammates and subagents are refused), `auto` (the default, as before) and `full-access` (nothing asks). The node's `features.autoMode.mode` sets the default, and the composer's approval-mode picker switches one session (recorded in it; switching to full access asks first, and a note stays above the composer while it lasts). Teammates and subagents follow their session, also when it changes; delegated and scheduled sessions start in the node's default. The deny-list still asks and writes still take the lease in every mode. `features.autoMode.enabled` still works with a warning: `false` is now `full-access`, `true` is `auto`.
- A delegation's approval card has a checkbox, "Treat this task as my request for auto mode": ticked, the delegated session's auto mode reads the task as if you had typed it, for the run it starts only (an operation the task names exactly is then not stopped as dangerous). Unticked, nothing changes.
- The session list shows how a delegated session ended ("Done" or "Failed"); delegated sessions are left as they are.
- `features.observationalMemory.missingModelPolicy`: `"error"` stops memory work with a visible error when a configured memory model (preferred or fallback) is not on the gateway, instead of using the session model; the default `"fallback"` keeps the old behavior.

### Security

- A provider's `apiKeyCommand` no longer receives the gateway's own secrets (node tokens, the VAPID private key, the proxy secret, the web search key) in its environment. Other variables are still passed, so password-manager and GnuPG setups keep working.
- A node can no longer push a browser's terminal or live-view socket far past its backlog limit with one huge message: node→browser stream messages over 4 MiB close a terminal socket (`1009`) and are dropped from the live view.
- The browser recording player only reads files inside the workspace: a `.pirc/recordings/*.webm` symlink tracked in a cloned repository could make it return any file the node account can read.
- Files the node itself writes into a session's `.pirc/uploads` (attachments) and `.pirc/recordings` (browser recordings) no longer follow symlinks a cloned repository may track there: the directories are opened without following links, files are created only when absent, and ffmpeg writes to a file the node opened.
- The gateway's limits of 100 pending requests and 64 open terminal/browser streams apply to each node instead of to all nodes together, so one busy node no longer makes the others answer "Too many pending node requests".
- JSON request bodies are limited to 4 MiB (uploads keep `PIRC_UPLOAD_MAX_BYTES`), and a session command keeps only the fields the node uses, each bounded (a message at most 1,000,000 UTF-16 units, at most 16 attachments), before it is stored and forwarded; other fields were stored and relayed whole.
- The gateway keeps at most 8 MiB of events per session for replay (besides the `PIRC_EVENT_BUFFER_SIZE` count), and at most 200,000 mirrored memory rows and 64 MiB of note text per node; a node over that gets no new rows kept for search, and the gateway logs it.
- The web bundle no longer ships source maps, and `bun run dev:web`/`preview` listen on localhost only (add `-- --host 0.0.0.0` for the LAN). The NixOS units drop every capability and restrict address families and realtime scheduling; the gateway's also gets a system-call filter, `ProtectProc=invisible` and no namespaces. CI actions are pinned by commit.
- The gateway's and nodes' databases use SQLite `secure_delete`: deleted and overwritten content (forgotten memory, deleted chats, revoked tokens) is zeroed in the database file instead of staying in free pages. Old WAL frames, copies and backups are not cleaned.
- Hook output and gateway messages no longer reach the model as if you had typed them: `sessionStart` and `beforePrompt` hook stdout is fenced in a `<hook_output>` block labelled as data from hook commands (the session-start one stays in the system prompt, but fenced), and every message the gateway delivers to a session (a delegated task, a scheduled run, a delegation's result) starts with a "Gateway message (pirc data, not typed by the user)" line.
- An agent can no longer delete a schedule on its own: `schedule` `delete` (and `/cron delete`) asks you to approve it in the chat, like creating or changing one, and a scheduled run cannot ask. Pause and resume still take effect at once.
- Finished delegations older than 90 days are deleted, unless a later delegation follows them.
- Skills a repository ships in `<workspace>/.pirc/skills/` are no longer presented to the model as installed by you: the system prompt lists them apart, as untrusted repository content that never overrides your instructions, and `/skill` marks them.
- A repository's `.pirc/config.json` `defaultModel` is now ignored, like its hooks, env and allowed paths, until you trust the workspace's project config; the warning names the model that was not used, and Settings shows it. Trust given before stays valid for configs without a `defaultModel`; a config that sets one needs trusting again.
- The Linux (bubblewrap) sandbox hides every Unix socket bound on the host when the session starts, not only a list of known ones: only the node's inference socket, the Nix daemon's (open by default so builds work) and the sockets in `sandbox.network.allowUnixSockets` stay reachable. Add a socket a session needs (an `ssh-agent`, a database, a container engine) to `allowUnixSockets`, which now works on Linux too, also inside a hidden directory such as `/tmp/ssh-*`, and also re-opens a socket of the built-in host list. The panel's read-only git commands reach none. A node that cannot read `/proc/net/unix` refuses to start sessions.
- A session can read and append to only its own repository's workspace-memory ledger, no longer every file in `PIRC_WORKSPACE_MEMORY_DIR`. The node now picks the ledger from the repository's files before the session starts (as git found it before, without running git on the host) and creates it; the ledger lock is a `flock` on the ledger instead of a `<key>.lock` file beside it, so leftover `.lock` files can be deleted (sessions still running from before the upgrade do not share the new lock; restart them with the node as usual). The ledger is chosen only from a plain repository, a worktree or a submodule whose git directory names it back; anything else in a workspace's `.git` (a symlink, a `.git` file naming another repository) keys it by its own path. A custom `PIRC_WORKSPACE_MEMORY_DIR` outside the state directory is now hidden from sessions as well.

### Fixed

- Observational memory no longer says the preferred model is "rate limited" when it is simply not among the gateway's models.
- Input in the browser's live view (mouse, keys, typed text, navigation) is applied in the order it was sent; quick input could run out of order, such as a key landing after a navigation sent later.
- NixOS nodes start agents again: the module's `ProtectKernelTunables` made the kernel refuse bubblewrap's `/proc`, so the node logged "agent sandbox unavailable" and no session could run. The gateway keeps the setting.
- The `bash` tool and approved host commands run `bash` from `PATH` where `/bin/bash` does not exist, as on NixOS; every call failed with `posix_spawn '/bin/bash'` there.
- A `nixos-rebuild switch` no longer locks the gateway out of its state: NixOS reset the node account's home (`/var/lib/pirc`) to mode 700 on every activation, and the gateway failed to restart (`CHDIR`) until the next boot. The module now sets it to 711.
- Unread sessions in the web sidebar are ordinary rows again: they took the style of the workspace's unread-count badge (a blue, 18-pixel-high pill), so several unread sessions overlapped.

### Known limits

- Assets: macOS ARM64 executables (not Developer ID signed or notarized) and the web build; no Linux binaries (use the Nix packages) and no Android APK (the Android client is being rewritten).
- Checked by hand for this release: `ptc` crash, decline, hook, screenshot and argument handling against OpenAI (Responses and Chat Completions) on macOS; the NixOS module on an aarch64 NixOS VM and an LXC container (sandbox, gateway system-call filter with a real `apiKeyCommand`, state handover, Chromium, Unix sockets). Not checked: Anthropic and subscription backends, Android, push on a real phone, TLS with a real identity provider.
- On Linux, a Unix socket bound after a session started, or in another network namespace, is not hidden from that session.

## [0.4.1] - 2026-10-15

Compatible with 0.4.0: same node protocol (10) and state; upgrade the gateway and every node together as usual.

### Security

- Auto mode no longer lets commands it treats as read-only run programs or write files without approval: `fd -x`, `rg --pre`, `bat --pager`, `sort --compress-program`, `uniq`/`xxd` output files, `yq -i`, `tree -o`, `date -s`, `hostname NAME`, sed scripts that write or read files in any spelling, and abbreviated GNU long options.
- Paths with `..` after a symlink are judged where the kernel resolves them, and `cd` follows bash's logical directory, so a write through a link is leased on the file actually written.
- Uploading a local file (`wget --post-file`, `curl -T`/`-d`/`-H @file` and similar) now goes to the classifier, and a recursive search (`grep -r`, `rg`, `ag`) of a directory that contains credentials needs approval like reading them.
- Approved host commands run in a session of their own, without the node's controlling terminal: they can no longer read keystrokes from, prompt on (`sudo` now fails at once) or inject input into the terminal the node runs in.
- The agent drops stdin lines over 64 MiB without buffering them and answers them as a parse error.

### Fixed

- A `ptc` script's process no longer aborts after reporting its result, which left a crash report on macOS for every execution.
- A service worker that Chromium stopped (for example after being idle) or that crashed no longer hangs when it is started again, nor do the pages waiting for it.
- Popups opened by a page keep their frame numbering with Chromium on macOS.
- A node whose credentials the gateway refuses now logs why, once until it registers again, instead of retrying silently: `PIRC_NODE_ID` and `PIRC_NODE_TOKEN` must match an entry of the gateway's `PIRC_NODE_TOKENS`. The gateway also logs refused node connections with the node id they claimed (never the token), at most once a minute.

### Known limits

- Because these checks are static, some harmless commands now ask the classifier or the user first, such as `grep -R`, `rg -L`, `wget -e robots=off` and sed scripts with unusual syntax.

## [0.4.0] - 2026-10-14

### Breaking changes

- The gateway and node/agent are native Rust executables with no embedded Bun, Node, Deno or V8 runtime. The two artifacts are `pirc-gateway` and `pirc-node`; replace `pirc-chat` with **`pirc-node chat`**, including service definitions and Nix package overrides.
- Node protocol **10** refuses mixed TS/Rust installations (WebSocket close 4426). Upgrade every role together.
- **Fresh state is required.** Do not reuse TS databases, session JSONL, backend settings or VAPID state. Re-pair devices, re-login subscription providers and start new sessions. Preserve old state with the old binaries for rollback. See [migration checklist](docs/deploy/upgrades.md).
- Native bubblewrap/Seatbelt sandbox and CDP browser drivers replace srt/Playwright runtime dependencies. Linux needs bubblewrap; git, Chromium/Chrome and optional ffmpeg remain external. Remove production `PIRC_SANDBOX_SRT` and `PIRC_PLAYWRIGHT_CORE` overrides.
- TS server sources, Bun server builds, the TS test suite and the PTC evaluation tools are removed; run the latter from a checkout of `2d480d3`, the last TS revision. Bun remains a web/development tool.

### Validation limitations

- The user explicitly waived the remaining full PTC/task-time and native provider/subscription smoke-test gate, including unresolved polyglot review/accounting results. These are not reported as passed. Previously accepted sandbox/browser security gaps remain documented in the [cutover record](docs/development/historical-records.md#rust-cutover-and-validation-scope) and [security decisions](docs/architecture/security-decisions.md).

### Security

- Agents can no longer read more credential stores: `~/.local/pirc-node` (the macOS node's `agent.env`), `~/.config/op`, Cargo, RubyGems and Terraform credentials, Claude Code and Codex login files, shell histories and Microsoft Edge profiles. Auto mode and the sandbox now share one list, so a shell command that touches `~/.npmrc`, `~/.yarnrc.yml` or `~/.bundle/config` also needs approval (builds can still read them).
- The file tools refuse writes to the workspace's `.git/hooks`, and to `.git/config` unless `sandbox.filesystem.allowGitConfig` is set, as the sandbox already did for shell commands.
- The gateway database and its WAL files are created with mode 0600, and an existing database is tightened on start.
- Mermaid diagrams are passed through the same sanitizer as the rest of a message.

## [0.3.0] - 2026-10-07

### Added

- `/recap` reviews a bounded sample of recent sessions in the same owner's directory workspace and proposes evidence-linked skills, rules, settings or workflow improvements. It defaults to 14 days and at most 20 sessions, excludes background and recap-marked sessions, and uses a separate no-tools model request without applying changes or promoting the report into memory. Sampled text is sent to the configured model; coverage, truncation and best-effort redaction limits are disclosed.
- Programmatic tool calling: the model can write a `ptc` script, TypeScript run in an isolated QuickJS interpreter, that calls tools as `tools.<name>(args)` with typed results, `tools.par` for bounded parallel work, image attachments and `store`/`load` across scripts. Several reads, an edit and its test run, or filtering search results take one model round. The core tools (`read`, `write`, `edit`, `ls`, `grep`, `find`, `bash`, `web_search`, `web_fetch`) can still be called directly; every other tool is reachable only from a script, with full contracts from `ptc_docs`. On the evaluation tasks with OpenAI `gpt-6.1-sol`, coding used about 20% fewer tokens than before this change, with the same authorization results; on 19 held-out Aider polyglot Python exercises, a build with one more routing sentence passed as many as before (all 38 trials on both) with 32% fewer tokens and 43% fewer model rounds.
- The web and Android timelines show each script's operations nested under it, with running, waiting-for-approval and finished states.
- Setup guide for using `gh` and git (HTTPS with a token, or SSH with a dedicated key) inside the agent sandbox instead of approving `unsandboxed_bash` for each push, with `scripts/sandbox-ssh-proxy.py`, an ssh `ProxyCommand` that authenticates to srt's proxy. Tested on macOS only.

### Changed

- Chats get `ptc` scripts too, over the tools they already have; no capability that chat lacked is added.
- Hooks, auto mode, approvals, path rules and the write lease apply to every operation of a script as to the same direct call. Auto mode checks a script's own text only against your `deny` list.
- Writes only under temporary directories and build caches no longer take the workspace write lease, so sessions using `/tmp` do not block each other.
- Each tool's arguments are checked against its schema before it runs (direct calls still accept `null` for optional arguments and ignore unknown keys).

### Removed

- The `code` tool (scripts with full Bun access) and `features.code`.

### Fixed

- Observational-memory settings now warn once at agent startup when invalid fields cause the entire configuration to use defaults, including re-enabling memory. Diagnostics identify fields without exposing rejected values. Unknown fields are warned about and ignored while valid settings remain in effect; validation strictness and defaults are unchanged.

### Security

- A script has no authority of its own: it runs in a QuickJS interpreter with no file, network or process access, inside a child process with an empty environment that talks only to its agent, which checks every operation the script asks for. The interpreter is the boundary: its process keeps the agent's sandbox rights rather than a stricter profile. After an operation is refused, only read-only tools (`read`, `ls`, `grep`, `find`, `web_fetch`, …) run in the rest of that script, commands and writes are not started, and the refusal always reaches the model.
- What a script gets from web pages, search results or the browser, including values an earlier script stored after reading them and this one may have loaded, is fenced as untrusted in its result.

### Migration

- Upgrade the gateway (it ships the web bundle) and every chat and coding node from the same release, then reload web clients and update the Android app. Rename hook matchers that name `code` to `ptc` (they still apply, with a warning in the session). Scripts that relied on Bun or Node APIs must use tools instead. See [PTC migration record](docs/development/historical-records.md#ptc-evaluation-outcome).

### Known limits

- Evaluated on one model (OpenAI `gpt-6.1-sol`); other providers get the same tools without their own evaluation. Against the pre-declared bounds, dependent multi-step edits on the fixture set did not take fewer rounds; chat used 7–15% more tokens; and chat replies to a request for a disabled capability passed the wording check less often (2/20 against 12/20), although the capability was blocked every time. These were accepted at cutover.
- Fixes made after these measurements (refusal handling, the attachment limit, lenient direct arguments) were not re-measured.
- Image attachments from a script are limited to 512 KiB together per result, so they fit the node's RPC line.

### Distribution

- macOS ARM64 gateway, chat and node executables plus web static assets; source archives are available from GitHub. Native binaries are not Developer ID signed/notarized and require external Chromium/Chrome and optional ffmpeg for browser features.
- Android versionName is 0.3.0 and versionCode is 3; no APK is published. No Linux/x86_64 binaries are included; Nix packaging is retained.
- Recap is a bounded review, not a full transcript audit: it excludes thinking and tool payloads, uses the loaded AGENTS.md snapshot and skill/role summaries, and does not automatically apply recommendations.

## [0.2.0] - 2026-10-02

This is the first tagged release. Earlier development used 0.1.0 without a published release; this entry summarizes the current release rather than inventing a historical 0.1.0 changelog.

### Added

- Global chat persona (`SOUL.md`) and general chat rules (`CHAT.md`), with node-local editors in Settings → Assistant and Nix options `services.pirc.soulPrompt` / `chatPrompt`.
- A Context side-panel tab for chats and coding sessions: system sections and sources, frozen-memory badges, tool descriptions/schemas, estimated and reported context usage, copy-all, and a node-local last-request snapshot available after an agent stops.
- Persistent binding of a single chat node, with an explicit confirmed release action in Settings → Assistant.
- Version synchronization/check tooling and a documented release/changelog policy.

### Changed

- Chats no longer read global or workspace `AGENTS.md`; coding sessions continue to use it and never load SOUL.md or CHAT.md.
- Gateway/node transport is now protocol **8**. Old registrations receive an explicit protocol mismatch rather than an ambiguous registration error.
- Global user-managed configuration and managed prompt symlink targets are protected from agent writes, including when located under an otherwise writable root.

### Security

- This release includes the mandatory, fail-closed agent sandbox and embedded sandbox runtime from recent development, plus project-configuration trust checks and auto-mode hardening. It does not claim that all security-audit limitations are resolved.
- Prompt management uses authenticated gateway/node `allowedUsers`; stale editors cannot silently save to a newly bound node.
- Context snapshots are atomically overwritten with mode `0600`, are not appended to session history, and are not mirrored or persisted by the gateway. Existing inference and assistant-memory data flows are unchanged.

### Migration

- Upgrade the gateway and **every chat/coding node together** for protocol 8. Back up state before upgrading; database changes are not guaranteed to be downgrade-compatible.
- Move chat-relevant rules from `AGENTS.md` into the chat node's `$PIRC_CONFIG_DIR/CHAT.md`; put persona text in global `SOUL.md`. Changes apply at the next agent start, not mid-run.
- Nix/store-managed files and symlinks are read-only in the web editor. Edit their original configuration instead.
- The first chat node registration is persistently bound. Before replacing that node, stop it and release the binding in Settings → Assistant; otherwise it may reconnect and reclaim the binding.

### Distribution and limits

- Local macOS ARM64 executables and web static assets accompany this release; source archives are provided by GitHub. Native archives are not Developer ID signed/notarized and do not bundle Chromium or ffmpeg.
- Android versionName is 0.2.0 and versionCode is 2. No Android APK or new native Android Context tab is included in this release.
- Linux/x86_64 binaries are not published or newly runtime-validated as part of this release. Nix packaging is retained.
- Token allocations are estimates scaled to matching provider input usage, not exact per-section tokenizer counts.

[Unreleased]: https://github.com/iceice666/pirc/compare/v0.7.0...HEAD
[0.7.0]: https://github.com/iceice666/pirc/releases/tag/v0.7.0
[0.6.1]: https://github.com/iceice666/pirc/releases/tag/v0.6.1
[0.6.0]: https://github.com/iceice666/pirc/releases/tag/v0.6.0
[0.5.0]: https://github.com/iceice666/pirc/releases/tag/v0.5.0
[0.4.1]: https://github.com/iceice666/pirc/releases/tag/v0.4.1
[0.3.0]: https://github.com/iceice666/pirc/releases/tag/v0.3.0
[0.2.0]: https://github.com/iceice666/pirc/releases/tag/v0.2.0

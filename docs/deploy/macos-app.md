# pirc for macOS

[All documentation](../README.md) · [Deployment guide](README.md)

pirc's app for the Mac is a release asset, `pirc-app-v<version>-macos-arm64.zip`. It is a
client only: it needs a Gateway. Releases up to `0.11.0-dev.2` do not have it.

The app is **ad-hoc signed, not signed with an Apple Developer ID and not notarized**. So
macOS does not know who made it: you check the download yourself, allow the first start by
hand, and answer a keychain prompt after each update. This page explains all three.

## Requirements

- A Mac with Apple silicon. There is no Intel build.
- macOS 13 or later. The app declares macOS 12, but a library it carries is built for
  macOS 13, and nobody has run it on macOS 12.
- A Gateway that this Mac reaches on your private network, running a release with the same
  API version as the app.

## Download and verify

Download `pirc-app-v<version>-macos-arm64.zip` and `SHA256SUMS` from the release's page, or
with [GitHub CLI](https://cli.github.com):

```sh
gh release download v<version> -R mozufu/pirc \
  -p 'pirc-app-v*-macos-arm64.zip' -p SHA256SUMS
```

Verify before you open anything. Since Apple has not signed the app, what says it is pirc's
build is GitHub's immutable release, its attestation and `SHA256SUMS` (see
[Immutable releases](../development/releasing.md#immutable-releases)). In the folder with
the two files:

```sh
gh release verify v<version> -R mozufu/pirc
gh release verify-asset v<version> pirc-app-v<version>-macos-arm64.zip -R mozufu/pirc
shasum -a 256 -c --ignore-missing SHA256SUMS
```

The first two check the attestation of the release and of your file. The last one alone only
shows that the download is complete. Stop if any of them fails.

## Install

Double-click the zip to unpack it, and drag `pirc.app` into **Applications**.

## First start

A file downloaded with a browser carries a quarantine mark, and macOS refuses the first
start of an app that is not notarized. On macOS 15 and later:

1. Open pirc. macOS says that Apple could not verify it. Choose **Done**, not **Move to
   Trash**.
2. Open **System Settings → Privacy & Security** and scroll down to **Security**.
3. Next to the message about pirc, choose **Open Anyway**. The button is there for about an
   hour after you tried to open the app.
4. Confirm, with your login password when asked. From then on pirc opens normally.

Right-click → **Open** no longer offers a way past the refusal since macOS 15.

Instead of these steps you can remove the mark in Terminal, after you have verified the
download:

```sh
xattr -dr com.apple.quarantine /Applications/pirc.app
```

A file fetched with `gh release download` or `curl` has no mark, so macOS does not refuse
it. That is why verifying it matters as much.

## Pair

1. Open pirc and choose **Get started**.
2. Give the Gateway address, such as `https://pirc.example`, and a name for this Mac, and
   choose **Continue**. The Web app shows the address under **Settings → Devices → Pair a
   phone**.
3. Your browser opens. Sign in if asked and approve the request.
4. Type the 6-digit code the browser shows into pirc and choose **Pair**.

The reverse proxy must let the two [pairing routes](reverse-proxy.md#pairing-routes)
through.

## The keychain prompt after an update

pirc keeps its sign-in (the device token) in your Mac's login keychain. macOS lets the app
that saved it read it without asking, and recognizes that app by its signature. An ad-hoc
signature names one build, not a developer, so to macOS every update is another program. At
the first start after an update it therefore asks for your login keychain password (usually
the password you log in with) before pirc may read the sign-in.

Enter the password and choose **Always Allow**. **Allow** lets it read once, and macOS asks
again.

If you refuse, or the keychain cannot be read for another reason, pirc shows **pirc could
not read its sign-in** with **Try again**. Your pairing is kept: choose **Try again**, enter
the password and choose **Always Allow**. To pair again instead, open **Keychain Access**,
delete the item `flutter_secure_storage_service` whose account is `deviceToken`, and choose
**Try again**.

## Notifications

macOS has no push here. pirc notifies you only while it is open and its window is not in
front: a question, a confirmation the Gateway asks for in a chat (a schedule, a calendar
change or a memory), an approval, a budget request, a handover or a missed schedule run.
Allow it under **Settings → Notifications** in pirc, which also has a switch for each kind.
Closing the window quits pirc, so nothing arrives after that.

## Update

The app does not update itself. **Settings → About and updates** names a newer release that
fits your Gateway and opens its page with **View release** (pre-releases only while **Also
offer pre-releases** is on). Then:

1. Download and verify the new zip as above.
2. Quit pirc, unpack the zip and drag `pirc.app` into **Applications**, replacing the old
   one.
3. Open it. A browser download is refused once more (see [First start](#first-start)), and
   macOS asks for the keychain password (see
   [The keychain prompt](#the-keychain-prompt-after-an-update)).

Your pairing and settings stay.

## Remove

1. In pirc: **Settings → Account and this device → Unpair this device…**. This deletes the
   sign-in from the keychain and the drafts.
2. In a browser signed in to the Gateway: **Settings → Devices**, and **Remove** this Mac.
   Unpairing on the Mac does not take it off the Gateway's list.
3. Quit pirc and move `/Applications/pirc.app` to the Trash.
4. Delete the app's data: the folder `~/Library/Containers/org.mozufu.pirc` (Finder →
   **Go → Go to Folder…**).
5. If you skipped step 1, delete the keychain item named above in **Keychain Access**.

The app runs in the macOS App Sandbox: it may open outgoing connections and read the files
you pick in an open panel.

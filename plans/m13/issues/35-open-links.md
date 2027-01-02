# 35 A link in a message opens after a look at its address

Status: resolved

Blocked by: none

Decided by the owner on 2027-01-02. This replaces "ordinary message links do not navigate"
in [client.md](../../client.md).

## 1. A tap on a link does nothing

**Now.** Links in messages are drawn as links, and a tap on one does nothing.

**Want.** A tap opens a sheet with the name of the site and the whole address, with **Open**,
**Copy address** and **Cancel**. Only **Open** hands the address to the browser. This holds in
Chat, groups, **See as** and Work, in results, and for addresses the user typed.

- Only whole `http` and `https` addresses open. Anything else, as a path or `mailto:`, does
  nothing.
- An address with a user name in it, or one of the user's own Gateway, is shown to copy and
  cannot be opened from there.
- A site name with letters outside a to z is shown in its `xn--` form, with a note that it
  can look like another.

**Done when.** Unit tests for the addresses, widget tests for Chat, Work and the user's own words,
goldens.

**Owner checks.** A link on the phone, in the browser and on the Mac.

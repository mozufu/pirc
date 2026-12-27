# 13 A guided installation

Status: ready-for-agent

Blocked by: none

Decision: P103. Linux first; macOS after that. Windows stays without a server; the page
for it says what can be used there.

## 1. Installing takes many documents

**Now.** `deploy/docker/setup.sh` prepares Compose, expects Authelia to exist, and
prints an nginx configuration. Native installs and further hosts are done by hand.

**Want.** One command downloads a script of a release and checks it. It asks: what goes
on this machine (everything, only a host for Work, only the Web app); Docker or direct,
each with two lines of explanation; the reverse proxy (I have one, set up nginx, only
through Tailscale); the sign-in (I have one, set up Authelia). It shows what it will do
before it does it, can go on after a stop, changes nothing it did not make, asks before
each use of administrator rights, and ends with a check and a QR code for the phone. A
further host gets its token by a one-time command from the app. Nix stays with its
guide.

**Done when.** Runs on clean Debian 13 and Ubuntu machines in CI for each combination; a
second run changes nothing; removal leaves nothing but the data.

**Owner checks.** One installation by someone who has never seen pirc.

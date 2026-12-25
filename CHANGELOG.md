# Changelog

All notable changes to Panoptes are recorded here.
This project follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [3.8.1] — 2026-12-25

Bugs found while checking the man pages against the code, two of them serious.

### Security

- **`wifi-recover.sh` left secrets in its logs and its `--bundle`.** It removed
  only `psk`, `password` and WEP keys. WireGuard private and preshared keys, LEAP
  and certificate passwords, SIM PINs and VPN plugin secrets stayed in, and every
  user of the machine could read the files. It now removes the passwords and keys
  of every connection type, and only the user who ran it can read the files. An
  installed copy logs to `/var/log/wifi-recover` instead of a directory in `/tmp`
  that anyone could have created first. **If you shared or kept logs from an
  earlier version, look through them, and replace any key you find.**

### Fixed

- **`ech-browsers.sh --revert` deleted your own secure DNS setting** in Chromium
  browsers it had never changed, and on a second `--revert`. It now touches only
  what it changed itself.
- **`warp-killswitch down` and `park` ignored unknown options**, so a mistyped
  `--keep-dns` switched to plain DNS. They now stop with exit status 2 before
  changing anything.
- **`dns-toggle` did nothing and reported success** when `resolved.conf` has no
  active `DNS=` line, and `dns-tray` announced a switch. It now fails and says to
  run `harden-dns.sh`, and the tray shows that message.
- **`persistcheck` lost its snapshot** when you named queries or mistyped an
  option. Named queries now update only themselves, a failed query keeps its last
  state, unknown options are an error, and there is a `--help`.
- **`--dry-run` hid steps and reported results that did not happen** in
  `proton-fallback`, `endpoint-setup.sh`, `proton-setup.sh` and `warp-setup.sh`.
- `warp-setup.sh --dry-run` stopped with an error when WARP was not installed.
- `warp-setup.sh --uninstall` left the kill-switch service behind: a watchdog, a
  sleep hook, and NetworkManager's connectivity check switched off.
- An installed `netmaster` wrote its logs to `/usr/local/bin/logs`. They now go to
  `/var/log/netmaster`. You can delete the old directory.
- `proton-setup.sh --check` printed rpm's "is not installed" as the version when
  the app came from Flathub.

### Added

- `tests/tools-test.sh`: a test for each of these that can run without root.

## [3.8.0] — 2026-12-25

Every tool has a man page, and the installer puts it in place.

### Added

- **Man pages for all 24 tools**, in `man/`: what the tool does, every option
  and environment variable, exit statuses, the files it reads and writes, and
  examples. Section 8 for the tools that administer the system, section 1 for
  the ones you run as yourself. The name is the command's own, `.sh` included:
  `man harden-dns.sh`, `man checkdns`.
- **`install.sh` installs each page with its tool**: system tools' pages in
  `/usr/local/share/man`, user tools' pages in `~/.local/share/man`. It follows
  `--dns-only`, `--ech-only`, `--user` and `--dry-run`. `uninstall.sh` removes
  them again.
- **`tests/man-test.sh`**, and a CI job that also installs and uninstalls the
  pages: a tool without a page, or an option its page does not name, now fails
  the build.

### Fixed

- **On an account that had no `~/.local` yet, `sudo ./install.sh` left
  `~/.local` and `~/.local/share` owned by root.** Every directory it creates in
  your home is now yours.
- `ech-build.sh --help` still said that no released OpenSSL has ECH and that it
  builds a development branch. It has built OpenSSL's 4.0.4 release since 3.6.1.

## [3.7.0] — 2026-12-25

AdGuard stays the DNS server: after a resume, a roam or a VPN reconnect,
systemd-resolved no longer stays on the Quad9 failover until it restarts.

### Added

- **`harden-dns.sh` installs `panoptes-dns-primary.timer`.** systemd-resolved
  moves to the next `DNS=` server after a single timed-out query and never
  moves back: Wi-Fi taking a few seconds to return after a resume, with every
  lookup going through the WARP tunnel, was enough to leave it on Quad9 until
  resolved next restarted. Once a minute the timer's helper
  (`/usr/local/libexec/panoptes-dns-primary`) checks whether resolved is on a
  later server; if it is, and the first server completes a TLS handshake
  whose certificate matches its `#hostname` (a TCP connection when
  DNS-over-TLS is off), it reloads resolved, which starts again from the
  first server. It changes nothing otherwise. The service runs with
  `ProtectSystem=strict`, `ProtectHome`, `PrivateTmp` and `NoNewPrivileges`.
- **`harden-dns.sh --check` names the server resolved is answering from**,
  warns when it is not the first, and fails when the timer is missing,
  changed or not running. It stays read-only.

### Fixed

- **`warp-killswitch`'s sleep hook did nothing on suspend.** systemd runs
  sleep hooks after logind's `PrepareForSleep`, by which time NetworkManager
  has dropped the link and WARP is already reconnecting, so the hook read
  "Connecting", not "Connected", and skipped the clean disconnect and the
  reconnect after resume. A WARP that is reconnecting is now treated as one
  that was up; only a WARP that was off stays off.
- **Every resolver flush after a tunnel change now returns resolved to its
  first server.** `flush_resolver` and the resume unit reset resolved's
  learnt server features, which does not move it back up `DNS=`; they now
  also start `panoptes-dns-primary.service`.

### Documentation

- A FAQ entry on why `checkdns` can show Quad9, and `harden-dns.sh`'s files
  in "What gets installed where".
- `ech-build.sh` builds OpenSSL's 4.0.4 release since 3.6.1, not an ECH
  development branch; the README and SECURITY.md said otherwise.

## [3.6.1] — 2026-12-20

`ech-build.sh` builds a working ECH curl again, and `checkdns` stops
reporting a curl without ECH as a failed handshake.

### Fixed

- **`ech-build.sh` builds OpenSSL from upstream's `openssl-4.0.4`.** The
  default was the `ECH-draft-13c` branch of `sftcd/openssl`, an OpenSSL
  3.4-dev with the pre-merge ECH API (`SSL_ech_set1_echconfig`). curl now
  looks for the merged API (`SSL_set1_ech_config_list`), so its configure
  stopped with "--enable-ech ignored: No ECH support found". OpenSSL 4.0
  carries ECH upstream. The prefix, the static linking and the overrides
  (`OPENSSL_REPO`, `OPENSSL_BRANCH`) are unchanged.
- **`checkdns` reads curl's error with a here-string.** `echo | grep -q`
  under `pipefail` let grep's early exit SIGPIPE the echo, so a curl
  without ECH was reported at random as "failed" instead of "curl lacks
  ECH support".

## [3.6.0] — 2026-12-17

Cloudflare WARP installs on Fedora again, including a Fedora release
Cloudflare has not published packages for yet.

### Changed

- **`warp-setup.sh` uses Cloudflare's per-release RPM repository.** The
  repository file pointed dnf at `pkg.cloudflareclient.com/rpm`, which does
  not exist, so every install on the Fedora/RHEL family failed with 404s.
  Cloudflare publishes one tree per release (`/rpm/43`, `/rpm/44`, `/rpm/9`,
  `/rpm/10`), and a new Fedora goes months without one, so even Cloudflare's
  own `$releasever` file 404s on Fedora 45. `warp-setup.sh` now probes from
  this release downward, writes the newest one that exists, and says so when
  it is not this release's. The file matches Cloudflare's own, with
  `repo_gpgcheck` on as well as `gpgcheck`.

### Documentation

- **The Quick start names `sudo harden-dns.sh`.** `install.sh` copies it
  but does not run it, so a fresh install left the resolver on the router's
  plain DNS, with no AdGuard, DNS-over-TLS or DNSSEC.

## [3.5.0] — 2026-12-09

The DNS and WARP tray icons are "Network Group: DNS" and "Network Group:
WARP" on every desktop, not only Plasma.

### Changed

- **The GTK trays carry the "Network Group:" names too.** 3.4.1 named the
  icons only on Plasma. MATE's and Cinnamon's XApp status applets sort
  icons by their XApp name, and XFCE's and tint2's trays by the icon
  window's title; both were still `dns-tray` and `warp-tray`, so icons such
  as `mintreport` and `nm-applet` sorted between them. The XApp name and the
  window title are now "Network Group: DNS" and "Network Group: WARP". The
  program name (`WM_CLASS`, and the XApp D-Bus name, which cannot hold a
  `:`) is `network-group-dns` and `network-group-warp`.
- **"Network Group: Warp" is now "Network Group: WARP"** on Plasma.

### Known limits

- LXQt's tray does not sort: icons appear in the order they start.
- XFCE keeps the order in which it first saw each icon, newest first; the
  status tray's properties reorder them.
- tint2 (OpenBox) sorts by title only with `systray_sort = ascending`, the
  setting in its stock `tint2rc`; its built-in default is start order.

## [3.4.1] — 2026-12-03

The DNS and WARP tray icons stay side by side.

### Changed

- **`dns-tray` and `warp-tray` are titled "Network Group: DNS" and
  "Network Group: Warp".** Plasma sorts tray icons by title, and as
  `dns-tray` and `warp-tray` other icons could sort between them.

## [3.4.0] — 2026-11-29

A new Fedora release's Proton VPN key is verified at run time: no Panoptes
update per release, and no prompt.

### Changed

- **`proton-setup.sh` no longer needs a pin for each Fedora release.**
  Proton mints a new signing key for every release and publishes it only in
  that release's repository: the keys carry no cross-signature, and Proton's
  WKD and key server hold only the `opensource@proton.me` mailbox's keys.
  Fedora 45 had no pin, so every run stopped at "Trust this key?". Any
  release without a pin is now verified at run time: fetched over HTTPS from
  `repo.protonvpn.com`; exactly one primary key with a valid self-signature,
  not expired or revoked, RSA of at least 3072 bits or EdDSA; a uid naming
  that release or Proton's company uid; and proof of use — it must verify
  the release's own `protonvpn-stable-release` package, checked in a scratch
  rpm database. A key the machine's rpm database already holds passes on the
  uid check. A key that fails any check is refused; nothing is asked. The
  Fedora 41–44 and APT pins stay. `--trust-new-key` is accepted and does
  nothing.
- `proton-setup.sh --check` names the imported key of an unpinned release
  instead of warning that none is pinned.

### Added

- **`tests/proton-key-test.sh`**: 11 checks of the run-time verification,
  offline — it makes its own keys (the release's, another release's, a weak
  one, an expired one, a two-key file), builds and signs a release package
  with `rpmbuild` and `rpmsign`, and serves them through a fake `curl`. CI
  installs the rpm tools and requires it to run.

### Tested

- On Fedora 45 (rpm 6.1) against Proton's real Fedora 45 key and package:
  accepted; their Fedora 44 key, a company-uid key, the Fedora 41 two-key
  file, garbage, a self-made RSA-2048 key and an expired key at the Fedora 45
  URL: refused, each for its own reason. A real `proton-setup.sh` run with no
  terminal now finishes ("Nothing changed") instead of stopping at the key.
  `tests/proton-key-test.sh` 11/11 on Fedora 45 (rpm 6.1) and openSUSE Leap
  16.1 (rpm 4.20).

## [3.3.1] — 2026-11-29

Proton VPN's setup says what it did when it stops at the signing key.

### Fixed

- **"not trusted — nothing installed" on a machine that has Proton VPN.**
  With no pinned signing key for the running Fedora release (Fedora 45 has
  none yet), `proton-setup.sh` stops at the key on every run, and an
  `install.sh` re-run then reported "Proton VPN not installed" although the
  client was installed and untouched. Both messages now say nothing changed
  and, when a client is present, that it is untouched.
- **An unattended run took "no terminal" for "no".** The prompt was guarded
  by `[ -e /dev/tty ]`, which is true even without a controlling terminal,
  so the read failed and counted as declining. Opening the terminal is now
  the test, and an unattended run gets the message that says to verify the
  fingerprint and re-run with `--trust-new-key`.

### Tested

- On Fedora 45 with Proton VPN installed: under `install.sh` with no
  terminal, and at a terminal answering no.

## [3.3.0] — 2026-11-29

`harden-dns.sh --check`: the whole DNS policy, proven live — and a network
joined later no longer takes its router's DNS.

### Added

- **`harden-dns.sh --check`**, read-only and without root. It checks the
  policy in `resolved.conf` and in the running resolver (`resolvectl dnssec`
  and `dnsovertls`), drop-ins that override it, `Domains=~.`, LLMNR and mDNS
  off, `/etc/resolv.conf` on resolved's stub (the uplink file lets programs
  bypass resolved and DNS-over-TLS), no per-link DNS servers, the
  NetworkManager drop-in and dispatcher hook (owner, mode and SELinux label),
  `ignore-auto-dns` on every connection whose network can push DNS (runtime
  profiles of libvirt and containers are skipped), and Cloudflare WARP in
  `TunnelOnly` mode with its DNS proxy (`127.0.2.x`) nowhere in the resolver.
  Then live proof: a lookup resolves, a TLS connection to port 853 is open
  after it, `dnssec-failed.org` is rejected, and a `.ai` name validates.
  Exit 0 = hardened, 1 = a problem, 2 = usage. `--quiet` prints only
  problems; `--no-live` skips the lookups. A real run ends with the same
  check and exits with its result.
- **`--opportunistic`**: `DNSSEC=allow-downgrade`, `DNSOverTLS=opportunistic`,
  for machines that meet captive portals. Strict stays the default. The
  policy is recorded in `resolved.conf`'s first line, so later runs and
  `--check` keep it until `--strict` or `--opportunistic` says otherwise;
  the environment still wins over both.
- **`--ai-nta`**: a negative trust anchor for `ai.`, for systemd-resolved
  builds that reject that zone's NSEC3 opt-out proof and so fail every
  `.ai` name with DNSSEC on. Opt-in: openSUSE Leap 16.1's systemd 257
  validates `.ai` without it. `--check` names the flag when it is needed.
- **`checkdns`** shows WARP's mode, red unless `TunnelOnly`, and ends with
  the problems `harden-dns.sh --check` finds.
- **`tests/harden-dns-test.sh`**: 112 checks against a fixture tree with
  `nmcli`, `resolvectl`, `systemctl`, `warp-cli`, `ss` and the attribute
  tools stubbed. CI runs it, and lints `tests/` with the tools.

### Fixed

- **Networks joined after `harden-dns.sh` ran took their router's DNS.** It
  wrote `ipv4/ipv6.ignore-auto-dns=true` under `[connection]` in a
  NetworkManager drop-in, which NetworkManager does not accept as a
  connection default: only connections that existed at the time were
  covered. A dispatcher hook, `dispatcher.d/50-panoptes-dns`, now sets it on
  every Wi-Fi and Ethernet profile as it comes up and drops what resolved
  holds for the link.
- **A router's DNS came back whenever systemd-resolved restarted.** A
  connection that is up keeps the DNS it was handed, and NetworkManager
  gives it to resolved again on every restart; changing the profile alone
  does not hold. Both the run and the hook now reapply the running
  connection (`nmcli device reapply`), never on the reapply event itself.
- **With systemd-resolved not running, `harden-dns.sh` pointed
  NetworkManager at it anyway**, leaving `/etc/resolv.conf` on a stub nobody
  answers. It now changes nothing and prints the command that installs and
  starts resolved on this distribution.
- **Where the distribution ships only `/usr/lib/systemd/resolved.conf`**
  (openSUSE Leap 16), `harden-dns.sh` said "does not exist — skipping" and
  hardened nothing. It creates `/etc/systemd/resolved.conf`.
- **Libvirt's bridge and tap profiles were rewritten** by the retrofit; they
  are runtime profiles and are left alone.
- **No failover in `DNS=`**: `FallbackDNS=` is only used when `DNS=` is
  empty, never when its servers stop answering, so the default `DNS=` now
  ends with Quad9, as `dns-toggle`'s always has; `FallbackDNS=` is Quad9 and
  Cloudflare's security resolver.
- New files are labelled with `restorecon` where SELinux is on, and
  `harden-dns.sh` no longer runs
  under `set -euo pipefail`: every step that matters is checked and named
  when it fails.

### Tested

- On Fedora 45 (NetworkManager 1.58, systemd 262, SELinux enforcing,
  Cloudflare WARP in tunnel-only mode), with the opportunistic policy: check,
  dry run, apply, a second apply that changed nothing, `--check` without
  root, the Wi-Fi profile set to accept router DNS and reconnected with only
  the Panoptes hook in place (it refused the ISP's DNS), a resolved restart
  (the DNS stayed gone), and `checkdns`.
- On openSUSE Leap 16.1 in a VM (systemd 257, SELinux enforcing, no
  systemd-resolved until installed): the refusal without resolved, strict,
  then opportunistic, a new connection profile brought up under the hook,
  and a reboot — `--check` clean after each, and the hook's SELinux label
  correct. The hook's reapply step came after the VM run and was tested on
  Fedora.

## [3.2.1] — 2026-11-23

AIDE finding changes is no longer reported as a failed sensor.

### Fixed

- **`panoptes-triage` raised "aide-check.service: last run failed" on every
  run that found changes.** `aide --check` exits 1–7 when files were added,
  removed or changed, and systemd records that as `Result=exit-code`. The
  sensor-health check read it as a failure, an alert, while the AIDE
  collector beside it correctly reported the same run as a notice. An exit
  of 1–7 now shows as healthy ("last run found changes"); a crash, a kill
  or any other exit code is still an alert.

## [3.2.0] — 2026-11-23

`panoptes-triage`: every sensor on one timeline.

### Added

- **`panoptes-triage`**, installed to `/usr/local/bin` so `sudo
  panoptes-triage` finds it. Each Panoptes sensor judges its own events
  alone; an intrusion is a chain that no single sensor sees. This reads
  them all into one ordered timeline, strictly read-only:
  `persistwatch`'s log (a row seen before, last week or in the
  start-of-day listing, is marked recurring and kept quiet), `netwatch`'s
  events with drops folded per source, the kill-switch log, OpenSnitch's
  rule files (else its log's "Saved new rule" lines), `efi-tripwire`'s
  checks with a mismatch reduced to the changed, added and removed paths,
  each `aide-check.service` run and the AIDE report's counts, auditd's
  keyed rules folded by who did what to what, the journal's sudo, sshd,
  USB, segfault and promiscuous-mode lines, every PAM service's auth
  failures, and the package manager's own history (rpm, `dpkg.log` or
  `pacman.log`).
- **Severity** — *alert* for a new SSH key, sudoers rule or account,
  setuid outside `/usr` and `/opt`, anything that names `/tmp`, `/var/tmp`
  or `/dev/shm`, an ESP mismatch, an ARP spoof or sustained attack, an
  accepted SSH login, a `pam_faillock` lockout, or a sensor that is down or
  whose last run failed; *notice*, *info* and *context* below it.
- **Correlated windows** — notice-and-above events no more than `--window`
  minutes (15) apart that span two or more sensors, or hold an alert. A
  package transaction in the window or up to 30 minutes before it is
  attached as a possible explanation, not a verdict.
- **Sensor health and coverage** — whether auditd, osqueryd,
  `persistwatch`, OpenSnitch, the WARP watchdog, the AIDE and
  `efi-tripwire` checks and `netwatch` are running and passing, and every
  source it could not read, with the reason, never silently skipped. Under
  `sudo` it checks `auditctl -l` and flags a loaded `-a never,task`
  (Fedora's stock `audit.rules`), which leaves every keyed rule unable to
  fire, and records the kernel dropped.
- **Auth failures from every PAM service** — journal lines, `USER_AUTH`
  audit records and the `faillock` tally, merged; bursts per user, marked
  *machine speed* when sub-second or metronomic (a failing module such as
  `pam_fprintd` with no reader, or a script, not a person), failures that
  began inside a lockout (the right password being refused), accounts
  locked right now, and PAM configured for a fingerprint reader that does
  not exist.
- **`--format prompt`** wraps the timeline for an LLM to triage. Every
  string is stripped of ANSI and control characters, collapsed and capped;
  the data is JSON-encoded inside a fence carrying a random per-run nonce,
  so a planted fake fence cannot close it; the preamble tells the model the
  block is attacker-influenced data and to explain any command before
  recommending it. The tool runs no model and takes no action.
- `--since` (`90m`, `24h`, `7d`, a date or date and time), `-v`,
  `--min-severity`, `--sources`, `--list-sources`, `--format json`,
  `--include-initial`, `--max-events`. Every log path can be pointed
  elsewhere with `PANOPTES_TRIAGE_<NAME>` for testing against synthetic
  logs.

### Tested

- On Fedora 45 as a user and under `sudo` against real logs, 24 h and 7 d
  (about 7 s for a week). The `dpkg.log` and `pacman.log` readers are
  written but not yet run on those distributions.

## [3.1.10] — 2026-11-18

The tools are clean at ShellCheck's style level, and CI now holds them there.

### Fixed

- **`probesource` opened a second log viewer after Esc.** The "tail" items
  in the log browser and main menu ran `dialog --tailbox … || textbox`;
  leaving the tailbox with Esc exits 255, so the textbox opened behind it.
- **`endpoint-setup.sh --check` printed "Permission denied"** for the osquery
  results log when run without root, instead of the intended `? rows
  logged`: the input redirect was opened before stderr was silenced.

### Changed

- Every `A && ok || warn` chain in `endpoint-setup.sh`, `netmaster`,
  `proton-fallback` and `warp-killswitch` is now an `if`/`else`, so the
  warning can no longer follow a success. `netmaster` quotes its command
  variables where it passes them as arguments. Intentional word splitting,
  functions called by name and `netmaster`'s P1 fallback carry a
  `shellcheck disable=` with the reason.
- Python tools: `contextlib.suppress` for try/except/pass, list unpacking
  instead of concatenation, and the tray's Status icon written as an escape
  like the labels around it.

### Repository

- CI installs ShellCheck 0.11.0 from upstream, checked against its SHA-256,
  instead of Ubuntu's 0.9.0, and fails at style level (SC2016 aside: every
  hit is an awk program or literal help text). Ruff's gate adds the bugbear,
  simplify, ruff, perf, pylint error/warning, pyupgrade, blind-except,
  import-order, comprehension, pie and return rule sets to the defaults.
- `actions/setup-python` 5.6.0 → 7.1.0 (Dependabot, #4); the checkout pin
  comments name the exact release, v7.0.1.

## [3.1.9] — 2026-10-27

Proton VPN installs on Arch from the official repositories.

### Fixed

- **"no distro packages Proton VPN" on Arch and EndeavourOS.** Arch now
  ships the client in its official `extra` repository as
  `proton-vpn-gtk-app` and `proton-vpn-cli`, but the requirements manifest
  in `panoptes-deps.sh` still listed no Arch package for either, so
  `install.sh --with-optional` reported both as unavailable. The manifest now
  names them.
- **`proton-setup.sh` needed an AUR helper on Arch.** It built the client
  with yay, paru or pamac and gave up without one. It now installs the app,
  the CLI and `libappindicator-gtk3` with `pacman -S --needed`, signed by the
  Arch keyring pacman already trusts. `--uninstall` and `--check` use the
  same package names.

## [3.1.8] — 2026-10-27

Proton VPN installs on Fedora boxes that lack LLVM 21.

### Fixed

- **"package install failed" for Proton VPN on a fresh Fedora 44.**
  `proton-vpn-daemon`'s `%posttrans` starts
  `me.proton.vpn.split_tunneling.service`, whose `bcc` import needs
  `libclang-cpp.so.21.1` from `/usr/lib64/llvm21/lib64`. When `clang21-libs`
  arrives in the same transaction, that library is not in the linker cache
  yet — rpm runs glibc's `ldconfig` file trigger after every `%posttrans` —
  so the daemon failed to start, the scriptlet exited 1, and dnf5 called the
  whole transaction failed although every package was installed. A second
  run then found nothing to do. `proton-setup.sh` now checks what actually
  landed when dnf fails: if every package is in, it runs `ldconfig`, enables
  and restarts the daemon, and carries on once it is running. A package that
  really did not install still stops the run.

## [3.1.7] — 2026-10-27

OpenSnitch installs on Fedora boxes with a hardened `dnf.conf`.

### Fixed

- **OpenSnitch failed to install on Fedora with `localpkg_gpgcheck=1`.**
  Upstream does not sign its RPMs, so a hardened `dnf.conf` refused them
  ("The repository does not have any OpenPGP keys configured"). The packages
  are already verified against upstream's signed SHA-512 list before install,
  so `endpoint-setup.sh` now passes `--setopt=localpkg_gpgcheck=0` to that one
  dnf transaction only; the system setting is left untouched.

## [3.1.6] — 2026-10-27

The tray's Proton VPN Disconnect works again after an install.

### Fixed

- **"Proton VPN: Disconnect → rebuild WARP" did nothing after `sudo
  ./install.sh`.** The installer restarted the trays with `runuser`, which left
  them inside root's sudo login session. polkit lets only an active desktop
  session control NetworkManager, so every disconnect was refused ("Not
  authorized to deactivate connections"), Proton VPN stayed up, and "Rebuild
  WARP" then refused to run beside it. The installer now starts the trays in
  the user's own systemd manager (`systemd-run --user`, as `panoptes-warp-tray`
  and `panoptes-dns-tray`), where NetworkManager control is allowed. Without a
  systemd user manager it falls back to the old launch and says to log out and
  in before using the Proton VPN items.
- A non-root `./install.sh` no longer prints "Permission denied" for every
  process it cannot read while looking for the desktop session.

## [3.1.5] — 2026-10-27

The trays come back after an install on Plasma Wayland.

### Fixed

- **The trays vanished after `install.sh` restarted them on Plasma Wayland.**
  The restart passed the trays only the display, D-Bus and runtime-dir
  variables, not `XDG_CURRENT_DESKTOP`, which `dns-tray` and `warp-tray` use to
  choose Qt (KDE) or GTK. They took the GTK fallback, whose status icon Plasma
  on Wayland never shows: running, but invisible. The restart now also passes
  `XDG_CURRENT_DESKTOP`, `XDG_SESSION_DESKTOP`, `XDG_SESSION_TYPE`,
  `XDG_DATA_DIRS` and `KDE_FULL_SESSION`, and prefers a process that has a
  desktop set, so a tray started without one cannot hand on its environment.

### Repository

- **History rewritten to correct commit author metadata.** Every commit and
  tag hash changed; no file content did — each tag's tree is byte-identical
  to before. An existing clone should resync rather than pull:
  `git fetch --force --tags origin && git reset --hard origin/main`.

## [3.1.4] — 2026-10-27

netwatch keeps quiet unless an attack is real and sustained.

### Changed

- **`netwatch` is silent unless an attack is real and sustained.** A busy LAN
  keeps the firewall dropping all day — discovery replies from TVs and
  speakers to random high UDP ports, late TCP ACKs from a CDN after conntrack
  forgot the flow — and every summary and per-minute "port scan" popup beeped.
  They now carry the `suppress-sound` hint at an urgency below critical (what
  Cinnamon needs to stay quiet, as in `persistwatch`). Two alerts still sound
  and stay on screen until dismissed: a **sustained attack**, one source
  sending five or more real probes (a TCP SYN, or UDP to a port below 32768)
  in each of three consecutive minutes, raised once per episode and re-armed
  after two quiet minutes; and an **ARP spoof**. Drops that count as probes
  are marked `probe` in the event log, and the summary mentions any sustained
  attack in its period. `NETWATCH_SOUND=1` makes every notification sound
  again.

## [3.1.3] — 2026-10-27

One host firewall, the distribution's own, and the tools that read it.

### Changed

- **One host firewall, the distribution's own.** `panoptes-deps.sh
  --with-optional` asked for firewalld everywhere, so on Mint it installed and
  started firewalld next to the already active ufw. The requirement is now
  "a host firewall": firewalld on the Fedora and openSUSE families, ufw on
  Debian/Ubuntu/Mint, Arch and Alpine, and a machine that has either is
  already satisfied.
- **`netcheck` reports ufw.** The firewall section reads whichever firewall is
  active: firewalld's default zone, log-denied and open services/ports, or
  ufw's incoming policy, logging level and allow rules. With neither active it
  says so in red. The recent-drops count matches ufw's `[UFW BLOCK]` lines as
  well as firewalld's.
- **`netwatch` alerts on ufw drops.** It matched only firewalld's `_DROP` and
  `FINAL_REJECT` log prefixes, so a ufw machine never raised a drop alert.

## [3.1.2] — 2026-10-27

The installer finishes the job instead of leaving it for the next reboot.

### Changed

- **A full install ends by restarting NetworkManager.** The MAC-randomization
  drop-in and the kill-switch's unmanaged-tunnel and connectivity-check
  drop-ins used to wait for the next reboot. The restart is the last step,
  after the guard that keeps NetworkManager off WARP's tunnel is in place, and
  `nm-online` waits for the link to come back. `--no-nm-restart` keeps the old
  behaviour.
- **The tray applets are replaced with the new code.** An old `warp-tray` or
  `dns-tray` left running kept executing what the install had just replaced.
  Every running copy is stopped and the installed ones are started in the
  invoking user's graphical session (its environment is read from the running
  tray, or from any of that user's processes with a display). With no session,
  they start at next login. `--no-nm-restart` skips this too.

### Verified

- Full `sudo ./install.sh --with-optional` on Linux Mint 22.3 (ASUS UX534FTC),
  run twice: dependencies, Proton VPN 4.18.8 + CLI 1.0.5, OpenSnitch 1.5.8,
  osquery 5.24.0 with the persistence pack and `persistwatch`, the sudoers
  rules and `warp-killswitch install`. The second run changed nothing,
  restarted NetworkManager (randomized MAC active, WARP reconnected,
  kill-switch armed) and replaced both trays.

## [3.1.1] — 2026-10-27

The 3.1.0 installers meeting Fedora 44, plus the first real run of the
endpoint component.

### Changed

- **Persistence-change notifications no longer make a sound.** `persistwatch`
  sends the freedesktop `suppress-sound` hint and drops the urgency below
  critical, because Cinnamon plays its notification sound whenever
  `!silent || urgency >= Urgency.HIGH` — a critical alert beeps however the
  hint is set. The `resident` hint buys back what critical gave us, so an
  alert still waits to be dismissed instead of expiring. A burst of them is
  now quiet. `PERSISTWATCH_SOUND=1` restores the old critical-with-sound
  behaviour.

### Added

- **`proton-setup.sh --trust-new-key`.** Proton mints a signing key per
  Fedora release, so each new Fedora lands with no pinned fingerprint. That
  case now fetches the release's key over HTTPS, refuses any uid naming a
  *different* release, prints the fingerprint and creation date, and asks
  before importing. `--trust-new-key` accepts it unattended; with no terminal
  and no flag it refuses, so trust is never widened silently.

### Fixed

- **`proton-setup.sh` refused to bootstrap on Fedora 44.** Proton signs each
  Fedora release's repository with its *own* key, and the pinned fingerprint
  was Fedora 43's, so the check correctly refused a legitimate key. The pin is
  now per release (41–44, each read from `repo.protonvpn.com` over a verified
  TLS chain and matched to its `Proton Technologies AG (Fedora NN)
  <opensource@proton.me>` uid). An unlisted release **fails closed** and
  prints the `gpg --show-keys` command to verify the new key by its uid,
  rather than trusting whatever the repository happens to serve.
- **`panoptes-deps.sh` tried to install `wireless-tools` on Fedora**, which
  retired the package — `dnf5` answers `No match for argument`. `iwconfig` is
  now `-` for Fedora: `iw` is already a core requirement, and every
  `iwconfig` call in `wifi-recover.sh` is guarded by `have iwconfig`.
- **`install.sh` advertised `--with-optional` but rejected it.**
  `panoptes-deps.sh` names the flag in its own summary line, yet `install.sh`
  neither accepted it — unknown options hit `exit 1` — nor forwarded it to
  the bootstrapper. It now does both, and `--help` lists it.
- **`proton-setup.sh` reported "signing key not imported" for a key it had
  just imported**, from two independent bugs in one line: rpm now names the
  `gpg-pubkey` package after the key's full 40-hex fingerprint rather than
  the 8-hex short id the script derived, and `rpm -qa … | grep -q` exits
  **141** under `set -o pipefail` because `grep -q` closes the pipe on the
  first match and rpm dies of `SIGPIPE`. The lookup now matches either
  naming scheme and uses no pipe at all.

- **The persistence pack's `startup_items` query listed every systemd unit
  and mount** (728 rows on a laptop): osquery's Linux table folds those in
  under `type = 'systemd unit'`. Restricted to `type = 'Startup Item'` — XDG
  autostart entries and init.d scripts — since units are covered by
  `systemd_units_admin`.
- **`deleted_binaries` flagged every process whose binary had merely been
  upgraded** (`systemd-logind`, Xorg, every gvfs helper after an update). A
  process is listed only when nothing exists at its path any more.
- **`persistwatch` could still raise single alerts during the install-time
  inventory**, because osqueryd delivers that first pass in several batches.
  Rows from a query's first run since osqueryd started (osquery's
  `counter = 0`) are now folded into one "first pass" summary per batch; a
  catch-up after a daemon restart reads the same way. Real changes keep their
  individual alerts; a burst of them is one critical summary.
- `osquery.conf` no longer sets `logger_plugin`/`logger_path`, which are
  CLI-only flags osquery warned about; the suite wanted their defaults.

## [3.1.0] — 2026-10-27

### Added

- **The endpoint component** — the Linux counterpart of Panoptes-macOS's
  `objective-see` component (LuLu, KnockKnock, BlockBlock), on x86_64 and
  aarch64 alike. `endpoint-setup.sh` installs **OpenSnitch**, the outbound
  application firewall, from the distribution on the Debian, Ubuntu and Arch
  families and, on Fedora and openSUSE, which package neither it nor its UI,
  from upstream's GitHub release verified against the maintainer's signed
  `readme.txt` (pinned key `F34016AC…`, SHA-512 per package); seeds *allow*
  rules for the suite's own traffic (`systemd-resolved`, NetworkManager,
  `warp-svc`, and the kill-switch watchdog's pings and portal checks pinned to
  their destinations) so a rebuild never waits on a dialog; and starts the
  prompt UI with the session where the package ships no autostart entry. It
  installs **osquery** from osquery's own repository with the key pinned by
  fingerprint (`1484120A…`; one key for APT, dnf and zypper), ships a
  **persistence pack** (systemd units in admin paths, cron, autostart items,
  kernel modules, `ld.so.preload`, SSH authorized keys, sudoers, setuid
  binaries, exposed listeners with their process, deleted-binary processes,
  hashes of shell/dispatcher/drop-in hook files, accounts), writes
  `osquery.conf` only when none exists and keeps a copy so a hand-edited file
  is left alone, and enables `osqueryd`. Idempotent; `--check`, `--dry-run`,
  `--yes`, `--no-opensnitch`, `--no-osquery`, `--uninstall` (packages stay;
  `--purge` removes them). A full `install.sh` runs it; `--no-endpoint`
  leaves it out; `uninstall.sh` reverses it.
- **`persistcheck`** (KnockKnock): runs the installed pack's queries through
  `osqueryi` — via `sudo -n` when it can — and prints everything with `+`/`-`
  against the snapshot from last time; `--diff`, `--json`, `--baseline`,
  per-query selection. Exit 1 when something changed.
- **`persistwatch`** (BlockBlock): a root service following `osqueryd`'s
  results log, notifying every graphical session of a new pack row; keeps its
  position across restarts and rotation; collapses bursts into one summary;
  `--once`, `--test`, `--from-start`.
- `panoptes-deps.sh` gains an `endpoint` group; the bug-report template lists
  the new tools.

### Changed

- `install.sh` reports exactly which services it enabled.

## [3.0.0] — 2026-10-27

A major version because the tunnel story changed in ways you will notice:
Proton VPN is now a first-class fallback that **parks** WARP rather than
sharing the machine with it, the trays work on every desktop and tell the
truth about what they did, the kill-switch's service pieces finally ship in
the repository, `install.sh` wires the privileged helpers, and a full audit
found and fixed 47 defects — several of which changed the behaviour of
`netmaster`, `ech-build.sh` and `warp-setup.sh` on the distributions the
README has always listed.

### Added

- **Proton VPN as the fallback tunnel, with WARP parked.** `proton-fallback
  on` parks the WARP stack first (`warp-killswitch park`: daemon stopped and
  disabled, DNS untouched, watchdog standing by), connects Proton VPN, waits
  for the tunnel and verifies it; `off` disconnects and rebuilds WARP if the
  tool was the one that parked it. A WARP torn down by you is left down. It
  drives whichever client is present — the official `protonvpn` CLI, a
  NetworkManager profile, a wg-quick config, or the desktop app — and
  `import` turns a WireGuard or OpenVPN file from account.proton.me into a
  NetworkManager profile with autoconnect off and Proton's pushed resolver
  stripped (`--keep-dns` keeps it). Configuration from the environment or
  `~/.config/panoptes/proton.conf`. The same park-before-raise pattern, on the
  same evidence, as Panoptes-macOS.
- **`proton-setup.sh`** installs the official Proton VPN Linux client — the
  desktop app, the official CLI and the AppIndicator pieces its tray icon
  needs — from Proton's own repository with the signing key **pinned by
  fingerprint**. On APT the bootstrap verifies the signed `InRelease`, the
  `Packages` index and the release package hash before `dpkg` runs, then lets
  Proton's own `protonvpn-stable-release` package own the sources file and
  keyring; on Fedora it imports the pinned key and checks the release RPM's
  signature; the Arch family goes through an AUR helper already present
  (`paru`, `yay` or `pamac`, as the invoking user); anything with Flatpak gets
  the Flathub build. Idempotent: every step reports *unchanged* when it is.
  `--check`, `--dry-run`, `--yes`, `--no-tray`, `--no-cli`, `--flatpak`,
  `--uninstall`. A full `install.sh` runs it, after asking; `--no-proton`
  leaves it out.
- **`warp-killswitch park` / `unpark`**, a `parked` marker beside the kill
  marker, `state` printing `parked|killed|armed`, and `status` showing it.
  `heal`, the watchdog and the sleep hooks stand by while parked exactly as
  when killed; a deliberate `down` clears the park marker so the tray can tell
  the two apart.
- **`warp-killswitch install` / `uninstall`.** The watchdog unit, the
  `warp-svc` ExecStopPost crash-purge drop-in, the system-sleep hook, the
  NetworkManager guard that keeps the WARP tun unmanaged, the NetworkManager
  connectivity-check disable, and a sudoers rule pinned to the nine
  invocations `warp-tray` and `proton-fallback` make — all written
  idempotently (byte-compared, `visudo -c`-checked) and all previously
  present only on the maintainer's machines. `warp-setup.sh` runs it after a
  WARP install; `install.sh` runs it on a full install when WARP is present.
- **`install.sh` wires the privileged helpers**: a pinned sudoers rule for
  `dns-toggle` for the invoking user, and the kill-switch service above.
  `--no-helpers` leaves them out. `uninstall.sh` reverses both, and now
  removes the tray icons too.
- **`warp-tray` v4**: a Proton VPN section in the right-click menu (*Connect
  (parks WARP first)* / *Disconnect → rebuild WARP*), two new icon states —
  orange `W` for *parked but Proton VPN not connected*, a yellow circle with a
  black `P` for *Proton VPN connected* — a left-click refused while Proton VPN
  is up or WARP is parked/torn down (with a notification saying why), *Rebuild*
  refused while Proton VPN is up, and *Status* including the Proton VPN state.
- **`panoptes-deps.sh`**: a `proton` group pointing at `proton-setup.sh`;
  `conntrack`, `ipset` and `p0f` for `probesource`; PyQt6 (optional) for the
  KDE trays.
- **Logo tagline** is now *Linux Secure Network*, matching the macOS sibling,
  and is live text rather than outlines.

### Changed

- **warp-killswitch v3.** `down` now removes WARP's v4 and v6 policy rules,
  routes in every table (main included) and every `cloudflare-warp` nft table,
  then proves plain internet works. `up` waits for a verified tunnel and rolls
  back to a clean disconnected state if one never comes. New subcommands:
  `heal`, `watchdog`, `purge`, `status`, `verify`, and `sleep-pre`/`sleep-post`.
  Every `warp-cli` call is time-bounded. A manual `heal` now posts a result
  even when there was nothing to fix.
- **netmaster** recognizes warp-killswitch v3: rung R4 delegates to
  `warp-killswitch purge`, and `status` / `warp` report the watchdog and the
  parked state. `warp off` keeps DNS (`down --keep-dns`); `portal` is the
  command for the DNS downgrade.
- **`ech-build.sh` links curl statically.** No shared `libcurl` is installed
  any more, so nothing else on the machine can pick the development TLS stack
  up through the loader (see Fixed). `--verify` checks for exactly that.
- **`dns-tray` and `warp-tray`** no longer gate on desktop names. The GTK
  branch uses `XApp.StatusIcon` whenever the binding imports (Cinnamon, MATE,
  XFCE on Mint and relatives) and `Gtk.StatusIcon` otherwise, with a themed
  icon when the SVGs are not installed yet. Both reach their helpers with
  `sudo -n`, check the result, and notify on failure with the rule that is
  missing.
- **README** restructured to mirror Panoptes-macOS: tunnel section, tray icon
  and menu tables, *Updating*, *What gets installed where*, *Docs*, *Code of
  conduct*, and the audit report. The bug-report template lists every tool.
- **CI** actions are pinned to commit SHAs.

### Fixed

Found by the 3.0.0 audit unless noted. Severity as the reviewers rated it.

*netmaster*
- `undo --dry-run` executed the undo journal and consumed it (high).
- The undo journal replayed forwards, so `chattr +i` ran before the `cp` it
  was meant to follow and the restore failed with EPERM (high); replayed in
  reverse now.
- `diagnose` flagged and `fix` deleted any bridge with no ports (virbr0,
  docker0) or route-flushed an unplugged physical NIC that showed a
  `linkdown` route (high); physical devices and bridges are skipped.
- "killed AND immutable" was read as the EPERM deadlock, but `down --keep-dns`
  (every watchdog heal, and now `park`) sets the kill marker without swapping
  DNS, so a hardened `resolved.conf` lost its immutable flag and gained a
  relock marker nothing consumed (high); decided on the DNS backup now.
- `restore` never reverted portal mode's profile changes (stable MAC,
  accept-DHCP-DNS) and, without the kill-switch, left DNS plaintext (high);
  profile settings are recorded and restored, and a direct DNS restore path
  exists.
- Output was block-buffered through `sed`, so prompts could sit unseen while
  the tool waited on them (high); line-buffered.
- `panic` dropped the immutable flag without a relock marker, so `restore`
  never put it back (medium-high).
- A `grep -q` under `pipefail` let `ip -6 rule show` die of SIGPIPE and skip
  rung R4 (medium).
- Profile names and SSIDs with spaces broke three detectors and three repairs
  (medium); newline-separated lists.
- `portal` matched the Wi-Fi profile by SSID, which `wl` cards do not report
  (medium); matched by device.
- `panic` hard-coded the `FedoraWorkstation` zone and produced `--zone='no
  zone'` in its undo line (medium); probed, with `home` as the fallback.
- `restore` left `connection.zone` persisted on NM-managed interfaces
  (medium).
- The ladder restarted NetworkManager and reloaded `brcmfmac` for a
  resolver-only failure, on machines without `brcmfmac` (medium).
- `portal` without the kill-switch left DNS-over-TLS on, so the portal stayed
  invisible (medium).
- Colours were computed after stdout became a pipe, so they were always off;
  the watchdog status line printed `inactive` twice (low).

*Tunnel and resolver tools*
- WARP never reconnected after resume: the sleep hook backgrounded the
  reconnect and systemd kills a sleep hook's children when it returns (high);
  delegated to a transient unit.
- `warp-setup.sh` wrote Cloudflare's APT line with the derivative's codename
  (`zena`, `faye`), so the install failed on Mint, Pop!_OS and LMDE (high);
  the base codename is used.
- `warp-setup.sh` registered before `warp-svc` had opened its socket, so a
  fresh install routinely died with "registration failed" (medium); it waits.
- No `warp-cli` call in `warp-setup.sh` was time-bounded (medium); all are.
- `dns-tray` and `warp-tray` announced success before `sudo` had answered,
  with no `-n` and stderr discarded (medium).
- A left-click on `warp-tray` ran `warp-cli connect` against a stopped,
  disabled daemon and said "Connected" (medium).
- The kill-switch's state directory was created with sudo's umask (0750), so
  the tray running as the user could never see the `killed` marker — a torn
  down WARP looked merely "off" unless DNS had been swapped — and would not
  have seen the new `parked` marker either (found while verifying the park
  path on a live tunnel). The directory is 0755 and the markers 0644 now.
- `harden-dns.sh` left `resolved.conf` writable if anything failed, or Ctrl-C
  landed, between unlock and relock (high); relocked on every exit path.
- `dns-tray` and `warp-tray` exited on MATE — and on any desktop other than
  KDE, Cinnamon or (for `warp-tray`) XFCE — with `Unsupported desktop
  environment`, after forking, so an autostart entry silently produced no icon
  (found before the audit).

*Monitoring and investigation*
- `netwatch` raised a false "ARP spoofing" alert on every network change,
  comparing the new gateway against the old network's MAC before noticing the
  SSID had changed, and never compared the gateway address (high).
- `netwatch` spun at 100% CPU if `journalctl` exited (medium); re-opens it.
- `netwatch` triggered a real Wi-Fi scan every ~30 s for the life of the
  daemon (medium); `--rescan no`.
- `netcheck` flushed the resolver cache on every run while documented as
  read-only (high); the flush is gone.
- `netcheck` never showed which process owned a listening port (medium).
- `probesource`'s single-host ARP tactic passed the target to `--destaddr`,
  which is a MAC (medium); the host is a positional target on the routing
  interface.

*ECH, Wi-Fi, dependencies, install*
- `ech-build.sh` installed a shared `libcurl` into `/usr/local/lib`, which the
  Debian family's loader searches first, so git, cmake and pycurl silently
  loaded the minimal ECH build (high); static now.
- `ech-browsers.sh --no-doh` still switched Chromium's resolver to secure DoH
  (high), and `--revert` restored a default rather than the user's previous
  mode and template (medium); the previous values are stashed and restored.
- `panoptes-deps.sh` never found GTK or XApp typelibs on the Debian family
  (multiarch path), so every Mint/Ubuntu install exited 1 after "installing"
  them (high). openSUSE package names for GTK 3 fixed; `libtool-bin` on
  Debian.
- `wifi-recover.sh` wrote logs and a tarball into `/usr/local/bin/logs` on
  every run (high); `--bundle` was a no-op because the condition was always
  true (high); "most recent connection" sorted a human-readable timestamp and
  picked an arbitrary profile (high); `--reload-modules` could load `wl` over
  a `b43` card (medium).
- A `--dns-only` install shipped `dns-tray` without its icons (high);
  `uninstall.sh` left the icons behind (medium); the PATH note fired on every
  sudo install (low).

## [2.5.0] — 2026-08-24

### Added

- **Wi-Fi MAC randomization is now part of a full install.** Panoptes shipped
  three tools that *read* or *undo* MAC randomization — `netcheck` reports it,
  `netmaster` flags it as a captive-portal blocker, `wifi-recover.sh` disables
  it — but nothing that turned it on. The enabler had been left behind in the
  predecessor deploy kit. `share/nm/mac-randomization.conf` is now installed to
  `/etc/NetworkManager/conf.d/` by `sudo ./install.sh`, setting
  `wifi.scan-rand-mac-address=yes` and `wifi.cloned-mac-address=random` so an
  access point cannot recognize the machine across visits. Skip it with
  `--no-mac-random`. This is the only file Panoptes places outside a `bin`
  directory.
- **The installer declines MAC randomization on drivers that cannot associate
  with a cloned MAC.** `wl`, `b43`, `b43legacy` and `brcmsmac` — Intel Macs and
  older Broadcom laptops — take the MAC from the chip: NetworkManager clones
  it, association fails, and the machine has no Wi-Fi at all, which is the exact
  hole `wifi-recover.sh` exists to dig out of. On a match the installer names
  the interface and driver, explains why, writes nothing, and prints the manual
  override. The test is the driver rather than the vendor, so `brcmfmac`
  Broadcom parts — Apple Silicon BCM4377/4387, and the SDIO parts on
  single-board machines — are not skipped; they clone correctly.
- `uninstall.sh` removes the drop-in, but only when it is still byte-for-byte
  the file Panoptes shipped; an edited or pre-existing file is left alone and
  reported. A config displaced at install time is saved as
  `mac-randomization.conf.pre-panoptes` — deliberately not a `.conf` suffix, as
  NetworkManager reads only `*.conf` from `conf.d` — and is put back on
  uninstall.

### Fixed

- `uninstall.sh` never removed `warp-setup.sh`. It was added to `install.sh`'s
  system tools without being added to the uninstaller's, so it survived a
  `sudo ./uninstall.sh` in `/usr/local/bin`.

### Changed

- **`README.md` has a "Captive portals" section.** Hotel, airport and café
  Wi-Fi is where a hardened stack most convincingly looks broken, and WARP is
  the layer that does it: the tunnel carries traffic past the portal, so the
  portal never gets a request to redirect and the login page simply never
  appears. The section tabulates each layer against the reason the portal
  fails, then gives the order that works — `sudo netmaster portal`, log in,
  confirm you are actually online, `sudo netmaster restore` — and states
  plainly that WARP must not come back up until the portal has authorised you.
  A FAQ entry and the MAC randomization section both link to it.
- `SECURITY.md` now covers the drop-in. In scope: the driver guard failing to
  decline, the file being written when `--no-mac-random` was passed or by a
  partial install, a displaced config saved somewhere `conf.d` still parses,
  and `netcheck` reporting MAC privacy the adapter is not actually applying.
  Out of scope: what a randomized MAC does not hide, and captive portals
  breaking, which is documented behaviour rather than a bug.

### Notes

- **NetworkManager is not restarted by the installer.** A restart tears down
  every connection mid-install, and on a machine whose default route belongs to
  a VPN's adopted tunnel that can strand the route table. Randomization takes
  effect on the next reboot, or immediately with
  `sudo systemctl restart NetworkManager`.
- Captive portals will stop working while randomization is on — every reconnect
  looks like a new client. Pin a single network back to the real MAC with
  `nmcli con mod <NAME> 802-11-wireless.cloned-mac-address permanent`.

## [2.4.1] — 2026-08-24

### Fixed

- **`SECURITY.md` claimed "Panoptes has no tagged releases yet".** It had been
  wrong since v1.0.0 — there are eight. The supported-versions table now says
  what is actually true: `main` and the newest tagged release, no backport
  branches, no LTS line. It links the releases page and the changelog instead of
  naming a version that goes stale, and asks reporters for
  `git describe --tags --always --dirty` rather than a bare commit hash.
- `SECURITY.md`'s in-scope list predated the ECH and installer tools. Added the
  four root-level installers (`panoptes-deps.sh`, `warp-setup.sh`,
  `ech-build.sh`, `ech-browsers.sh`) and the fact that `ech-build.sh` puts curl
  in `/usr/local/bin`, ahead of `/usr/bin` on every `PATH` including root's
  `secure_path`. Bugs in the OpenSSL ECH branch itself are called out as
  upstream's, while how Panoptes builds and isolates it stays in scope.

## [2.4.0] — 2026-08-24

### Changed

- **`dns-tray`'s off state is a yellow `C` shield, not a red `AG` one.** The red
  icon said "something is wrong". Nothing is: the toggle never turns DNS off, it
  moves `systemd-resolved` from AdGuard to Cloudflare `1.1.1.2` security, which
  is just as encrypted and DNSSEC-validated. Red is now reserved for
  `warp-tray`, where the tunnel really can be down. The new icon names the
  resolver you are actually on instead of colour-coding it as a fault.
- `dns-tray`'s tooltip and notification named neither resolver, and the off-state
  notification claimed "using default DNS" — which was never true. Both states
  now report the resolver and the address: *AdGuard 94.140.14.14 — ad and
  tracker filtering* / *Cloudflare 1.1.1.2 — malware filtering, no ad blocking*.
- `share/icons/adguard-red.svg` removed; `share/icons/cloudflare-shield.svg`
  added. Nothing loaded the red icon after this change. `install.sh` globs the
  icon directory, so no change was needed there, but a stale `adguard-red.svg`
  left by an earlier install is harmless and can be deleted by hand.

## [2.0.0] — 2026-08-23

Panoptes gains a TLS arm and stops assuming you have already installed its
dependencies.

### Added

- **`ech-build.sh`** — builds an ECH-capable curl and installs it where package
  updates cannot reach it. No distribution ships one, because no released
  OpenSSL implements Encrypted Client Hello. The OpenSSL ECH branch is built
  statically into `/opt/openssl-ech` so nothing else on the system can link a
  development TLS stack, and curl is built against it into `/usr/local`.
  `--verify` performs a live `--ech hard` handshake, which refuses to fall back
  to a cleartext SNI. `--full` restores the features a minimal build omits when
  their libraries are present. `--uninstall` returns curl to the distribution.
- **`ech-browsers.sh`** — detects every browser on the machine across native,
  Flatpak and Snap installs, and enables ECH together with the secure DNS it
  depends on. Firefox-family settings are written to `user.js` so they survive
  a preferences reset; Chromium-family settings go into `Local State`.
  Idempotent, backs up every file it writes, and `--revert` undoes all of it.
- **`panoptes-deps.sh`** — identifies the distribution and package manager and
  installs whatever the suite needs and the machine lacks, across dnf5/dnf/yum,
  apt, pacman, zypper and apk. Requirements are grouped (`core`, `dns`,
  `firewall`, `investigate`, `tray`, `build`) and probed by capability — a
  command in `PATH`, a `pkg-config` module, a Python import or a typelib file —
  rather than by package name.
- `install.sh` gains `--ech-only`, `--deps-only` and `--no-deps`, and resolves
  dependencies before installing anything.

### Notes on behaviour worth knowing about

- `panoptes-deps.sh` identifies the system from `/etc/os-release` `ID` and
  `ID_LIKE`, never by probing for a package-manager binary. A Fedora machine can
  carry `/usr/bin/pacman` — it is the arcade game.
- `ech-browsers.sh` never touches **Tor Browser** or **Mullvad Browser**. Those
  resolve names through their proxy circuit deliberately; configuring a DoH
  resolver would route lookups around it. That is a deanonymisation bug, not
  hardening.
- `ech-browsers.sh` refuses to run under `sudo`. Browser profiles live in a
  person's home directory, and under `sudo` it would find root's empty home and
  configure nothing while appearing to succeed.
- Chromium-family browsers rewrite `Local State` when they exit, so the script
  skips one that is running rather than making an edit that would silently
  vanish.
- Enabling ECH without secure DNS accomplishes nothing — the browser must fetch
  the site's HTTPS DNS record over a protected channel to learn the ECH key, and
  Firefox will not attempt ECH at all with TRR off. Both are set together.

## [2.3.1] — 2026-08-23

### Fixed

- `.github/dependabot.yml` was still the GitHub starter template with an empty
  `package-ecosystem`, which Dependabot rejects — it was watching nothing.
  Filled in with `github-actions`, the only ecosystem that applies: the workflow
  pins `actions/checkout` and `actions/setup-python`, and the repository has no
  package manifests. Bumps are grouped into one pull request rather than one per
  action. The file records why `pip` is absent — `ruff` is installed inline in a
  `run:` step, which Dependabot does not parse — and carries the block to paste
  in if it is ever pinned in a manifest.

## [2.3.0] — 2026-08-23

The suite shipped two tools for controlling WARP and no way to get it. Now it
installs it.

### Added

- **`warp-setup.sh`** — installs and activates Cloudflare WARP. No distribution
  packages it, so this adds Cloudflare's own repository (an RPM repo file with
  `gpgcheck=1`, or an APT list with a dearmoured keyring in
  `/usr/share/keyrings`), installs the client, registers the device and
  connects. Fedora/RHEL and Debian/Ubuntu, which is what Cloudflare publishes
  for; Arch is told to use the AUR build and re-run with `--register`.

  It sets `tunnel_only` mode by default, deliberately. WARP's other modes proxy
  DNS themselves, which fights everything else here — `harden-dns.sh` pins
  DNSSEC and DoT in `systemd-resolved`, `dns-toggle` switches the resolver
  underneath it, and `checkdns` audits the result. `tunnel_only` carries traffic
  and leaves resolution alone, so the two stop arguing. `--mode` overrides it.

  Registration asks first, because it creates a device record on Cloudflare's
  side. `--check` reports state, `--uninstall` removes the client and the
  repository, and it flushes the resolver after connecting for the same reason
  `warp-tray` does.

- **`panoptes-deps.sh` now knows about `warp-cli`**, in a new `warp` group. It
  is the one requirement no distribution ships, so instead of staying silent it
  reports "no distro packages WARP — run: warp-setup.sh".

### Clarified

- README: **AdGuard needs no installation.** It is a public resolver
  (`94.140.14.14` / `94.140.15.15` over DoT), not software — the DNS tools just
  point `systemd-resolved` at it. WARP was the only component that runs a local
  daemon and therefore had to be installed, which is why it was the only gap.

## [2.2.1] — 2026-08-23

### Changed

- README: the ECH caveat about the destination IP said only "your IP address is
  still visible", which is true of ECH standing alone and misleading for anyone
  running a tunnel. It now says what actually happens: behind a VPN the
  destination goes inside the tunnel and out of the ISP's view, but the tunnel
  operator then sees both ends — and with WARP that operator is Cloudflare, who
  is already the far end of most ECH-enabled connections. It also flags
  split-tunnel excludes, which travel outside the tunnel and put the
  destination IP back on the wire, leaving ECH as the only thing still hiding
  the hostname.

## [2.2.0] — 2026-08-23

2.1.0 fixed the resolver-flush in `warp-tray` only. An audit of every path in
the suite that changes WARP state found three more that needed it.

### Fixed

- **`netmaster warp off`, `warp on` and `warp reset` now flush the resolver.**
  Each of `off` and `on` has two branches: one delegating to `warp-killswitch`,
  and a fallback for when the killswitch is not installed. The killswitch
  branches were already covered — `warp-killswitch` restarts
  `systemd-resolved`, which drops both the cache and the learned per-server
  feature grades. The fallback branches, and the whole of `reset`, brought the
  tunnel up or down and left the cache untouched.

### Audited and found already correct

Recorded here so the next person does not re-check them:

- `warp-killswitch down` / `up` — restart `systemd-resolved` directly.
- `netmaster fix` (the S5/S6 ladder) — restarts `systemd-resolved` at S6.
- `dns-toggle` — restarts the resolver and resets server features (2.1.0).
- `checkdns` — read-only.
- `netcheck` — its `resolvectl flush-caches` is unrelated; it provokes a real
  upstream round-trip so the DoT probe is not answered from cache.

## [2.1.0] — 2026-08-23

Toggling WARP off used to leave the resolver answering from a poisoned cache.

### Fixed

- **`warp-tray` now flushes the resolver after any WARP state change.** Tearing
  the tunnel down kills every DNS lookup in flight over it; those fail DNSSEC
  validation with `failed-auxiliary`, because the transport carrying the DS and
  DNSKEY chain vanished mid-lookup, and `systemd-resolved` caches the failure.
  The network is fine immediately afterwards — verified directly: with WARP
  disconnected the `nftables` table, `ip rule` and routing table are all gone,
  the route falls back to the LAN gateway, and both ping and DNS work. Only the
  cache is stale. It reads as "no internet", and it is enough to make Firefox's
  captive-portal probe declare the link down.

  Measured over a teardown with lookups deliberately in flight: **4 of 12
  probes failed without the flush, 0 of 12 with it.** `resolvectl
  reset-server-features` runs too, so resolved re-probes DoT and DNSSEC support
  rather than trusting grades it learned over the old transport. The killswitch
  menu path flushes as well.

- **`dns-toggle` now appends Quad9 to `DNS=`, giving real resolver failover.**
  `FallbackDNS=` never provided this: per `resolved.conf(5)` it is *"only used
  if no other DNS server information is known"* — that is, only when `DNS=` is
  empty. It is not consulted when the servers in `DNS=` stop answering, which is
  exactly what people assume it covers. The trade-off is documented in the
  script: resolved sticks with whichever server last worked, so after a failover
  you stay on Quad9, with malware filtering but no ad blocking, until it
  restarts.

- **The tray icons are now shipped and installed.** Both applets load their
  icons by absolute path from `~/.local/share/icons`, but the repository never
  contained them — a fresh install produced trays with no artwork, which looks
  like a crash. `install.sh` now places all four.

### Changed

- README: a section on the two tray toggles, with an annotated screenshot
  showing each icon in place and both of its states.

## [2.0.1] — 2026-08-23

### Fixed

- `ech-browsers.sh` could not detect a running browser at all. `chromium_running`
  tested `[ -e SingletonLock ]`, but that lock is a symlink to `hostname-pid`,
  which is not a real path — `-e` follows it and always reported false. The
  advertised "will not edit a running Chromium" protection never fired.
- Both detectors now look for an open file descriptor under the profile, which
  is the only evidence that survives sandboxing, and fall back to the lock file
  only for non-sandboxed profiles. A Flatpak or Snap browser records its
  *namespace* pid in the lock; testing that against host pids is meaningless and
  actively wrong — a stale Flatpak lock here named pid 2, and pid 2 is
  `kthreadd`, which is always alive.
- The descriptor scan was itself broken by `pipefail`: `find -print -quit |
  grep -q .` lets grep close the pipe first, so find dies of SIGPIPE with status
  141 and the pipeline reports failure. Replaced with command substitution.
- `ech-browsers.sh` now comments out earlier hand-written copies of the prefs it
  manages, tagged `// PANOPTES-SUPERSEDED`, instead of appending a second
  definition of each. `--revert` restores them, verified byte-for-byte.
- Tor Browser and Mullvad Browser tarball install paths added to the skip table
  so the report names them explicitly. Safety never depended on this — the
  browser table is an allowlist and an unlisted profile is never written — but
  a skip you cannot see is not a skip you can trust.

### Added

- README: a section explaining what ECH is, why SNI is the leak that DNS
  encryption does not close, and — honestly — what ECH does not protect.

## [1.0.0] — 2026-08-22

First public release: fourteen tools assembled from years of one-outage-at-a-time
scripts.

### Added

- DNS auditing and hardening: `audit-dns.sh`, `harden-dns.sh`, `checkdns`,
  `dns-toggle`, `dns-status.sh`, `dns-tray`.
- Monitoring and investigation: `netwatch`, `probesource`, `nettop`, `netcheck`.
- Repair and control: `netmaster`, `wifi-recover.sh`, `warp-killswitch`,
  `warp-tray`.
- `install.sh` / `uninstall.sh`, MIT licence, and CI running shellcheck at
  warning level and ruff's full default ruleset as fatal gates.

[3.2.1]: https://github.com/doug445/Panoptes/releases/tag/v3.2.1
[3.2.0]: https://github.com/doug445/Panoptes/releases/tag/v3.2.0
[3.1.10]: https://github.com/doug445/Panoptes/releases/tag/v3.1.10
[3.1.9]: https://github.com/doug445/Panoptes/releases/tag/v3.1.9
[3.1.8]: https://github.com/doug445/Panoptes/releases/tag/v3.1.8
[3.1.7]: https://github.com/doug445/Panoptes/releases/tag/v3.1.7
[3.1.6]: https://github.com/doug445/Panoptes/releases/tag/v3.1.6
[3.1.5]: https://github.com/doug445/Panoptes/releases/tag/v3.1.5
[3.1.4]: https://github.com/doug445/Panoptes/releases/tag/v3.1.4
[3.1.3]: https://github.com/doug445/Panoptes/releases/tag/v3.1.3
[3.1.2]: https://github.com/doug445/Panoptes/releases/tag/v3.1.2
[3.1.1]: https://github.com/doug445/Panoptes/releases/tag/v3.1.1
[3.1.0]: https://github.com/doug445/Panoptes/releases/tag/v3.1.0
[3.0.0]: https://github.com/doug445/Panoptes/releases/tag/v3.0.0
[2.5.0]: https://github.com/doug445/Panoptes/releases/tag/v2.5.0
[2.4.1]: https://github.com/doug445/Panoptes/releases/tag/v2.4.1
[2.4.0]: https://github.com/doug445/Panoptes/releases/tag/v2.4.0
[2.3.1]: https://github.com/doug445/Panoptes/releases/tag/v2.3.1
[2.3.0]: https://github.com/doug445/Panoptes/releases/tag/v2.3.0
[2.2.1]: https://github.com/doug445/Panoptes/releases/tag/v2.2.1
[2.2.0]: https://github.com/doug445/Panoptes/releases/tag/v2.2.0
[2.1.0]: https://github.com/doug445/Panoptes/releases/tag/v2.1.0
[2.0.1]: https://github.com/doug445/Panoptes/releases/tag/v2.0.1
[2.0.0]: https://github.com/doug445/Panoptes/releases/tag/v2.0.0
[1.0.0]: https://github.com/doug445/Panoptes/releases/tag/v1.0.0

# BisprBlow

A local dictation app for macOS. Hold your shortcut, speak, release, and
cleaned-up text lands at your cursor. Everything runs on the machine.

It is `BisprBlow` everywhere: the SwiftPM package, target and binary, `Sources/BisprBlow/`,
`Application Support/BisprBlow/`, and the bundle id `com.bisprblow.app`, which is also the
UserDefaults suite and the Keychain service. The suite holds the user's dictionary, bindings, theme
and pill anchor, so do not change the id again without a migration. `LegacyMigration.swift` copies the
settings from the earlier id on first launch of the current one and registers the login item again.
It does not copy the cloud session: the old Keychain item trusts only the old id, so reading it shows
a password prompt, and users sign in again once instead. The earlier id appears only there, as
`legacyBundleID`.

The fallback signing identity is a certificate named `BisprBlow Dev` in the login keychain, created by
`setup-signing.sh`. `build.sh` reads the name from `DEV_SIGN_IDENTITY` and uses it only when no
Developer ID certificate is present. TCC keys grants to the signing identity, so changing the
certificate makes Accessibility, Microphone and Speech Recognition prompt again.

Shortcuts are configurable per action — push to talk, hands-free, dictate and
send, cancel — bound to a key plus modifiers or to a mouse button, and stored in
`AppSettings.bindings`. fn is the shipped default for push to talk and Esc for
cancel, so "hold fn" is a default rather than the mechanic. Never write user
copy that names fn; read `AppSettings.holdPhrase` or `holdHint` instead.

Build, install, and relaunch with `./build.sh`. It installs one copy to
/Applications on purpose: two copies means two fn event taps fighting.
Run `.build/release/BisprBlow --self-check` after touching the cleanup or
dictionary text logic.

## Working with Kaleb

These are the patterns from building this app with him. They apply before every rule below.

**He dictates his messages, so read for intent.** Typos and misheard words are normal ("kaelb",
"mpushdpeloy"). Act on the clear meaning. Ask only when two readings lead to different work.

**When he gives exact words, use them exactly.** Copy he dictates goes in verbatim, including his
capitals and punctuation. Do not polish it.

**No AI-sounding copy.** He calls generic marketing text "slop" and rejects it. Write short, plain,
specific text. A one-word answer such as "Nope." is better than a careful paragraph. Do not add
claims he did not make, such as an exception or a caveat about a feature.

**Never name another product or company in user-facing text.** This includes the app, the
website, the demo and the FAQ. No Supabase, Slack, NVIDIA, Qwen, Wispr Flow or similar. Say
"a small open model" or "your team chat". Code, comments and bench notes may name them.
Exception (Kaleb, 2026-12-08): the website's benchmarks page (`/bisprblow/benchmarks`) may name
other apps and models, because a comparison that names nothing does not rank or get cited.
Every named claim there needs a source or our own measurement.

**A screenshot with one word ("bug", "biug") is a bug report.** Find the root cause, fix it,
then confirm it in the real installed app. Do not explain why it happens and stop.

**Ship directly when he says so, and he usually does.** "commit/push", "push everything" and
"deploy" mean do all of it now, without a check-in. For the landing page this is a standing
approval: commit, push to master and check the Vercel deploy. "Everything" means every repo the
work touched: the app, its tags, and the website.

**"Done" means verified the way a user meets it.** Build it, install it, launch it. For a release,
download-test it with the quarantine flag. For the website, confirm the live page after the
deploy. Report what you checked and what you did not.

**Go fast with parallel subagents.** For larger work, split it and give each piece to a Sonnet
subagent in one turn. Speed matters more than tokens. Check their claims before relaying them.

**Keep chat replies short.** He reads in a terminal. Lead with the result, then what he must do.

**He does the security steps himself.** He runs `tccutil`, stores notarytool credentials, types
passwords and uploads secrets. Prepare a script or command that reads keys from files, so no key
text passes through chat. Ask before you generate any signing or update key.

**Do not touch the remote Supabase beyond anonymous probes.** He applies SQL in the dashboard
himself. Locally, never use ports 54321-54323 or 55321.

**Motion: subtle, quick and snappy, never the stock fade-up.** The landing page uses a masked word
lift for the headline and a clip-and-focus reveal for the rest, each about half a second. Respect
reduced motion.

**Defaults he chose:** fn is push to talk and Esc is cancel, with no ⌃⇧ binding. Everything runs on
the Mac, and voice commands must too when they land. Updates install silently on quit.

## Shipping rules

One person uses this app and one person writes it, so there is no reviewer to wait
for and no branch to protect. Finish a change, review it, push it to main. A commit
sitting on a local branch helps nobody here, and the longer it sits the more the
next change has to reason around it.

Before pushing, run `./build.sh` and `.build/release/BisprBlow --self-check`, then
launch a code review subagent over the diff. Its brief is narrow on purpose:

- Cut the change to the smallest thing that does the job. A line that is not needed
  to make it work is a line to delete.
- Reuse what is already here. A second way to do something the app already does is
  the debt, whatever it costs to write.
- Take out what the change replaced. A superseded function, setting, or comment left
  behind is what makes the next reader guess which one is live.
- Every comment must say something the code cannot. Delete the rest.
- Name the dead ends. An abstraction with one caller, a flag nobody sets, a guard
  that cannot fire.

It is a reviewer, not an author: it reports, and the findings get fixed before the
push, not after. If it finds nothing, push. Push to main directly, with no pull
request and no waiting to be asked. Do not push a build that fails, a self-check
that fails, or a change whose findings are still open.

The exceptions are anything the user has to judge rather than read: a new UI
surface, a change to what gets inserted at the cursor, or anything touching signing,
packaging, or the accounts endpoints. Those stop for them.

## UI rules

The person using this app is dictating, not administering it. Most of them will
open the window once, look at their history, and close it. Design for that.

**Say what a thing does, not how it works.** "Respells mishears: work tree to
worktree" belongs in a tooltip on the toggle. Endpoint names, model ids, and
fallback states are not information a user acts on, so they do not get UI. If
you need them for debugging, log them.

**Plumbing gets no section at all, not even a last one.** There used to be an
Advanced group holding a provider menu, a model menu, and three fields for a
custom endpoint. It is gone. Which server is running and which model id it holds
are things the app finds out by asking, so putting them on screen only handed
the user a way to get it wrong, and "Auto / LM Studio / Ollama / Custom / Off"
asked them to have an opinion about five words describing our implementation.
What survives is the one axis they can actually judge: Fast or Accurate
(`AppSettings.Cleanup`), which picks the model and the deadline together. Before
adding a setting, ask whether it is a decision the user has any basis for
making. Nothing in this app collapses, and nothing hides.

**The section is "Writing", and it is not "Transcription".** The Writing card holds
Fast/Accurate; the writing styles (Formal., Casual, very casual) live on the Styles
page. Both decide how the app writes what it heard. Nothing in it reaches the
recognizer, so a heading naming transcription would promise that Accurate mishears fewer words — it does not; "prod" heard as
"proud" comes back wrong in both. "Cleanup" is the other wrong answer: accurate,
but it is our name for our second stage, and the user did not know there were
stages.

**A preview shows the thing, not a picture of it.** The theme swatches draw the
window in miniature — sidebar, nav, content cards, pill — every fill read from
the `Palette` being offered, so a swatch cannot promise a look the app will not
draw. They used to show a brand render on one card and a bare gradient on the
other, which is how you end up choosing a photograph and getting a settings
page. Names carry no accent dot and no one-line blurb: the picture is the
description, and a dot that only repeats a colour already on screen is
decoration.

**One control per job.** A field that accepts a list does not need a separate
Bulk Add button. A row that can be clicked does not need a copy icon. Before
adding a second control, check whether the first one can absorb it.

**Whole rows are the hit target.** History rows copy on click across the entire
card, not just on an icon. Sidebar items are clickable across the full width.
Use `.contentShape(Rectangle())` so the padding counts.

**Everything clickable gets `handCursor()`.** It is in Theme.swift. Do not
reach for `pointerStyle` (no-ops inside NSHostingView) or `NSCursor.set()` in
an onHover (flickers on every redraw, because the window owns cursor updates).
The modifier installs a real AppKit cursor rect.

**Align to the columns that already exist.** Nav icons sit 18pt from the
sidebar edge and their labels start at 45pt. The wordmark uses the same two
numbers. When something feels off, measure it before restyling it.

**Motion comes from Theme.** Use `.bjSnap` for state changes, `.bjSoft` for
transitions and reveals, `.bjHover` for hover. `appearIn(delay:)` staggers
content in. Do not invent new spring constants per view.

**Animate the thing that changed, nothing else.** A symbolEffect keyed on
`selected` fires on the row you left as well as the one you clicked. Key it on
a counter you bump only in the direction you care about.

**A theme is a `Palette`, and that includes the type face.** Seven built in —
System, Light, Dark, Aurora, Tide, Dune, Unhinged — plus the user's own (`CustomTheme`: base,
accent, pill colours and a wallpaper photo, stored in `Application Support/BisprBlow/themes/`).
The built-in wallpapers are drawn in code (`Wallpaper.swift`); no theme ships an image file. Nothing draws a colour, an image or a font
that did not come out of the table in Theme.swift — `.white` behind a text field
is how you ship a flashbang in Dark, so even that is a token (`field`), and every
`.font(.system(size:))` is `.font(.bj(size:))` so one theme can be in Comic Sans
without any view knowing. Adding a look is a case plus a palette; it appears in
Settings on its own.

System is not a sixth palette, it is Light or Dark chosen by the OS. It reads
`AppSettings.systemIsDark`, which App.swift keeps current by KVO on
`NSApp.effectiveAppearance` — published, because `Theme` is static and a view
repaints only when something it *observes* changes, so reading NSApp at draw time
would leave the window in whatever mode it launched in. Do not switch to the
AppleInterfaceThemeChanged notification: it fires before the app adopts the new
appearance, so reading it back lands on the old value about half the time. And
`Theme.applyToNativeControls()` has to run on every change, because switches,
menus, scrollbars and the traffic lights are AppKit's and it has never heard of
`Palette`.

**Anything that draws a palette colour stores `var themeID = Appearance.current`.**
`Theme` is a table of statics, so such a view holds nothing that depends on the
theme, and SwiftUI skips redrawing a view whose stored properties compare equal.
Switching to Dark left the section cards cream with white text on them, while
the page and sidebar around them went dark — the views that happened to redraw
were the ones storing a closure, which never compares equal. `@ObservedObject`
is not the fix: `Card` is a ViewModifier and the button styles are ButtonStyles,
and neither can observe anything.

**The joke theme is not an excuse.** Unhinged keeps near-black violet ink on
every one of its surfaces, so it is exactly as readable as Light. Somebody will
turn it on and leave it on. A theme nobody can read is not funny, it is a bug.

**Brand color is an accent, not a surface.** Blue for the selected nav row, the
mic glyph, links. Text stays ink. Do not put gradients on the logo or the
wordmark, and do not bake shadows into the app icon since macOS draws its own.

**Measure the pill before theorising about it — `--pill-demo <anchor>`.** It replays a real
release (recording → processing → idle, with the measured 476ms insertion gap) with no mic, model
or event tap, and prints the pill's drawn top, bottom and centre in screen points every 8ms. It
measures pixels plus the panel's own origin, because `rotationEffect` leaves the layout size
unrotated and the panel is resized by AppKit on a clock of its own, so a layout probe misses
whichever is at fault. Screen capture is not an option: `CGWindowListCreateImage` is gone in
macOS 26 and ScreenCaptureKit wants a permission this app deliberately does not hold. Take the
anchor as an argument — the CLI binary is not the installed bundle, so it has its own defaults
domain and never sees the real `pillAnchor`. Three sessions tried to fix "the pill jumps" by
reading code and asking the user what they saw, and two shipped a regression; the first run of this
found the cause in minutes.

**The pill's outer frame moves on the same spring as the capsule, and the panel is not involved.**
The capsule is centred in that frame, so any point by which the two disagree lands as *half* that
much displacement on screen — and on a side anchor a width disagreement is vertical travel.
Measured on `leftCentre`: sizing the frame from the incoming state snapped it ahead of the spring
and threw the pill 19pt up, exactly (106−68)/2, where it sat for 400ms. Two plausible fixes are
both wrong and both were measured: sizing the frame from the *panel* reproduces the same 19pt
(the panel is not what the capsule is positioned against), and filling the panel outright does
too. Only `.animation(Self.grow, value: targetSize)` on the frame holds — centre travel 22pt →
2.75pt on both side anchors.

**`NSHostingView.sizingOptions` must stay empty, or the panel resizes itself.** By default the
hosting view pushes SwiftUI's ideal size up to the window as its content min/max, and AppKit
applies it the instant the state changes — keeping the *top-left* corner, and without the
`reposition()` a deliberate resize carries. That made `resize`'s deferred shrink a fiction: the
panel shrank in 10ms anyway, and the 0.4s deferral only delayed the origin correction, which then
landed as a discrete 19pt drop. It is also why the deferral looked innocent in code review — it
was deferring the wrong half.

**Reach for the plainest control that works.** SwiftUI has sharp edges on
macOS: `DisclosureGroup` with a custom label has almost no hit target, so a
Button plus a rotating chevron beats it. When a native control misbehaves, drop
to AppKit rather than layering workarounds.

## Packaging rules

`./package.sh` builds `.build/BisprBlow.pkg`. `./build.sh` is still the local iteration path and
package.sh calls it, so the bundle is assembled in exactly one place.

**There is now a .dmg too, and it is the one to put behind a download link — `./dmg.sh`.** The .pkg
existed because the Fast weights had to be written to `/Library`, which a disk image cannot do. That
is no longer forced: `BUNDLE_WEIGHTS=1 ./build.sh` copies the 335 MB Fast model into
`Contents/Resources/models`, `LocalEngine.searchRoots` reads that directory, and the app then writes
nothing outside /Applications. 316 MB compressed, against the .pkg's 310 MB. Measured, not reasoned:
with `~/Library/Application Support/BisprBlow/models` moved aside, the installed bundle still lists
`Qwen3-0.6B-MLX-4bit` and `--clean` returns `"provider":"On-device"` — so a machine that has never
held weights gets real cleanup rather than silent `ruleClean`.

The copy happens BEFORE `codesign`, because anything added afterwards breaks the seal, and
`BUNDLE_WEIGHTS` is off by default so ordinary iteration does not build a 400 MB bundle for nothing.
`searchRoots` still reads `/Library` and still reads home first, so a machine that took the .pkg is
never asked to download weights it already has, and a hand-placed model still wins over both.

**package.sh stays.** Nothing about the .pkg became wrong — it is still the right shape for a
/Library install, and the weights-payload verification below is still how you check it. What changed
is that it is no longer the *only* shape.

**The app's version comes from the newest git tag, stamped into the staged `Info.plist` by
build.sh.** `Info.plist`'s own `0.1.0` is only the fallback for a tree with no tags, and it used to
be the whole story: the literal never moved, so every build ever made claimed the same version. The
version exists because the update check compares against it, and `UpdateChecker.isNewer` treats
anything it cannot parse as *not behind*, so an untagged build simply never nags. `package.sh` and
`dmg.sh` default `VERSION` to the same tag, so an installer cannot claim a different version than
the app inside it.

**Sparkle installs updates, and `UpdateChecker` stays for installs that predate it.** v0.2.4 was
the first build with Sparkle. `AppUpdater` starts it only when `Info.plist` has `SUPublicEDKey`. It
reads `SUFeedURL`, which is `releases/latest/download/appcast.xml`, so each release carries its own
feed and nothing else needs an edit. `SUAutomaticallyUpdate` downloads in the background and
installs on quit. Sparkle compares `CFBundleVersion`, which build.sh sets to
`git rev-list --count HEAD`, so a release must come from a commit with more history than the last
one. The `updateFeedOverride` default points the feed at a local server for a test, and
`AppUpdater.feedURLString` reads it. Remove it after the test. `UpdateChecker` asks
`api.github.com/repos/khicken/bispr-blow/releases/latest` once at launch, and a newer tag becomes one
line on Home. Its button now opens the Sparkle window.

**The Sparkle EdDSA private key signs every feed, and losing it strands every install.** It is in
the login Keychain and backed up in `~/.bisprblow-signing/sparkle_ed25519_private.key`, beside the
Developer ID key. Never regenerate it: installed apps accept only feeds that this key signs.

**Versions: every release adds 1 to the last number, written with two digits, and the middle number
moves only when Kaleb says so** (Kaleb, 2026-12-18: "we shouldnt be bumping minor versions that often").
After v0.3 come v0.3.01, v0.3.02 and so on, for fixes and features alike. `UpdateChecker.isNewer`
compares each part as a whole number, so 0.3.01 equals 0.3.1: never use both. The older rule
added a digit for a fix (v0.2.59 → v0.2.591). It made 0.2.7 older than 0.2.591 and forced v0.3. The website
version is `BISPRBLOW_VERSION` in `khicken/website`, `src/app/site.ts`. The download links use it
as the tag, so push it only after the release has its files.

**Releases run in GitHub Actions on a pushed `v*` tag; see RELEASING.md.** `release.yml` builds,
signs, notarizes, staples, then publishes `BisprBlow.dmg` and `appcast.xml`. It needs six repo
secrets, which `~/.bisprblow-signing/set-github-secrets.sh` uploads. Kaleb runs that script, not an
agent. Without the secrets, release from the Mac: tag, `./dmg.sh`, then
`gh release create vX .build/BisprBlow.dmg .build/appcast.xml`.

Every failure is silence, deliberately: offline is the normal case for this app, and the site says
it works with the wifi off. The one other unbidden request is Parakeet's first-run model download
(see Speech recognition rules), which happens once per machine. That is why the off
switch's help text says so out loud (`AppSettings.checkForUpdates`, on by default — an opt-in check
nobody finds is dead code).

**Drive it with `--update-check <version>`**, which takes the version to compare as an argument
because the CLI binary has no bundle and therefore no version of its own — without it this path
could only be exercised by cutting a second release. It runs on a RunLoop rather than `awaitSync`:
`UpdateChecker` is `@MainActor`, so the work needs the main thread the semaphore would be holding.

**Comparison is numeric per component, and a string compare is the trap.** "0.10.0" sorts below
"0.9.0" as text, so the first release past .9 would tell nobody at all — which is exactly the
release where nobody would think to check. `--self-check` covers that plus the unparseable tags.

**Test a release the way a stranger gets it, with the quarantine flag.** A browser download carries
`com.apple.quarantine`, and Gatekeeper refuses an unnotarized app with no way past the dialog. Copy
the dmg and the app, add the flag with `xattr -w com.apple.quarantine`, then run
`spctl -a -t open --context context:primary-signature` on the dmg and `spctl -a -t exec` on the app.
Never tell people to remove the flag.

**The Fast weights are not deselectable, and that is not timidity.** Fast means the smallest model
installed, so a machine holding only the 1.7B resolves *Fast* to it as well — the Writing setting
becomes a label with one model behind both sides. Shipping the 335M always is what keeps that
setting honest, and it is also what keeps the app from launching into silent `ruleClean`.

**Weights install to `/Library/Application Support/BisprBlow/models`, not `~/Library`.** A .pkg
cannot write to a home directory without moving the whole install to the user domain, which drags
the app out of /Applications with it. `LocalEngine.searchRoots` scans both, home first, so a
hand-placed model still wins over the installed one.

**The Accurate weights are NOT in the installer, and dropping them is what took it from 2.06 GB to
310 MB.** They were 1.7 GB of the old package against the app's 67 MB and Fast's 335 MB, and they
were an installer *choice*, so most of that download was bytes a box could turn off — which saved
disk and nothing else, since both payloads sat inside the one file either way. `ModelDownloader`
fetches them on demand from `lmstudio-community/Qwen3-1.7B-MLX-8bit`, the same repo package.sh used
to install and the one bench/results.md was measured on, and `SettingsView` offers that download
exactly when `LLMCleaner.accurateNeedsModel` says Accurate would collapse onto Fast. (An earlier
version of this file claimed no such code existed. It did.)

**That makes the download path load-bearing, so it has a seam: `--download-accurate`.** It drives
the real `ModelDownloader` and prints progress, because until it existed the whole path had been read
and never once run. Exercise it with the 1.7B moved out of `Application Support/BisprBlow/models`.

**package.sh fails the build when the bundle has no metallib**, because MLX aborts the process
rather than throwing and there is no degraded mode to notice later. Verify payloads with
`lsbom -s` on the extracted component BOMs; the weights are worth diffing against the source, since
a truncated safetensors is invisible until first dictation. Both were checked on the 310 MB package:
one weights payload, 21 entries, no 1.7B anywhere, and all nine Fast files sha256-identical to
source.

**After a .pkg install, `./build.sh` refuses to run until you hand the bundle back.** Installer
leaves `/Applications/BisprBlow.app` owned by root, and build.sh's `rm -rf` then fails part-way
through it rather than at the start. The guard prints the `sudo rm -rf` plus `pkgutil --forget` to
run; testing the installer and then iterating locally is the normal cycle, so expect it.

**Releases are signed with "Developer ID Application: Kaleb Kim (KJSH5ZMN74)" and notarized.** The
certificate expires in December 2027. `build.sh` prefers it over the self-signed `BisprBlow Dev`
identity and adds `--options runtime --timestamp --entitlements`. It signs Sparkle's nested code
inside-out before the app. `dmg.sh` signs the dmg, then notarizes and staples it when the
`bisprblow` notarytool profile exists. On a machine without the certificate every step falls back,
so contributors can still build. Do not "simplify" the detection away.

**A signature change makes macOS forget the permission grants.** TCC keys Accessibility, Input
Monitoring and Speech Recognition to the code requirement. After the move to the Developer ID, the
app showed its permission notice while System Settings showed it granted. The fix is
`tccutil reset <service> com.bisprblow.app`, then grant again. That is a security setting, so
Kaleb runs it.

**The hardened runtime is why `BisprBlow.entitlements` exists, and it holds exactly one key.**
`com.apple.security.device.audio-input` — under a hardened runtime the mic is blocked without it,
and a hardened runtime is what notarization requires. Not the App Sandbox: the event tap and
inserting text into arbitrary apps do not survive it.

## Accounts rules

**The Supabase project's dashboard settings are in `db/SETUP.md`, and sign-in is broken without
them.** Four of them — schema, the Magic Link email template, the Google provider, the redirect
allow-list — none reachable from code, all invisible in a diff. Two have already been mistaken for
app bugs: a stock email template sends a link to `localhost` and never a code, because the default
body is `{{ .ConfirmationURL }}` and the app asks for `{{ .Token }}`; and an unconfigured Google
provider answers `authorize` with a JSON error rather than a redirect. Check that file before
reading the client.


## Cleanup rules

Losing the user's words is the worst outcome, worse than leaving fillers in.
`looksTruncated` rejects any cleanup that elides content (an ellipsis anywhere,
or under 55% of the transcript) and falls back to rule-based cleaning of the full
text. Add a case to SelfCheck.swift whenever a new failure shows up.

**The recognizer writes an ellipsis where the speaker paused, and it is stripped at
the source** (`Transcriber.withoutPauseMarks`, applied at all four points a
transcript leaves the recognizer). Do not treat an ellipsis in `raw` as something
the speaker dictated: that assumption put "to see... If we already offloaded" at
the cursor, and it disarmed `looksTruncated`'s elision check on every dictation
containing a pause. Fixing it at the source is what keeps that check armed.

That 55% is measured against the transcript with its fillers **already removed**,
not the raw one. Measuring against the raw count builds in a bias exactly as large
as the share of the transcript that was filler, so the more disfluent the speech,
the likelier a correct cleanup is thrown away — backwards. It cost us a real one:
"um um so uh uh i think we should just ship it um today and see what breaks" came
back correctly cleaned in nine words and was discarded, because 55% of the raw
eighteen is ten.

**There are two prompts, not one.** `systemPrompt(vocabulary:lowTouch:)` picks by
category: coding gets the low-touch pass, everything else gets polish. They exist
because the doctrine above and "rewrite disfluent speech into complete, coherent
sentences" cannot both be true, and on the coding path — a terminal, an editor, a
prompt for an AI coding agent — the reader is a machine that parses disfluency
fine, so rewriting is all risk and no reward. Each variant has its own few-shot
array: a low-touch *rule* paired with rewriting *demonstrations* loses, because in
a 4B model the demonstrations win. Both prefixes stay static so each keeps its own
KV cache entry, and `warmUp()` primes both — miss one and the first dictation on
that path pays full prefill (~3.5s) and silently falls back to rules.

**The LAST few-shot demonstration in a category is copied, not generalised from.** At 0.6b the
nearest same-category demo dominates, and for a while the final `(general)` demo was a question —
so every short general *imperative*, a shape with no demo of its own, came back as that question.
"send the invoice to finance" and "add a note about the pricing change" both shipped the literal
string "Did the Kubernetes deploy work?"; "cancel the meeting" became "did the meeting cancel?".
Six of these reached a user's history. Questions, long dictations, coding and chat were all fine,
because each had its own nearest demo. Nothing caught it: every guard is floored at 12 content
words, so a short dictation has none at all — the floors are right for their own false-positive
rates, and the fix belongs in the prompt. `fewShot` therefore ends with a short `(general)`
imperative, and the vocabulary demo must not drift back to being last. When you add a demo, ask
what shape is now nearest to the shapes that have none.

**The respeller is four tiers of spelling, and none of them is sound.** `misheard` swaps a few
homophones the recognizer picks the wrong side of ("Maine" → "main"); `exact` takes the dictionary's
casing; `near` respells at one edit (two from eight letters); and two words that join into a term
join ("work tree" → "worktree"). Acoustic correction happens upstream, where the audio still exists:
Parakeet's CTC rescorer plus each term's heard-as aliases (see Speech recognition rules).

**There is no phonetic tier any more, because it never fixed anything.** `loose` respelled a
sound-alike by phonetic key, licensed only beside a word the same pass had corrected. Replayed over
the raw transcripts of 500 dictations from `history.json` it changed nothing at all — removing it
leaves `--vocab` output byte-identical — so it made 0 fixes. Where it did fire, it corrupted: once
`near` respells an invented spelling, `loose` rewrote the real English beside it — "We move the front end
from Versel." shipped as "We move the frontend prod Vercel.", and "Ask Claude to open the Bisperblo
works tree." as "Ask Claude to open dev BisprBlow repo tree." A phonetic key drops every vowel, so one
edit between keys is a huge neighbourhood: "Says"/"git", "for"/"Vite", "the"/"dev", "any"/"JSON".
Its licensing rule had already been patched twice — an exact hit and the two-word join each used to
count as evidence, and the join alone caused 13 of 16 corruptions over 432 dictations ("Says North Wind
for all six." → "git northwind Vite all six."). The cost of removing it is the pair it was written
for: "Robin Devy" now comes out "Robin Devi". Teach "Robin" as heard-as for Rohin instead; do not
bring a sound-alike tier back downstream of the recognizer.

**The dictionary must never respell a word the recognizer got right.** `near` matches at one edit
with no other evidence, so `levenshtein("code", "xcode") == 1` put "just put a Xcode Vite for it" at
the cursor. Across the shipped dictionary: "git" ate gift/gist/grit, "Vite" ate site/cite/bite,
"Swift" ate shift, "linter" ate liner/linger/linker, "Claude" ate clause. The gate is
`LLMCleaner.englishWords`, macOS's own `/usr/share/dict/words` — being real English is the
discriminator. A length floor is the obvious fix and the wrong one: "Devy" → "Devi" is four
letters and is the case the dictionary exists for. The set is empty when the file is missing, which
restores the old behaviour rather than disabling respelling, and `warmUp` builds it so the first
dictation does not spend its deadline on it.

**An inflection of a term IS the term, heard correctly.** "docs" is one edit from `doc` and is not in
`/usr/share/dict/words`, so `near` respelled it, destroying the plural: "run the docs page locally"
shipped as "run dev doc Vite locally" while the phonetic tier still existed. `tier` returns `.none`
for a bare s/es difference in either direction. The cost is a mangled plural of a term going
unrespelled ("kubernete"), which is the recoverable direction.

**Measure the respeller against `history.json`, not by reading it — `--vocab`.** One dictation per
line of stdin, the real dictionary, `applyVocabulary` alone. Vocabulary corruption has now shipped
twice and neither time was reachable from a test: the damage lands after the model, so `--clean`
hides it behind an endpoint and `--finish` never calls this at all. The bench cannot see it either.

**Low touch means delete, repunctuate, respell — and it is checked, not trusted.**
`rewordsContent` requires every output word to be a subsequence of the transcript,
or to come from the closed set the user gave us (dictionary + on-screen words).
Digit-leading tokens and two-words-as-one compounds are exempt. It catches the
failure `looksTruncated` structurally cannot: a swap keeps the word count
identical. It is deliberately blind to deletion and capitalization, so the two
guards complement rather than replace each other, and it only runs on the coding
path — a good polish rewrite fails it by design.

Do NOT resolve self-corrections on the coding path. "X, or actually Y, or maybe Z"
is a speaker listing three options and is indistinguishable from a correction
without knowing what they meant. Leaving both halves in is recoverable; deleting
the wrong one is not.

**A dictation of 8 words or fewer never reaches the model** (`LLMCleaner.verbatimWords`). Not a
latency trick — the model is measurably worse than `ruleClean` at that length, and the way it is
worse is exactly what users report as "it cuts off my words". The recognizer has already done the
job: SpeechAnalyzer returns "Second is." capitalized, punctuated and final, so there is no run-on to
break and nothing to add beyond stripping a filler, which `ruleClean` does deterministically.
Measured over 100 real dictations from `history.json`, 45 of them at or under 8 words, replayed
through qwen3-0.6b: model and rules agree on 33 of 45, and of the 12 disagreements the model loses
content in 8 and improves 2 cosmetically. The losses are the bug reports — "Second is." → "Second.",
"We're currently on Cloud Flare is non-interactive." → "We're currently on Cloudflare.", "Update the
uh, this cookbook, Doc." → "Update the cookbook, Doc." — plus it flattens questions the recognizer
got right ("Hello?" → "Hello.") because its demonstrations all end on a period.

This is a skip rather than another guard because no guard can work here. `looksTruncated`'s short
branch needs 3 words and allows a 50% drop, so "Second is." → "Second." clears it; `losesContent` and
`dropsTail` are floored at 12 content words; and "is" is two letters, so the content-word guards
cannot see it go at any floor. Strict equality is the only rule that would catch it, and it rejects
the legitimate "Yeah, commit push." → "Commit push." 8 is where this user's data turns over — the
model first earns its keep at 9 words, where real self-corrections and stutters appear ("we are
working on, um, we're investigating" → "we are investigating", "cloud flare turns tile" →
"turnstile"). Re-derive it from `history.json`, not by feel: the bench cannot help, since only one of
its 27 cases is that short. `applyVocabulary` runs in `clean`, outside `cleaned`, so the dictionary
still respells a misheard name on this path. Nothing above the threshold changes.

**`dropsTail` checks position, not presence, and the prefix loosener carries one character.** Both
halves were holes, and one 149-word dictation went through both: it lost its entire closing sentence
("There's stutters or filler words that aren't needed, then that's for the cleanup too") and every
guard stayed silent. Scanning all of `cleaned` let an earlier "when doing a bunch of intense cleanup"
satisfy the check at index 38 of 128, and even scanning only the last quarter, "clean" is a
five-character prefix of "cleanup" so the surviving "...should clean that up" passed too.
`losesContent` was blind because the dropped tail repeats words from the body, and `looksTruncated`
saw 82%. Measured cost: still **0 of 27** bench cases across two full runs, so the false-positive
rate that decides this guard did not move. The one-character slack keeps the morphology the loosener
exists for (`regions` → `region`) and drops the coincidences.

**The cleanup deadline scales with the transcript** (`deadlineMs(words:)`,
900ms + 6ms/word capped at 2500 for Fast, 2000ms + 15ms/word capped at 6000 for
Accurate — read the function, this line has been stale before: it said 400ms for
long enough that `bench/results.md`, which prints the real figure in its header,
disagreed with it in the repo). A flat budget is wrong in both directions: measured on
qwen3-0.6b, twelve words clean in 0.20s and 240 words in 1.51s, so a flat 450ms
sent every long dictation — the content that most needs the model — to the rules
path. Nobody minds 1.5s after speaking for ninety seconds. Missing the deadline
ships `ruleClean` and leaves `resolved` alone: slow is not the same as broken.

Measured over 25 cases (`bench/results.md`), the tradeoff to know: qwen3-0.6b
holds 0/25 inside the budget but rewords all four long agent-prompt cases, so the
guard fires and rules ship. qwen3-1.7b rewords none of them at 100% recall and
misses the budget on 19/25. That is the real content of the Fast/Accurate setting;
do not relabel either one without re-running the bench.

**Fast and Accurate are a model *and* a deadline, never one alone.** Fast takes
the smallest model installed (`smallFamilies`); Accurate takes the careful order
(`carefulFamilies`, led by qwen3-4b-2507) and a budget scaled to match — see
`deadlineMs`, which owns both numbers. Give the careful model the fast budget and
it is not more accurate, it just misses the deadline and ships the same
`ruleClean` text later: the worst of both, and invisible from outside. Benched on
qwen3-1.7b over the 25 cases, the careful budget leaves 2/25 over, both of them
cold-load outliers of the kind `warmUp()` exists to absorb. Fast falls through to
the careful order when the machine has no small model, because "Fast" still has
to mean cleanup rather than nothing.

**Selecting Accurate without a careful model on disk does not crash — it silently writes with Fast.**
Measured: `--clean` returns normally, exit 0, `provider` still "On-device". `firstModel` ends in
`return chatIDs.first`, and generic `"qwen"` in `carefulFamilies` matches the 0.6b before that, so
the setting moves and nothing about the writing changes. This became reachable the moment the
installer made the Accurate weights optional, so `LLMCleaner.accurateNeedsModel` detects the collapse
(Accurate and Fast resolving to the same id) and Settings offers the download instead of pretending.
Both sides call `LLMCleaner.pick`, so what is offered and what would be resolved cannot drift apart.

**`ModelDownloader` stages into a dot-prefixed directory, and that is the whole safety mechanism.**
`installedModels()` enumerates with `.skipsHiddenFiles`, so `.incoming-<name>` is invisible to the
scanner and a half-written model can never be loaded — MLX aborts the process on a truncated
safetensors rather than throwing, at first dictation rather than at download time. Files are also
size-checked against the Hugging Face listing before the directory is moved into place. The repo is
`lmstudio-community/Qwen3-1.7B-MLX-8bit`, the same weights package.sh installs and bench/results.md
was measured on; downloading anything else makes those numbers describe a different app.

**Name every model size before the family that contains it.** `carefulFamilies`
ended in a generic `"qwen"`, and on a machine holding only qwen3-0.6b and
qwen3-1.7b that matched the 0.6b — so Accurate resolved to the same model as Fast
and the setting silently did nothing. A pattern loose enough to match a family
will match its smallest member.

**Output style is a post-pass, not a prompt rule.** Both settled cases — no em
dashes, and the per-context writing style (`WritingStyle.apply`, chosen on the Styles page:
Formal., Casual, very casual; coding gets none) — are substitutions applied after cleanup. A 0.6b model obeys a style instruction
unreliably, the prompt prefix is cached for latency so every added line costs, and
a post-pass holds on the rule-based fallback path too, where there is no model to
instruct. Sentence casing is applied in `clean` around `cleaned`, because all six
of that function's exits end at the cursor.

**A spoken enumeration becomes a numbered list, and that is a post-pass too** (`numberedList`, in
`clean` after `applyVocabulary`, so the rules path and the coding path get it as well). "One, X, two,
Y, and three, Z" comes out one item per line. Every condition in it is a real false positive: the
number needs a comma, colon, full stop or "is" after it, the count starts at one and climbs by one,
every number after the first opens a clause, and every item holds a word — which is what keeps "steps
one and two", "agents 1, 2, and 3", "testing, one, two, three" and "the first one is the Canary" as
prose. Measured over this machine's 500 BisprBlow dictations plus 1573 Wispr Flow ones (raw and
formatted): 3 conversions, all wanted, and no false positive. Most of what Wispr Flow turns into a list
has no spoken numbers at all ("another one would be..."), and no deterministic pass can find that.

**The model decides bullet lists, with one list demo per category** (Kaleb asked on 2026-12-16 for
the model to judge lists and for real bullets). At this size the model copies only a demo of its own
category: with one `(general)` list demo, qwen3-1.7b made no list in Notes or Mail (writing) or Slack
(chat). With one demo each for writing, chat and general it scored 18 of 19 cases, and no prose case
became a list. The 0.6b makes almost no lists, but it does not invent them either. From 40
words Fast cleans in pieces, so `bulleted` decides there. The model writes "- ", and `bulletMarks` changes it to "•" outside the
coding path. The old 80-word `bulleted` rule now runs only on text no model saw whole, and it needs
listing words ("also", "another", "finally"...). On length alone it bulleted 5 of 31 replayed real
dictations, and all 5 were questions or reasoning. Test prompt changes with mlx-lm and
`enable_thinking=False`, because the app renders with that flag. Without it the same prompt gives
different output.

**Quotes: spoken markers are a pre-pass, implied quotes are the model's job.** `spokenQuotes` changes
"quote X unquote" (or end quote, close quote) to `"X"` before the model runs. It needs a closing
word and does not let the quoted text hold another "quote", so the noun ("a quote for the roof") stays
as it is. The prompt asks for quote marks around what someone said or wrote, an error message or a
label. On 31 replayed real dictations it added quote marks in 6, and 5 of them were right. `sanitize`
strips wrapping quotes only when there is no other quote mark inside.

**A sentence the model dropped whole is a rejection** (`dropsSentence`). Replayed over 233 real model
cleanups, about a third lost at least one non-filler word, and 7 lost an entire sentence while every
other guard passed, because they judge the dictation as one bag of words and are floored at 12 content
words: "I have bypass permissions on.", "That's pretty exciting.", "It doesn't make any sense." Under
half of a sentence's content words surviving anywhere in the output counts as gone. Fires on 0 of 30
bench cases and on none of the replayed cleanups that kept their sentences.

**The text already in the field never goes into the cleanup prompt, and `inventsContent` rejects a replacement.**
It was there, labelled "context only, do not clean or repeat", so the model could copy its spellings.
On 2026-12-18 qwen3-0.6b returned that text in place of the dictation, twice in a row: the user said "Or
would it be fine keeping it on the text data?" and got the previous dictation again. Replayed, it
copied in 13 of 210 runs with the field text and in 0 of 210 without it, whatever was dictated before, so
the prompt cache was not the cause. The benefit was never there: the bench case for it failed in nearly
every saved run. `draftTerms` still biases the recognizer. `inventsContent` rejects a cleanup when over 40%
of its words were not said. Over 245 real cleanups it fires on those two only.

**No em dash ever lands at the cursor.** It is a model tic rather than something
the speaker said, and a comma carries the same break. Enforced in `sanitize` as a
substitution, not asked for in the prompt: a 0.6b model obeys a style rule
unreliably, the prompt prefix is cached for latency so every line costs, and the
low-touch guards are blind to punctuation by design. The few-shot demonstrates the
comma too, since demonstrations outweigh instructions at this size.

**Fast cleans 40 words and up in pieces on the model that is already loaded** (`inPieces`, Kaleb,
2026-12-18: "transcriptions that are over like forty words take too long. Can you chop?"). It replaced his
2026-12-11 choice "Model by length", which swapped in the 1.7b. Pieces are whole sentences grouped up to 30
words; a longer sentence is its own piece. A piece that loses a content word, a negation, a number or a fifth of its words (`dropsAnyContent`), ships `ruleClean` for that
piece only; no piece escalates. Replayed over 62 real dictations of 40 to 644 words, 1.7b against pieces:
median 4.0 s against 0.7 s, p90 8.8 s against 1.5 s, words lost 0.6% against 0.3%. Without that check the pieces
lost 2.4%, up to 22% of one dictation. The cost: no model sees a long list whole, so only `bulleted` can
list it. The 1.7b made no list in those 62 either. Windows still uses `CarefulWords`.

**A guard rejection escalates once to the careful model before falling back to rules.**
The guards are the app's own signal that a dictation was too disfluent for the fast
model, and shipping `ruleClean` on that signal is what "chunky" feels like. The retry
runs on the careful budget plus a cold-prefill allowance, only in Fast mode, and only
when the careful order resolves to a genuinely different model. It also runs only when
`ruleClean` changes the transcript (a filler or a repeat). Fluent speech that the fast
model mangled ships the rules at once: both escalations logged on 2026-12-09 were
fluent, and the careful model returned the input verbatim after about 3 s. Exercise it
with `--clean` (stdin `{"raw"}` → the full resolution/guards/escalation path against
the live endpoint) and a disfluent transcript.

**The in-process engine holds ONE resident model and ONE cached prompt sequence.**
Consequences, all load-bearing: warmUp warms only the resolved model (warming the
careful one too would swap the fast one back out and hand the first real dictation a
cold load); of warmUp's two prefix warms only the LAST survives, so warmUp warms the
prefix of the last dictation's category last (`lastLowTouch`), and before the first
dictation coding stays last — a category switch costs a prefix re-prefill
(~0.3-0.9s, inside every deadline) rather than a model load, and the common case
pays none (see memory/cold-start.md); every
escalation swaps models and pays the careful model's load plus a full prefill, which
is why its deadline carries a +6s allowance; and after an escalation the fast model
is re-warmed in the background or the next ordinary dictation pays the reload and
misses its deadline, turning one bad dictation into two. (LM Studio, retired, had
the same shape for a different reason: its MLX prompt cache held one prefix
globally across models.)

Qwen3 models are hybrid reasoners and LM Studio's MLX runtime ignores both
`reasoning_effort` and `chat_template_kwargs`. The `/no_think` switch on the
last user message is what actually works: 8s and 1400 reasoning tokens becomes
0.2s and 1. Append per-dictation content to the last message only so the
server's cached prompt prefix survives.

**And the switch goes on its own LINE, never appended to the transcript.** The last user
message ends `Transcript: <words>`, so ` /no_think` landed *inside* the transcript — and the
low-touch rules promise every spoken word survives, so the coding path copied it out. Measured
over 15 short terminal dictations on qwen3-0.6b: 10 of 15 wrong glued, 0 of 15 on its own line,
same latency (134ms vs 141ms). Five echoed the switch, mangled past `sanitize`'s literal
`/no_think` strip ("/no_thing", "/no_ideas", "/no_"), which tripped `rewordsContent` and shipped
rules. The other five stopped cleaning and copied the nearest few-shot demo instead: "revert the
last commit" → "Commit the last commit.", "make the build script executable" → "Commit the build
script executable.", and "git checkout dash b kk slash fix pill jump" → the literal "Commit the
worktree changes." That reads as the demo-copying failure below, so the tempting fix is another
demonstration — measured, it is not: adding a short coding demo leaves 9 of 15 wrong and costs
the 1.7b a case it was passing. A corrupted transcript line is the cause. Only qwen3-0.6b was
affected (1.7b: 0 of 15 either way), so it was Fast-mode only — the default. `--self-check`
asserts the line placement, and `bench/bench.py` mirrors it.

Cross-platform note: SpeechAnalyzer, Foundation Models, and SwiftUI are all
Apple-only. Anything aimed at Windows or Linux needs llama.cpp and either
whisper.cpp or sherpa-onnx instead.

## Speech recognition rules

**Parakeet transcribes, not Apple, and the decision was measured on the user's own voice.**
`bench/asr/` holds 28 read-aloud clips (`clips/`, gitignored), a runner per engine, and
`run_all.sh`, which times every engine one at a time. 27 variants across Parakeet v2/v3/Ultra,
Phonon, Whisper turbo, Qwen3-ASR, Granite 4.1, Nemotron streaming and Moonshine:

| engine | WER | dictionary terms | wait, short | wait, 20s |
|---|---|---|---|---|
| Apple SpeechTranscriber | 19.9% | 45% | 159ms | 588ms |
| Parakeet Ultra + CTC vocab + English guard (shipped) | 10.3% | 82% | 88ms | 315ms |
| Qwen3-ASR 1.7B + vocab prompt | 8.2% | 86% | 606ms | 2.3s |

Qwen3-ASR and Granite are marginally more accurate and seven to ten times slower: about 7s after a
60s dictation, on an app whose user picked it for feeling instant. Do not swap toward them without
re-running the bench. `app` in `run_all.sh` is the shipped path itself (`--transcribe`), and on 48kHz
copies of the clips it scores 10.4%/87%, so the bench describes what runs.

**The dictionary reaches the recognizer now, and that is most of the win.** Apple's
`contextualStrings` is a no-op on `SpeechTranscriber`. FluidAudio's CTC keyword rescorer
(`VocabularyBoostingSession`) re-checks the transcript against the audio for each dictionary term:
without it Ultra gets 60% of terms, with it 88% before the guard below and 82% after. Measured
settings, each a loss to change:
- Default thresholds. FluidAudio's documented "dictation" thresholds (`cbw: 0, minSimilarity: 0.7`)
  dropped recall to 64%, and almost every term back to the mishear.
- `boostable` drops a spaced spelling of another term. Given "Bispr Blow" and "BisprBlow", the rescorer
  writes the spaced one.
- The built-in `mishears` table aliases only Claude (quad, claw, clawed, clod). Ultra writes "clod",
  which is a real word, so nothing downstream will respell it. The same table for BisprBlow measured
  worse. Everything else is the user's: `AppSettings.heardAs`, set by clicking a Dictionary row.
- Dictionary only, not the draft's on-screen terms. Every unspoken term is one more chance to
  replace a word that was heard correctly.

**The rescorer must not replace a word the recognizer heard right — `Parakeet.isMishear`.** It
decides on acoustics alone, so a term that sounds like a common word takes it. Unguarded on the
user's clips: "code" → Xcode, "model" → Modal, "error" → Terraform, "Write" → Vite, "strip" →
Stripe, "Thing" → staging, "Claude and" → Claude Code. The user reported the first two in daily
use. Same doctrine and same word list as `applyVocabulary`: if every heard word is real English,
the replacement is refused, unless it is a `mishears` alias or the term with its spaces removed. "Real English" includes inflections (`LLMCleaner.isEnglishWord`): web2 lists "manage" but not
"managing", so until 2026-12-15 the rescorer turned the user's "managing" into the term "staging".
It costs six correct fixes on the clips, each a real word heard for a term: entry → Sentry,
Cloud → Claude, Christian → Krishin (twice), "works tree" → worktree, CSH → zsh. Term recall
drops 88% → 82%, WER 10.1% → 10.3%. That trade is deliberate: a missed fix leaves a word that was
already wrong, a false one breaks a word that was right.

**Heard-as is how the user wins those back, and it is offered, never learned silently.** Kaleb chose on 2026-12-15 to keep the offer for real-word terms such as "staging": automatic adding skips English words, and the offer stays. A word in
`heardAs` is an alias, so it passes the English guard for that one term: "Christian" listed under
Krishin brought both clips back (term recall 82% → 85%, WER 10.3% → 9.9%). When the user corrects
inserted text to a term already in the dictionary, the pill asks "Hear X as Y next time?" with a
Learn button. It never adds the pair on its own, because one deliberate "model" → "Modal" edit
would then teach exactly the over-correction the guard exists to stop. It also offers only when the
recognizer's raw transcript held the word: a word cleanup produced never reaches the rescorer.
`canAddHeardAs` refuses an alias that is itself a term, because that lets the rescorer swap one
right word for another.

**And it offers only when the audio supports the term (`Parakeet.supports`).** Asking is not
enough on its own: a user who changes "model" to "Modal" because they decided to name the product
gets the prompt, and Learn then teaches the over-correction anyway. So the dictation's CTC log-probs
and token timings ride along to the correction watch (`Parakeet.Heard`, about 52 KB per second of
speech, held by the watch's closure and gone when it settles: the next dictation or 120s), and the
spotter scores the term and the heard word over where the heard word was spoken, ±0.1s. The prompt
needs the term within 1 of the heard word, per token. Measured over 29 corrections on the bench clips
(`--self-check`, `checkHeardAsEvidence`), term minus heard: Christian → Krishin -0.05 and +0.88,
entry → Sentry -0.20, works tree → worktree -0.33, Docker file → Dockerfile +0.02, 11 labs →
ElevenLabs +8.76, against every deliberate change at -1.76 or below (code → Xcode -1.76, strip →
Stripe -1.83, model → Modal -2.48, thing → staging -10.04). Three real mishears score with the
changes (CSH → zsh -1.07, Cloud → Claude -1.92, coin → Qwen -3.49) and go unoffered: acoustics alone
cannot tell them apart, and missing a prompt is the recoverable direction. The margin is 0.1s, not
the session's 0.5s, because at 0.5s the window reached the next word: "Playwright test" with "test"
changed to Playwright found the spoken Playwright beside it and passed. No Parakeet (the Apple
fallback, or before it loads) or no dictionary means no evidence, so no prompt; so does a heard word
the spotter cannot score (no finite score for either word), or one that occurs more than once in
the dictation, since the wrong occurrence could be scored.

`Parakeet.aliases` returns sorted lists, and that matters for speed: the boost session is rebuilt
whenever the aliases change, and with a `Set`'s order every dictation looked like a change. That
cost about 70ms per dictation (88ms → 158ms median) until it was sorted.

**Batch recognition, with the preparation done during speech (`ParakeetStream`).** Parakeet still
transcribes the whole clip on release; Nemotron streaming and Moonshine stream, and both lost on
accuracy. What moved is the work around it, and the text is bit-identical to doing it all on release.
The resample to 16kHz runs as audio arrives, through one converter per dictation that carries its
filter state across buffers (a converter per buffer restarts the filter at every boundary, which is
what made this look impossible), and a sample-rate change starts a new one. The dictionary's CTC pass
runs on FluidAudio's own 15 s windows (2 s overlap) as each one fills, so release computes only the
last window and merges. That copies two FluidAudio internals, the overlap and `mergeOverlapFrame`;
`--self-check` feeds a `say` clip in 100ms buffers and fails if the log-probs or the rescorer's
replacements differ from `VocabularyBoostingSession.rescore` over the whole clip. Measured with
`--transcribe` (which now feeds 100ms buffers in real time) over the 48kHz clips, wait after release:
20 s dictations ~400ms → ~280-350ms, 60 s 1035ms → 550ms, and under 15 s unchanged (~120ms), since a
short clip is one CTC window and that window is the release one. Text identical on all 28 clips.
Cancel waits for the in-flight CTC window, so no work outlives its dictation.

**Apple stays as the fallback, and it is live for the first ~40s after an install.** `Parakeet.load`
downloads about 700MB into `~/Library/Application Support/FluidAudio/Models` on first run, then
loads. CoreML compiles the models for the Neural Engine on first load of each new binary: 32-40s
measured after `./build.sh`, then 363ms on the next launch. Until `isReady`, `startSession` uses the
SpeechAnalyzer path exactly as before.

**Both installers carry the weights (`BUNDLE_SPEECH=1`, set by dmg.sh and package.sh), so a fresh
Mac downloads nothing.** 701 MB in `Contents/Resources/models`; the installed app is 775 MB.
`Parakeet.linkBundledModels` symlinks them into FluidAudio's cache folder instead of loading them
by path, because `VocabularyBoostingSession` reads its tokenizer from that cache folder no matter
where the models came from: loaded by path alone, the dictionary would silently stop applying.
Measured with the cache moved aside: links created, Parakeet ready in 28.5s (first compile), the
clips score 10.1%/88% exactly as from the cache, and the bundle seal still verifies after a run.
A real folder in the cache wins over the bundle, and a link a removed app left dangling is replaced.

`./build.sh` without the flag does not bundle, so local iteration stays fast. Do not test an
installer and then switch back to local builds without knowing this: the links point into
/Applications/BisprBlow.app, the local build replaces that bundle without the weights, the links
dangle, and the app downloads 700 MB again.

The links hold only because FluidAudio treats Ultra as unpinned (revision "main"), so a complete
folder counts as current. If a FluidAudio bump pins its revision, `AsrModels.download` writes
through the link into the bundle: a broken seal on a .dmg install, a permission error on a .pkg
one. Check this before bumping the version.

**`swift build` needs `--disable-keychain`.** FluidAudio ships a binary xcframework, and with
keychain lookups enabled SwiftPM can fail fetching it ("Failed to find credentials ... status -128").

## Audio capture rules

**Never use `Tink` for a start cue, or any other sound macOS has already assigned a meaning.**
`Tink` is the tick macOS plays for a keystroke it refuses, so opening a dictation with it told the
user their shortcut had failed on every single dictation — reported as "the invalid key input sound".
`Basso`, `Funk`, `Sosumi` and `Frog` are alert sounds and are out for the same reason. The pair is
`Purr` (start) and `Pop` (end): unclaimed, and audibly different from each other, which is the whole
job when two sounds are all that tell you whether a dictation began or ended. Both are held as
instances and touched at launch by `preloadSounds`, because `NSSound(named:)` reads from disk on first
use and the start cue fires on the pre-mic path. `--self-check` asserts both names still resolve — a
nil `NSSound` makes `playSound` a silent no-op with nothing in the log. The on/off switch already
existed (`AppSettings.soundsEnabled`, default on, keyed `launchSoundEnabled` in defaults).

**Measure the signal before blaming the model.** A weak or clipped mic comes back
as confident wrong words, never as silence, so it is indistinguishable from a
cleanup problem from the outside. `AudioRecorder.logSignal` writes one line per
dictation — sample rate, channels, seconds, mean RMS and peak in dBFS, clipped
sample count. Speech wants roughly -30 to -12 dBFS mean; under about -45 is a gain
problem no prompt or model work will fix. Measured on this machine with the macOS
input volume at 30/100: mean -33 to -42 dBFS with peaks as low as -22, i.e. 20 dB
of unused headroom, which is the likeliest remaining source of proper-noun mishears
("pork tree", "blue jet bottles"). Check `osascript -e 'input volume of (get volume
settings)'` before touching recognition code.

**Capture is AVCaptureSession, and going back to AVAudioEngine breaks every ordinary
mic.** AVAudioEngine wants one device supplying both input *and* output. Point its
input node at an input-only device — which is the built-in mic, and every USB mic
that is not also a speaker — and the graph gets a 0ch/0Hz output format and fails to
initialise with `-10868`; `installTap` then *raises* on the dead chain and SIGABRTs
the app, because Swift cannot catch an ObjC exception. `setDeviceID` does not fix it
and neither does anything else: the node latches its format when it is created and
never renegotiates, so a selected device is simply never heard. Measured across
twelve variants (tap-before-start, tap-after-start, `format: nil`, `reset`,
`deallocateRenderResources`, the raw `kAudioOutputUnitProperty_CurrentDevice`,
waiting out the configuration change, a fresh engine): the USB PnP mic and the
built-in mic captured 0 frames on all of them, and the EarPods captured only because
they carry speakers. `AVCaptureDeviceInput` takes an arbitrary device by design —
95744 frames from the same USB mic, same ~150ms startup.

This is what the device picker was silently doing for its whole life, and it is why
"the model can't understand me" was worth checking against the signal first.

**Run `--mic-check` after touching capture.** It drives the real `AudioRecorder` for
two seconds against the *selected* device and prints the frame count, so the capture
path is testable without the keyboard — before it existed, an input-only mic
capturing nothing could only be caught by asking the user, and it shipped twice. It also
caught a `frameLength`-set-after-copy bug that the standalone harness did not have.

**The mic opens ~150ms after the shortcut, and `AudioRecorder.start` is where it
goes.** The pill shows "recording" the instant the gesture fires, but speech before
the mic opens is captured by nothing. Measured with `ActivationTrace` (see
`Log.swift`) over warm dictations: `onStart=0ms pill=4-10ms session=13-21ms
mic=165-177ms`, and ~270ms on the first dictation after launch. `startSession` is the
small half — about 15ms; the rest is the capture session starting, 145-152ms measured
directly by `--mic-check`. Reordering around `startSession` would buy 15ms, not 150.

The 30s warm window is what skips that cost across a burst, and it is a product
decision rather than a free win: a running session holds the microphone, so the macOS
mic indicator stays lit between dictations. `isRunning` gates delivery, so a warm
session's buffers are dropped rather than fed. Still no pending-buffer queue without
re-measuring.

**Build the audio converter from the buffer, never from a format read earlier** —
and more generally, never from any format read before the samples exist.
`beginRecording` used to read `recorder.inputFormat` and hand it to the transcriber
*before* `AudioRecorder.start` applied the selected input device, so on any
non-default mic at a different sample rate the `AVAudioConverter` was constructed
for a format the buffers never had — and AVAudioConverter does not recover, it
silently yields nothing for the whole dictation. `Transcriber.feed` now builds it
lazily, keyed on `buffer.format`, which also survives a device change mid-session.
That is why `startSession` takes no `inputFormat`. The same mistake one call later is
what aborted the app: a `format:` handed to `installTap` that the hardware no longer
had.

**A capture that produced nothing must never reach the recognizer.**
`finalizeAndFinishThroughEndOfInput()` does not return on an analyzer that was never
fed, so `finishRecording` hung in `.processing` and the pill spun on the dots until
the app was force-quit — the user-visible face of the bug above. It now checks
`recorder.capturedFrames` first and shows which mic produced nothing. Silence is a
failure the user has to be told about; the alternative is dictating into nothing and
not finding out.

## Inference runtime rules

**Upstream LocalLLMClient's prompt cache was structurally broken, twice over, and the
fix lives in our local copy.** The known bug: the KV trim ran inside
`assert(llama_memory_seq_rm(...))`, which Swift compiles out under `-O`. The deeper
bug, found by instrumenting rather than trusting the first fix: at EOS the generated
reply is merged into the cached prompt *text*, so the next prompt — which never
contains the previous reply — fails the `hasPrefix` match and the cache NEVER hits.
Every call was a full re-prefill on a context that never shrank; in the real app,
where no two dictations render the same prompt, `onDevice` would have died after ~6
dictations no matter what the assert did. The local copy replaces the text cache with
a token-level one (diff the new prompt's tokens against what the KV holds, trim at
the divergence, decode only the tail) — the same mechanism llama-server uses.
Measured after the fix: flat 192ms warm on identical prompts, 150ms median on varied
transcripts against the warm static prefix, vs LM Studio's 0.33s. Watch for it
climbing monotonically across calls; that is the signature of the cache not matching.

The dependency is the published fork `github.com/khicken/LocalLLMClient`, pinned to revision
`7741fbcd` (tag 0.5.0 plus both KV-cache fixes) — not the local checkout an earlier version of
this file described, so a clone needs nothing on disk beside it. No upstream PR yet, at the
user's request. **If you switch it back to a local path, that clone needs
`git submodule update --init`**: its C sources are symlinks into a llama.cpp
submodule, and without it `swift build` fails on `build-info.h` — while the previous
binary keeps sitting in `.build/release`, silently passing self-check. Check
`strings .build/release/BisprBlow` for something you just added if a change seems
to have no effect.

`LLMCleaner.endpoints` lists `onDevice` **first**, earned on a bench run: the MLX
backend running the same Qwen3-0.6B-MLX-4bit weights LM Studio served reads 96%/85%
recall/quality at 0.19s median over the 26 cases, against LM Studio's 96%/85% at
0.33s — parity by construction, since it is the same runtime and the same weights.
LM Studio was uninstalled on that result; the weights moved to
`Application Support/BisprBlow/models`. GGUF quants were tried first and lost on
quality, not speed (Q4_K_M 77%, Q8_0 78-81% — the quantization itself, not sampling;
repeat-penalty was tested and ruled out). The app no longer reads GGUF files at all, so
`llama.framework` is gone from the bundle. A machine that loses its metallib gets `ruleClean`.

**MLX aborts the process — no throw, no fallback — without `mlx.metallib` beside the
executable.** The name is `mlx.metallib`, NOT `default.metallib`: the first path
`load_colocated_library` tries is `<binary dir>/mlx.metallib` (device.cpp:140); the
"default" name only resolves inside a SwiftPM resource bundle. SwiftPM cannot compile
.metal sources, so build.sh compiles mlx-swift's eight JIT kernels with `xcrun metal`
(needs the Metal Toolchain component, ~700MB one-time download) and copies the result
beside the binary in both .build/release and the app bundle. `LocalEngine.mlxAvailable`
gates MLX model discovery on that file existing.

**Never cancel an MLX generation.** Metal asserts — and aborts the whole app — when a
generation is cancelled mid command-buffer commit; the deadline race used to do
exactly that on every miss (reproduced ~1 in 3). `LocalEngine.complete` drains the
MLX stream in a detached task that outer cancellation cannot reach, so a deadline
miss returns rules while the abandoned generation finishes quietly and is discarded.
The cost is that the next completion waits for it to settle, which `maxTokens` bounds
(about 13s for a model that loops). The deadline race returns rules on time either way.

The fork carries a prompt-prefix KV cache for MLX (token-level diff, trim at
divergence, prefill only the tail), measured 363ms → 39ms on identical calls and
~70-100ms on varied transcripts.

**The in-process dependency is pinned by revision, not version.** The fork that
carries the KV-cache fixes has no tag past 0.5.0, so a revision is the only stable
reference to it.

**Never block the main thread waiting on a `Task` in a CLI path.** `main()` on a
`@main` type is MainActor-isolated, so a plain `Task` inherits that isolation and
can never run while a semaphore holds the main thread. It deadlocks outright with no
log output, which reads exactly like a hung model. `App.swift`'s `awaitSync` uses
`Task.detached` for this reason.

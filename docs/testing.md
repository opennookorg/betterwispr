# Verification checklist

The validation record below lists checks actually performed. The remaining
unchecked items are procedures, not passed tests. Record the commit, macOS
version, Mac model, input device, engine/model and date for future runs. A
successful build does not verify microphone capture, clipboard behavior or
general recognition accuracy.

## Settings window and navigation check

Automated: `swift build`, `swift test` (three timing-sensitive tests in
CapsuleTests, TextOutputTests and YTDLPTests failed once under the full parallel
run and passed when rerun alone) and `python3 scripts/localization.py check`
passed. The checks below have not been exercised in the running app yet.

- [ ] ⌘, and the menu bar's Settings… open the Settings window in front, also
  with Show in Dock off. The sidebar's Settings… button opens it too.
- [ ] The toolbar shows General, Dictation, Output, Feedback, Meetings, Privacy
  and About. Each tab scrolls, and every former Settings row appears once,
  apart from Vocabulary, which is now a page of its own in the sidebar.
- [ ] Each ⓘ button opens a popover with the row's full explanation; VoiceOver
  reads "More about …" and the text.
- [ ] Search "clipboard", "calendar" and "sound": results name their tab and
  section, and choosing one switches tab, scrolls to the row and tints it briefly.
- [ ] Dictation › Voice commands › Show List… opens the sheet; Done and Return close it.
- [ ] Switch System, Light, Cream and Dark in General: the Settings window and
  dashboard both follow, and Cream keeps its page colour in every tab.
- [ ] Home's Microphone and Delivery tiles open Dictation › Input device and
  Output › Paste into the active app. With history off, Open Settings shows
  Privacy › Save dictation history. Calendar's Choose calendars opens Meetings.
- [ ] Notetaker's toolbar switches between Notes and Calendar; starting a
  meeting or opening a note returns to Notes.
- [ ] The dashboard toolbar shows Ready and the model, Listening… while
  recording, and its button starts and finishes dictation.
- [ ] Shortcut recorders, Send keys recorders, Keep history's delete warning and
  permission Allow… buttons behave as before.
- [ ] In French, tab names, section headers and the search placeholder are translated.

## Return to starting window check

"Return to starting window" (`AppSettings.returnToStartingWindow`, on by default)
captures the starting window alongside the target app and focused element and
raises/activates it before pasting when focus moved to another app or window.
Unit tests in `TextOutputTests` and `CoreTests` cover destination matching,
same-window fail-fast behavior, polling retries/timeout/termination/cancellation/
settle loss, send-window matching, and settings backward compatibility; they do
not move real OS windows or post `⌘V`.

- [ ] Start dictating in a text field of one app, switch to another app (e.g. a
  browser page) while speaking, and stop. The starting app and window return to
  focus and receive the pasted transcript.
- [ ] Repeat across two windows of the same app (e.g. two browser or editor
  windows). The starting window is raised and receives the paste.
- [ ] Switch to a different tab or field inside the same window while dictating.
  The new tab/field stays untouched and the manual-paste card appears.
- [ ] Close the starting window while dictating. Nothing is pasted into another
  window and the manual-paste card appears.
- [ ] Turn off Settings > Output > Return to starting window and switch
  apps while dictating. Focus stays where you switched and the transcript is
  copied for manual paste.

## Interface localization

Native Core `.lproj` folders declare interface languages, each with a matching
permission folder under `Resources`. `L10n` discovers the Core SwiftPM resource
bundle's languages and resolves the host bundle's preference; unsupported
languages use English. Explicit-locale tests select resource bundles without
writing `AppleLanguages` or other user preferences. Normal interpolation uses
Foundation format arguments; numeric counts use native `.stringsdict` plural
rules. Contextual tables distinguish keyboard keys, sound names, appearance,
recording actions and writing contexts that share English source text.

See [Add an interface language](localization.md) for staged templates and the
paired folder activation step. Run the source and tool checks with:

```sh
python3 scripts/localization.py check
python3 Tests/localization_tools_check.py
```

`LocalizationTests` covers explicit French and English lookup, unsupported
language fallback, quotes, newlines, literal percent signs, repeated/reordered
arguments, plural counts 0/1/2, mixed plural/string arguments, contextual labels,
canonical model metadata and user-provided names. Resource and permission
coverage follows all declared languages. A tiny fixture bundle exercises new
language selection without a registration list. Tool tests use temporary
resource fixtures to exercise initialization, validation and fake packaging.
English templates and legitimately unchanged translations are accepted;
plural categories can differ between languages.

After `./scripts/build-app.sh`, run the following read-only inspection against
the reported app path. It checks that all source languages, table contents,
permission messages and generated language metadata match the actual bundle:

```sh
python3 Tests/localization_check.py /path/to/BetterWispr.app
```

The Core resource bundle belongs in `Contents/Resources`. Localized
`InfoPlist.strings` files are copied directly into each app language directory
so macOS can display permission prompts. English base permission descriptions
remain in `Info.plist` for fallback. The build does not install or launch the
app or change its preferences.

Manual validation remains separate from automated lookup and packaging checks:

- [ ] With each translated app language selected, inspect onboarding, the menu
  bar, Home, Settings, Models, Vocabulary, Style, History, Insights, Meetings,
  meeting details, Ask, Transcribe and About. Check clipping and accessibility
  labels at the normal window size and with larger text.
- [ ] With English selected and with an unsupported app language, verify the
  English fallback and that resource keys or printf placeholders are not shown.
- [ ] Inspect each language's singular/plural counters, including zero and
  dynamic keyboard labels. Keep custom connection/model/participant names
  exactly as entered.
- [ ] In a separate authorized permission trial, verify the translated
  microphone, speech recognition, system audio, Calendar and Apple Events
  descriptions.
- [ ] Verify local-only selection, cancellation, shortcut, paste and clipboard
  behavior with the existing checklists. Localization tests do not exercise
  these macOS interactions or validate recognition quality.

`StylePreview` shows French presentation samples while preserving the existing
English-only cleanup behavior. Interface resources do not add dictation
languages, cleanup rules or voice commands.
No app launch, installation, permission prompt, model download or live Claude
interaction is part of this source-only localization validation.

## Semantic spoken lists: local trial

Use English (or Auto with English speech), Style → Auto cleanup → Medium,
and Apple's on-device cleanup model. Keep Use screen context off for this
trial. Text goes through `TranscriptPolisher.polish`, which uses the model to
infer list structure from meaning. The selected model decides whether the text is a list and identifies item boundaries. A shared renderer matches the quoted fragments to the original text and refuses invented items, reordered spans or omitted non-framing words. Explicit numbering cues select numbering only after the model has identified a list. The renderer needs three items, or two when the speaker numbered them, so "Pick up milk, bread and eggs" with a two-item answer stays a sentence. Each item starts with a capital and ends with a period or its spoken question or exclamation mark, and numbered items lose the spoken ordinal.
The first edit can form a list by itself. The layout pass runs only when `TranscriptListFormatter.isLikelyList` finds explicit order, a sentence with three or more parts, or phrasing repeated three times. "New line" and "new paragraph" are converted by `VoiceCommands` before the model. A dictation with such breaks skips the layout pass, and an edit that loses or adds lines keeps the Light text, so the breaks survive. Selected-text cleanup uses `TranscriptPolisher.selectionInstructions`, skips the layout pass, and keeps the Light text if the edit adds or removes list markers.
Light cleanup only removes fillers, stutters and clear repairs. Parakeet remains the independent speech-recognition engine. The layout pass uses the same selected cleanup provider as editing; Apple Intelligence is used for this local trial. No subscription is required, and no cloud provider is used as a fallback. The existing built-in model and other cleanup providers use the same layout interface; their quality has not been live-verified in this trial.

| Say naturally | Expected structure |
| --- | --- |
| Okay, let's do my shopping list. I need to buy milk, I need to buy bread, another thing, buy eggs, then buy flour, then buy donuts. | Introduction and five bullets |
| I need to buy milk I need to buy bread and I need to buy eggs. | Three bullets, without an introduction |
| I need milk, bread, eggs, flour and donuts. | Five bullets |
| We need to update the website, send the invoices and book the room. | Three bullets |
| The release needs a keyboard shortcut that works, a history that survives restarts, and a way to copy the result. | Three bullets |
| For tomorrow please call Sam, renew the insurance, pick up the parcel and water the plants. | Four bullets |
| Open the app, sign in, choose the report and press export. | Four numbered steps |
| I bought milk after work, then went home because it was raining. | Prose |
| I put the milk next to the bread and realised I had forgotten the eggs. | Prose |
| The first room is upstairs and the second room is downstairs. | Prose |
| I met Alex, Sam and Jo at the station. | Prose |
| I visited Paris and Tokyo last year. | Prose |
| Call Sam next Tuesday about the renewal. | Prose, keeping "next" |
| Send the report to Sam today new line call the vendor about the delivery date | Two lines, no list |
| Thanks for the update new paragraph I will review the draft this afternoon | Two paragraphs, no list |
| We launched a new line of products last spring. | Prose, keeping "new line" |

The first seven examples are lists because they enumerate requested items,
requirements, independent tasks or ordered actions. The rest describe a
connected narrative or comparison, or dictate a line break. Words like “then”,
“first” and object names alone do not decide the format. Keep every action, item,
quantity, qualifier and negation; formatting is not permission to invent or
summarize content.

Local model trials invoke the production text method directly with synthetic
text, so they test semantic formatting independently of speech-recognition
mistakes. Run the same phrases through the live app to test the full path.

On 2026-11-06 (macOS 27.2, Apple's on-device model, the commit that adds this
record), the internal `TranscriptPolisher.polish` method ran on synthetic text
after `VoiceCommands.apply`, with no microphone, recognition or paste:

| Samples | Runs | Result | Layout calls |
| --- | --- | --- | --- |
| Short "new line" and "new paragraph" dictations | 18 | 18 kept the break, none became a list | 0 |
| Long dictations with a cue | 4 | 2 edited with the break kept; 2 flattened by the model, so `polish` returned nil, which keeps the Light text and its break | 0 |
| Ordinary "new line" and "new paragraph" wording | 4 | 4 unchanged, no break | 0 |
| Ordinals in prose | 24 | 24 stayed prose | 0 |
| Explicitly numbered points | 6 | 6 numbered lists | 4 |
| Lists without numbering | 16 | 16 lists | 12 |
| Prose | 18 | 18 stayed prose | 4 |
| Selected text (two sentences, one existing list) | 6 | 6 formed no list; the existing list kept its markers | 0 |

Four self-correction samples ran 12 times each on this prompt and on the prompt
it replaced: 44 of 48 and 43 of 48 removed the rejected wording. The misses
differed: this prompt left "Sorry I mean eight." in 4 of 12 table bookings; the
earlier prompt left "Sorry I meant Priya." or similar in 5 of 12 name swaps. Both
prompts also dropped "please" from the room sample every time. "Email the draft to
Jordan no wait Casey before lunch." was not corrected in 5 of 5 runs on either
prompt. These small runs validate those cases, not arbitrary model accuracy, and
other cleanup providers were not run.

- [ ] Dictate these examples into TextEdit with Medium and Apple selected.
  Compare History's original transcription and formatted text.
- [ ] Repeat with each writing tone; numbers/bullets and line breaks survive.
- [ ] With Light/None or a non-English language selected, no model-based list
  inference runs. If the selected cleanup model is unavailable, times out or
  returns an unsafe edit, the app retains Light cleanup without a cloud fallback.
  If only the layout pass fails, the edit is kept without list formatting.

The structured layout is currently bounded to 20 items. Model output can vary; a likely list may take several seconds longer because it needs a separate layout call. A passing text trial does not establish general
recognition accuracy or verify microphone, shortcut and paste permissions.

## Cohere Transcribe 2 check, 2026-12-18

Environment: Apple M5 Pro with 24 GB, macOS 27.2.1, FluidAudio 0.18.7, debug
`BetterWisprCLI` from the working tree unless a line says release. This Mac has the Command Line Tools
without Xcode, and their toolchain lacks the `FoundationModelsMacros` and
`SwiftUIMacros` plugins. Every build and test below therefore ran with the
`@Generable`, `@Entry` and `@State` macros replaced by hand in uncommitted
copies of `MeetingNotesGenerator.swift` and the app's views. The tree as
committed was not built.

- `--download-model cohere-transcribe-2-nano` installed the v3 encoder, v4
  decoder, vocabulary and word timestamp head in 32 s, using 568 MB on disk.
  `--download-model cohere-transcribe-2` took 87 s and uses 4.1 GB.
- `make offline-test` passed for both models: with the network denied, the JFK
  clip came back word for word and four seconds of digital silence came back
  empty. Before the provider skipped silent windows, Cohere Transcribe 2 wrote
  "I'm gonna go ahead and put that in the middle." for that silence; Nano
  wrote nothing. Four seconds of white noise at about -46 and -30 dBFS and a
  50 Hz hum came back empty from both without the skip.
- Four `say` clips with Spoken language on automatic: 10.7 s English, 8.5 s
  French, 1.7 s English and 53.2 s English, which takes two overlapping
  windows. Both models returned every word of each clip, the French one in
  French. Parakeet Ultra returned the same words, so these clips show that the
  models run, not which is more accurate.
- Nano, four clips in one process: 0.24 to 0.32 s for each clip of about 10 s
  and 1.35 s for the 53 s clip, with a peak memory footprint of 74 MB.
- Cohere Transcribe 2: maximum resident size 3.9 to 4.2 GB, peak memory
  footprint under 200 MB. Its encoder took about 1 s for a window in the
  fastest calls and 9.6 to 11.5 s in most, with little CPU time, while the Mac
  had 3.5 of 4 GB of swap in use, so a clip of about 10 s took between 1.5 and
  13 s. With `computeUnits: .all` the first clip took 69 s, later clips 0.4 to
  0.5 s, and the maximum resident size reached 16.6 GB, so the provider keeps
  FluidAudio's default for the 2.0 models.
- Cohere Transcribe (03-2026) with FluidAudio 0.18.7: a new download installs
  the same encoder, v2 decoder and vocabulary as before. With FluidAudio's new
  default compute units each window took about 20 s, 87.6 s for the 53 s clip.
  With `.all`, which 0.17.5 loaded it with, the first clip took 99.8 s, later
  clips 0.78 to 0.84 s and the 53 s clip 4.6 s, with a maximum resident size of
  6.6 GB. The provider passes `.all` for this model.
- Parakeet Ultra as installed by BetterWispr 0.1.6 loaded and transcribed the
  same clips.
- Release build (Swift 6.4.2 from the Command Line Tools): the first version of
  this change made one `loadModels` call with
  `decoderVariant: original ? .v2 : nil, computeUnits: original ? .all : nil`.
  The debug CLI loaded the v4 decoder for the 2.0 models, but the release app
  and the release CLI asked for v2 and failed every dictation with "Decoder not
  found at …/cohere_decoder_cache_external_v2.mlmodelc (variant: v2)". Printing
  the two values before the call made the release build pass nil again, so the
  values were right and the optimized call was not. The provider now makes one
  call per checkpoint with constant arguments. With that, the release CLI
  returned every word of the 10.7 s, 8.5 s French and 53.2 s clips from Nano
  (0.27 to 0.80 s), Cohere Transcribe 2 (1.2 to 12.8 s) and 03-2026 (66 to 71 s
  for each separate run, the first prediction in a process as in the November
  check), and nothing for digital silence from the 2.0 models. 03-2026 wrote
  "Thank you." for that silence; this was not compared with FluidAudio 0.17.5.
- `swift test --no-parallel` passed 578 tests. `python3 scripts/localization.py check`,
  `Tests/localization_tools_check.py`, `Tests/evaluate_check.py` and
  `Tests/release_check.py` passed.
  `phraseBoosterCountsAsInstalledOnlyAfterACompletedInstall` needed its
  stand-in model folders to hold `coremldata.bin` and `model.mil`, which
  FluidAudio 0.18.7 requires before it counts a compiled model as cached. A
  phrase booster installed by 0.1.6 holds both.
- The release app was installed and used for one dictation with Nano before
  the fix above: the shortcut recorded and the provider failed with that error.
  A dictation after the fix has not been confirmed.
- **Not exercised:** the Models install button, the Spoken language label in
  Settings, the idle warm-up, a completed live dictation, meeting notes and
  media transcription; a build with Xcode's toolchain; macOS 14 and 15;
  Japanese and Chinese; recorded speech other than the JFK clip; and a
  representative accuracy corpus.

## Cohere Transcribe check, 2026-11-13

Environment: Apple M4 Pro, macOS 27.2.1, `BetterWisprCLI` from the working tree.

- `.build/debug/BetterWisprCLI --download-model cohere-transcribe` installed the
  q8 encoder, v2 decoder and vocabulary in 197.8 s, using 2,166,452 KB on disk.
- With the network denied by `sandbox-exec`, the release CLI ran `--bench` over
  four `say` clips in one process. The model loaded in 2.7 s. The first clip
  took 60.5 s and later clips 0.58 to 1.02 s. Separate `--transcribe-file` runs
  each took about 64 s whatever the clip length, so the cost is the first
  prediction in each process rather than the audio.
- A 6 s English clip and a French clip came back word for word. An 18.8 s
  English clip came back with every word, with "Yesterday," and "Next week,"
  punctuated and the commas around "longer than planned" dropped. A clip made by
  repeating the 6 s English clip three times came back as one sentence.
- After review, the provider decodes windows of at most 15 s, cut at the
  quietest tenth of a second, and blocks only repeated 8-token phrases. A 37.5 s
  clip made of the 18.8 s clip twice came back with both copies in full. The
  three-times clip came back as one full sentence plus its second half, so the
  model still drops some deliberate repetition.
- `swift build`, `python3 scripts/localization.py check` and the new Cohere
  tests passed. `swift test` failed in timing-sensitive tests
  (`pendingSendStaysCancellableThroughTheFinalPromptCheck`,
  `liveTranscriberPassesOnlyWhileRunningAndOnlyOverNewAudio`,
  `ytDLPDownloadsIntoAPrivateFolderItDeletesAfterSuccessErrorAndCancel` and
  others), which also failed on the base commit 3e29be8 on this Mac and passed
  when run alone.
- **Not exercised:** the app's Models install button, the idle warm-up and
  live dictation with Cohere, macOS 14 (where the model should not be listed)
  and macOS 15, and a representative accuracy corpus.

## Microphone silence and stop stall check, 2026-10-31

Diagnosis came from the installed 0.1.6 build with Codex transcription, macOS
27.2, Mac15,6. On 2026-10-30 one AirPods dictation recorded 26 s of exact
zeros. coreaudiod logged "HFPInputShimDevice StartIO without owning airpod" and
took ownership about 100 ms later without restarting the input. A relaunch a
minute later recorded normally. Fourteen healthy AirPods starts that day sent
their first nonzero buffer between 0.66 and 1.13 s after the queue started. A
separate 35 s dictation logged "Finished input" with no recognition, no network
request and no transcript. The app did not log failures then, so its cause is
unknown. Two macOS CPU reports from 2026-10-26 show 52% CPU for three minutes
with the main thread in SwiftUI and Core Animation commits.

The contributor reported that a test blocking the main actor for 0.7 s while
the stop buffer arrived 40 ms after Stop failed with `inputStalled` before the
capture worker recorded progress, and passed after. The suite keeps
`stopBoundaryArrivesFromTheCaptureThreadWithoutTheMainActor` instead, because
blocking the main actor made other timing tests flaky in a parallel run. The
contributor also reported running the same changes on 0.1.6 from 2026-11-01 to
2026-11-06: 53 finished dictations, no "stopped delivering audio" failure and no
silent-input restart. These are contributor reports, not maintainer checks.

Watch the app's log with
`log stream --style compact --predicate 'subsystem == "org.betterwispr.app"'`.

Still manual:

- [ ] Play audio from an iPhone to AirPods that are also paired with the Mac,
  then start a dictation on the Mac and keep speaking. The log shows
  "Restarting input after 2s of digital silence" once, and words spoken after
  the first 2 s are recognized.
- [ ] With the built-in microphone, a USB interface, and AirPods already used by
  the Mac, dictate several times, including a few seconds of silence before
  speaking. No restart is logged.
- [ ] Choose an input that sends exact zeros, such as a virtual device with
  nothing playing. One restart is logged, not more, and the dictation ends with
  no speech.
- [ ] Stop a dictation while the app is busy, such as while the history window
  scrolls a long list. The dictation is transcribed, and the log shows
  "Main thread lag" for it rather than "Dictation failed".

## Interfaces with more than two inputs, 2026-11-13

Issue #71 reported "No microphone input is available" with a Focusrite Scarlett
for both Automatic and the explicit device. `AVAudioFormat` returns nil for a
float format with more than two channels and no channel layout, which this Mac
confirmed for 3, 4 and 18 channels, and the capture path turned that into the
error. Capture now asks the Audio Queue for at most the first two channels.
`microphoneCaptureRecordsAtMostTheFirstTwoInputsOfAnInterface` covers the
format. No interface with more than two inputs was available, so the Audio
Queue's channel reduction has not been exercised on hardware.

Still manual:

- [ ] With a Scarlett or another interface with more than two inputs, dictate
  with a microphone on input 1, then on input 2, with Automatic and with the
  interface chosen. Both are transcribed, and the log shows
  "Started input queue: ... channels=2".
- [ ] With a Scarlett 4th gen, play audio on the Mac while dictating. The
  loopback audio is not transcribed.
- [ ] Dictate once with the built-in microphone and once with a 2-input
  interface. Both behave as before.

## Send to Claude check, 2026-10-22

The original contributor reported manual checks on macOS 26. During PR review,
Ghostty and VS Code terminal auto-send were removed because title matching could
accept a shell after Claude exited. These terminals now paste only. The reviewed
version still needs the live checks below; automated builds and tests do not
verify real event delivery or terminal consent.

- [ ] Turn on Send to Claude. Dictate into Claude Desktop's message box with
  Hold to talk and with Toggle. The capsule shows ↵, the text is pasted and
  submitted, and the listening status says "Release ⌥Space to send". With a
  Claude Desktop button or menu focused, nothing is sent.
- [ ] The Claude Code panel in VS Code sends. VS Code terminals, open files and
  Ghostty tabs paste without sending, including a shell with a stale Claude title
  while Claude runs in another tab.
- [ ] Quit VS Code, open it, and dictate into the Claude Code panel first. The
  text is pasted, not copied, and sent.
- [ ] With Terminal and iTerm2 allowed in Settings, a tab running claude sends
  and a shell tab doesn't. Quit claude in a tab and dictate there: no send. With
  permission denied, nothing is sent and no prompt appears while dictating. The
  waveform doesn't stutter while recording in Terminal.
- [ ] With a Claude Code permission prompt showing, Return answers it, as the
  caption warns.
- [ ] Hold Shift as you press the shortcut, and separately add Shift just before
  releasing it. The text is pasted, not sent, and the hold still ends on release.
- [ ] With Send to Claude off, Shift-Option-Space still reaches the frontmost app.
- [ ] Switch apps during transcription. Nothing is sent. Click into another field
  in the same app during the countdown: "Pasted, not sent".
- [ ] Keep the shortcut's Option held for a moment after the paste. Claude still
  receives a plain Return.
- [ ] The countdown shows "Sending…" with a draining bar, then sends. Press the
  shortcut again during it: nothing is sent, the second dictation is pasted after
  the first with a space and one Return sends both. Let the second hear nothing:
  the failure says the first was pasted but not sent. Press Escape, or click
  Don't send, during a countdown: nothing is sent and Escape doesn't reach
  Claude Code. At 120 ms no card appears.
- [ ] Cancel a dictation in a non-Claude app and Undo it: no "Sending…" card.
- [ ] Sleep the Mac during the countdown: nothing is sent on wake.
- [ ] Find the shortest wait that sends a long paste in full in each app, and
  record it here.

## Send keys check

Per-app send keys post a recorded keystroke after pasting. Builds and tests cover
the event sequence but not real delivery, so these need a live run.

- [ ] Add an app under Settings > Output > Send keys. Its row shows Return, and Wait before
  sending appears even with Send to Claude off.
- [ ] Record each kind of key and check the row's label and the capsule glyph:
  a bare Return (↵), ⌘Return, Tab and an F-key (keyboard glyph, with the tooltip
  naming the key). Press a modifier on its own: it beeps and nothing is recorded.
  Press Esc: recording stops with the previous key kept.
- [ ] With only a throwaway app focused, press ⌘Q, ⌘W, Delete, Forward Delete and
  the dictation shortcut while recording. Each beeps, leaves recording on, keeps the
  previous key and says why in the row, and nothing quits or closes.
- [ ] Start recording in one row, then click another row's key or a shortcut under
  Settings > Dictation > Shortcuts: the first stops and only the second captures.
- [ ] Settings > Output > Send keys > Add App… doesn't list Terminal or iTerm2 while they are
  open. Send to Claude still sends to Claude Code in them.
- [ ] Add a rule's key as a dictation trigger in the Shortcuts dialog: the row says
  it clashes, and a dictation into that app is pasted, not sent.
- [ ] Dictate into that app. The text is pasted and the recorded key arrives, with
  no stray modifier: a bare Return must not land as ⇧Return or ⌥Return, including
  when the shortcut's Option is still held after the paste.
- [ ] Turn the rule's switch off and dictate again: pasted, not sent. Turn it back
  on without re-recording: the key is still there.
- [ ] Remove the rule during the countdown: nothing is sent.
- [ ] Add a rule for an Electron app, quit and reopen it, then dictate into it
  first. The text is pasted and sent, not copied.
- [ ] Add a rule for an app that also matches Send to Claude (VS Code) with a
  different key. The rule's key is used, and it fires outside the Claude Code
  panel too, as the footer warns. Remove it and the built-in detection is back.
- [ ] Hold Shift as you dictate into a rule's app: pasted, not sent.
- [ ] Uninstall or rename a rule's app: the row shows the bundle identifier and
  says it isn't installed, and nothing is sent there.

## Combined 0.1.6 checks, 2026-10-20

After combining the Codex subscription changes with the dictation and Ask fixes,
`swift build` and `swift test` passed. Swift Testing reported 296 tests passed;
the opt-in Chrome paste and live notes-provider tests were skipped. The Codex
cancellation test stub names `CodexEndpointStub.probe` explicitly because using
`Self.probe` triggered a region-based isolation checker error with this compiler.
`pnpm --filter web build` and `pnpm --filter web test` also passed, including the
rendered changelog. No microphone, browser paste, or live-provider checks were
repeated in this run.

## Codex subscription transcription check, 2026-10-18

Apple Silicon, macOS 27.2, debug builds. `swift build`,
`swift test --build-system native --no-parallel` with all 291 tests, and
`./scripts/build-app.sh` passed. The native-provider tests cover file-backed
sign-in, request fields, redacted failures, cancellation, independent sessions,
ordered chunks and refusal to upload during preparation or warm-up.

- `BetterWisprCLI --transcribe-file` with `--model codex` returned text for
  synthetic English and Ukrainian WAV files and a 130-second English file.
  The process search path excluded helper directories. The sign-in file's hash
  stayed unchanged and the isolated temporary directory was empty afterwards.
- An isolated app profile selected **Codex · Subscription**, showed **Audio
  sent to ChatGPT** on Home, and completed the 130-second synthetic file through
  **Transcribe**, with the resulting text visible in the app. The signed bundle
  contained the upstream MIT notice.
- These checks establish integration, not recognition quality. The Ukrainian
  fixture said Friday at 10:30; the returned text omitted the weekday and said
  15:30. Cancellation was exercised with deterministic network stubs, not a
  live request. Physical microphone dictation, automatic paste, Intel and
  macOS 14 were not exercised for this provider.

## Regression audit, 2026-10-18, version 0.1.6

Base commit `07c55da`, with the uncommitted fixes described below, on Mac16,8
with 48 GB and macOS 27.0.1. This is a regression pass, not completion of every
manual checklist below.

### Findings and fixes

- Two dictations within the clipboard-restoration interval could overwrite a
  new user copy with the clipboard from before the first dictation. The new
  regression test failed with the old behavior. A pending snapshot is now reused
  only while the clipboard still contains that dictation's write. Tests also
  cover an empty clipboard and preservation of rich-text representations.
- An answer to Ask across meetings could finish after a cited meeting was
  deleted and save its references again. A new test reproduced this both in
  memory and after reloading. Such late answers are now discarded.
- Automatic paste checked the destination application's process, so moving to
  another field or tab in the same browser could still pass the check. Dictation
  now keeps the initial Accessibility element through transcription and Undo.
  When that element no longer has focus, output uses the existing Copy/manual
  paste card. Unit tests cover matching, changed and missing focus. Apps that
  expose no initial focused element retain the application-level safeguard.

### Checks performed

- `swift build`, `swift test` (282 tests), `python3 Tests/evaluate_check.py`
  and `python3 Tests/release_check.py` passed. The release checks use stub tools;
  no release or notarization was submitted.
- `./scripts/build-app.sh`, strict deep signature verification, and
  `python3 scripts/mcp-smoke.py` passed. The MCP exchange uses a temporary home
  and synthetic meetings, including sharing disabled and enabled.
- Website type checking, production build and `pnpm --filter web test` passed:
  13 prerendered pages, metadata, links, download controls and other site checks.
- With `sandbox-exec` denying all networking, the already-installed Parakeet
  Ultra transcribed an eight-second `say` recording, returned no words for
  three seconds of digital silence, and completed the live-preview/file and
  media-transcription paths. The media transcript retained its duration and
  timestamp and SpeakerKit labelled its single synthetic voice. These are
  smoke checks, not recognition or speaker-accuracy benchmarks.
- The installed built-in Qwen model generated notes from a synthetic JSONL
  transcript while networking was denied, and the CLI exited successfully.
  The overview mentioned Alex sending a checklist, but no action-item section
  was generated. This confirms the execution path, not summary completeness.
- A temporary probe compiled the real `FocusedAppIntegration` implementation
  and delivered synthetic text to TextEdit, Chrome's YouTube search field and
  a local HTML textarea. YouTube's query and suggestions updated. This exercised
  delivery directly, not microphone capture through the global shortcut.

### Still requires a controlled manual run

The reported intermittent YouTube failure is **not confirmed fixed**. Later
rich-text comparisons were inconclusive because browser focus/tabs changed
during the session. Alternative event streams and native menu actions were
investigated, but none of those dispatch changes is retained.

- [ ] Reproduce YouTube dictation with the user's browser, shortcut and input
  device. Check whether the result enters History and whether manual paste
  succeeds when automatic insertion fails.
- [ ] Repeat complete dictations in browser search, a textarea, a rich-text
  editor, TextEdit and an Electron editor. Confirm insertion and clipboard
  restoration, not just the returned delivery status.
- [ ] Move to another tab or field in the same browser during recognition.
  The new field stays untouched and the manual-paste card contains the text.
  Repeat after cancellation and Undo, and without changing focus.
- [ ] Permission prompts/revocation, Bluetooth device changes, actual shortcuts,
  Music/Spotify control, Calendar accounts and real multi-person calls remain
  OS/hardware checks. The existing automated coverage for those flows passed;
  that does not establish their behavior on real devices or on macOS 14/Intel.

The rebuilt debug bundle is stamped 0.1.6. Building does not replace the app in
Applications or restart an already-running instance.

### Chrome follow-up

The user confirmed Chrome, a saved History entry, and successful manual Command-V
after the failure. In the running app, automatic paste was on, Copy to clipboard
was off, and Accessibility showed Allowed.

`LivePasteTests.swift` adds an opt-in test of `AppModel.transcribe`, using a
temporary workspace, a `say` recording, the already-installed Parakeet Ultra,
Light cleanup, History persistence and actual delivery into Chrome's YouTube
search. It does not capture the microphone, register a shortcut, download a model
or change the user's saved settings. It checks the search field's actual value
and caret/selection, rather than trusting the returned delivery status.

Run only with a disposable Chrome window showing YouTube and its empty search
field focused:

```sh
BETTERWISPR_LIVE_PASTE=1 swift test --filter chromeYouTubeReceives
```

The first run with a cold model checked the field after only 200 ms and failed
to observe insertion. Warm runs passed both with Copy to clipboard on and off.
The test was corrected to poll for up to three seconds and to remain alive until
deferred clipboard restoration runs. That corrected test passed with Copy to
clipboard off, including insertion beside existing synthetic query text. Runs
that found T3 Code in front instead of Chrome stopped at their preconditions
without transcribing or sending text; those are not paste-regression failures.

The ordinary suite passes with this live test disabled by default. The original
intermittent Chrome failure still has no verified root cause or additional
dispatch fix. A writable SelectedText attribute and native menu actions were
also tried in temporary probes, but returned success without reliably inserting
text, so neither approach is used by the app.

The user subsequently reported that the YouTube issue appears fixed. This is
consistent with the passing live checks, but does not establish the cause of
the original intermittent failure. No further focus-changing test was run
after that report.

## Built-in notes model check, 2026-10-15, version 0.1.6

Apple M4 Pro with 48 GB, macOS 27.0.1, debug builds. `swift build`, all 242
tests in `swift test` and `./scripts/build-app.sh` passed. The new tests use
fake weights and small files, so none needs the download. They cover settings
round trips, the install marker, prompt injection through control tokens,
prompts and replies that overflow the window, timeouts, lane pauses, idle
unload, a request that arrives while the weights close, shutdown during a load
and shutdown waiting for an unload to finish.

Memory figures below come from `/usr/bin/time -l`. Resident size counts the
1.28 GB weights file, which is mapped rather than copied; the peak footprint is
the process's own memory.

- `BetterWisprCLI --download-builtin-model` downloaded 1,280,835,840 bytes in
  116.55 s and passed the size, SHA-256 and load checks, exit 0. Its peak
  footprint was 1,346,930,488 bytes because every 8 MB hash read stayed alive
  until the loop ended. Reading each chunk in its own autorelease pool cut a
  standalone hash of the file from 1,286 MB to 11 MB. Rerunning the checks on
  the downloaded file then took 2.29 s, with 1,495,678,976 bytes resident and a
  268,339,216-byte footprint.
- `--meeting` with `--notes-model builtin` on the JSONL transcript of a scripted
  four-person launch meeting exited 0 in 10.00 s, with 1,522,106,368 bytes
  resident and a 293,799,928-byte footprint. After rebasing onto main it took
  52.74 s, of which 42.35 s was Parakeet preparation (0.24 s in the earlier
  runs). A CLI built from main at `aa1f9c2` also took 22 s and 23 s to prepare,
  so the slowdown is not from this change. The run had
  1,551,171,584 bytes resident and a 275,974,208-byte footprint. The notes
  repeated items and gave Priya's slides to Marco.
- `--bench` with `--cleanup medium --notes-model builtin` on two `say` clips
  exited 0. The edits took 2.37 s, including loading the weights, and 1.63 s,
  with 1,602,142,208 bytes resident and a 292,407,360-byte footprint. The first
  clip's edit changed "Friday" to "Thursday" but kept "Actually, no, by
  Thursday."
- A temporary probe, since removed, used the same engine code. Loading took
  0.24 s, and a 31,500-character prompt prefilled in 3.82 and 3.81 s.
  Cancelling 150, 400, 700 and 1,000 ms into that prefill stopped it after 0.19,
  0.28, 0.30 and 0.32 s, about one 256-token batch. A Medium-lane request sent
  during the prefill finished in 0.58 s, with 1,586,462,720 bytes resident and
  a 364,742,696-byte footprint. With `shutdown()` removed, the CLI exited 134
  at `GGML_ASSERT([rsets->data count] == 0)` in `ggml-metal-device.m`; every
  run above calls it and exited 0.
- The app bundle passed `codesign --verify --deep --strict`, carries
  `Contents/Frameworks/llama.framework` and links
  `@rpath/llama.framework/Versions/Current/llama` with the
  `@executable_path/../Frameworks` run path. Launched with a separate home
  folder (`CFFIXED_USER_HOME`) so the installed BetterWispr kept running, it
  loaded the embedded framework in two launches. Each quit through
  `NSRunningApplication.terminate()`, after 94 s and 129 s, exited 0 and left
  no crash report.

The Download, Cancel, Remove and Test buttons, Medium dictation, meeting notes
and Ask in the app, quitting during a load, offline loading in the app, macOS
14, an Intel Mac, a Mac with 8 GB and a notarized build have not been exercised.

- [ ] In Models, download the built-in model. Progress moves, and Cancel leaves
  no `Models/models/unsloth/Qwen3.5-2B-GGUF` folder and no Remove button.
  Download again; it finishes, becomes the notes provider and Test notes model
  returns a summary.
- [ ] Choose Medium with Use screen context, dictate an English sentence with a
  self-correction into a text field and check the edit is pasted. Repeat with a
  long selected text.
- [ ] Record a real meeting with the built-in model selected. Notes are written,
  and Activity Monitor shows BetterWispr's memory falling back after five idle
  minutes.
- [ ] Ask a question about a saved meeting with Ask set to the built-in model.
- [ ] Start a Medium dictation and quit from the menu bar within a second, while
  the weights load. BetterWispr quits and leaves no crash report.
- [ ] Quit, turn off networking, relaunch and run a Medium dictation and meeting
  notes. Both work without network access.
- [ ] Remove the model while it is selected. Notes, Medium and Ask say it isn't
  downloaded and never use another model.
- [ ] Repeat the download, Test and a meeting on macOS 14 and on an Intel Mac.

## File and link transcription check, 2026-10-15

Apple M4 Pro, macOS 27.0.1, Parakeet Ultra, English. Speaker detection was not
installed for the checks below until the last one. The CLI checks used a
release build of `BetterWisprCLI --media`, which runs the same `MediaAudio`,
`MediaTranscriber` and `YTDLP` code as the Transcribe page.
[Accuracy](accuracy.md) has the numbers.

- `--media` on the 20-minute TED talk as m4a, mp3 and an mp4 with H.264 video,
  and on two more TED videos as m4a. Every run exited 0 and was scored against
  the captions. Rerunning the TED m4a gave the same text and timings.
- `--download-yt-dlp` installed yt-dlp 2026.08.19 into
  `Application Support/BetterWispr/Tools` after the checksum matched.
- `--media` on an 81-second YouTube link downloaded and transcribed it in 6.3
  seconds. `javascript:alert(1)` and `not a link` were refused before any
  download. A link that returns 404 and a YouTube video that doesn't exist
  failed with yt-dlp's last error line. No `betterwispr-media-` folder or file
  was left in the temporary directory after any of these runs.
- Stopping `--media` with SIGTERM while it transcribed left one
  `betterwispr-media-*.caf` chunk. Launching the debug app bundle with
  `CFFIXED_USER_HOME` pointed at an empty folder removed it.
- `swift test` covers the cut rule, chunk coverage of a file with silent gaps,
  unreadable files, cleanup and deletion of every chunk, cancellation and a
  failed chunk leaving no audio, the link rule, the checksum check, yt-dlp's
  arguments, progress and error lines, its private folder after success, error
  and cancel, and the app's job saving, cancelling and connection lock.
- After rebasing onto main with the SpeakerKit speaker detection from #34, its
  models installed, `--media` ran on the TED m4a and the interview. Both
  exited 0 and ended with Finding speakers. [Accuracy](accuracy.md) has the
  labels.
- `swift build`, `swift test` and `./scripts/build-app.sh` passed. The
  Transcribe page was rendered offscreen with two saved transcripts, a running
  job and an open transcript, and the renders were checked by eye.

Not exercised in the app: the sidebar entry, dropping or choosing a file,
pasting a link, the Install and Update buttons, Cancel, the model menu, an API
connection, Copy all, Export, Delete, Speaker detection labels, and quitting
during a job. The dashboard did not open during the launch check. AIFF, CAF,
FLAC, MOV and M4V files were not tried, and a WAV file was tried only in
`swift test`. Pressing Control-C on a running `--media` was not tried.

- [ ] Open Transcribe from the sidebar. Drop an m4a and a mov onto the drop
  area, and choose a WAV with Choose File. Each shows Reading audio, then
  Transcribing with a percentage, and is listed under Today when done.
- [ ] Remove `Application Support/BetterWispr/Tools/yt-dlp` and have no
  Homebrew copy. The page shows Install yt-dlp and Transcribe stays off for a
  pasted link. Nothing downloads until Install yt-dlp is clicked. After it
  installs, Transcribe a YouTube link.
- [ ] Click Update with yt-dlp installed. The version only changes when a newer
  release exists.
- [ ] Press Cancel while a link downloads and again while a file transcribes.
  Nothing is saved, and no `betterwispr-media-` folder or `.caf` file stays in
  the temporary directory.
- [ ] Pick another installed model in the menu and transcribe. With a
  dictation model that is not installed and nothing picked, drop a file. The
  app opens Models and downloads nothing.
- [ ] Pick an API connection in the menu and transcribe a short file. Models
  disables connection edits while the job runs.
- [ ] Open a transcript. Copy all puts timestamped lines on the clipboard.
  Export as Plain Text and as Markdown writes both files. Delete asks first,
  then removes the transcript.
- [ ] With Speaker detection installed, transcribe a two-person interview. The
  lines show Speaker 1 and Speaker 2, and never Them.
- [ ] Quit BetterWispr while a link downloads and again while a file
  transcribes. No yt-dlp process keeps running after the quit, and after a
  relaunch no chunk audio is left.

## Live speaker labels and My voice check, 2026-11-13, version 0.1.6

Apple M4 Pro, macOS 27.2.1, debug builds. `swift build` and
`./scripts/build-app.sh` passed. `swift test` ran 547 tests. The 33 speaker,
voice and localization tests passed. In each full run 4 to 5 timing tests
outside this change failed, in `CapsuleTests`, `LiveTranscriptionTests`,
`SpeechTests`, `YTDLPTests` and `AskThreadTests`. A full run of `main` on the
same Mac failed 6 tests from the same files, and the failing tests passed when
run on their own. The new tests cover these behaviors:

- A microphone voice within the cutoff of the My voice profile stays Me when
  another voice talks more, and the longest voice stays Me without a profile
  or when no voice is within the cutoff.
- Provisional speakers keep their numbers when a later listen names the
  voices differently, and a new voice takes the lowest number no line carries.
- The pass after the meeting keeps the numbers shown during the call.
- `Meeting.number` changes only the lines it names.
- `VoiceStore` keeps the My voice profile beside remembered voices when a
  meeting's voices are replaced, and `forget()` deletes it with them.

`python3 Tests/live_speakers_check.py` builds a conversation from macOS `say`
voices, plays it through the meeting chunker with
`BetterWisprCLI --live-speakers`, and scores the share of chunk time whose
label is the voice that spoke most of the chunk, under the best one-to-one
match of labels to voices. Speaker detection has to be installed. Every number
below is synthetic: clean text-to-speech with 0.8 seconds between turns, no
overlap, noise or call compression. No real call was measured.

Short conversations, 18 turns, 113 to 123 seconds, 16 chunks, five-minute
window:

| Voices | First shown | Call end | After meeting | Labels at call end |
| --- | --- | --- | --- | --- |
| Daniel, Karen, Samantha | 78% | 92% | 92% | 3 |
| Daniel, Karen | 80% | 100% | 100% | 2 |
| Fred, Moira | 77% | 100% | 100% | 2 |
| Daniel, Fred, Rishi | 48% | 97% | 97% | 3 |
| Moira, Tessa, Samantha | 77% | 92% | 92% | 4 |
| Daniel, Fred, Rishi, Moira | 75% | 92% | 92% | 5 |
| Daniel | 76% | 96% | 96% | 2 |

Each listen took a median of 0.41 to 0.49 seconds and at most 0.58 seconds.
The first listen of a call also loads the models and took up to 5.8 seconds.

Long conversations, 90 turns, 80 chunks, 10 holding more than one voice:

| Voices | Length | Window | First shown | Call end | After meeting | Labels at call end | Median listen |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Daniel, Fred, Rishi | 615 s | 300 s | 65% | 94% | 99% | 3 | 0.87 s |
| Daniel, Karen, Samantha | 568 s | 120 s | 73% | 71% | 68% | 4 | 0.50 s |
| Daniel, Karen, Samantha | 568 s | 300 s | 54% | 63% | 68% | 4 | 0.85 s |
| Daniel, Karen, Samantha | 568 s | 3600 s | 59% | 68% | 68% | 2 | 0.91 s |

On the Daniel, Karen, Samantha conversation the pass after the meeting found 2
voices for 3, so the 68% ceiling comes from the models and not from the
window. The app uses the five-minute window. The two-minute window scored
higher on this one conversation and was not compared on any other, so the
default was not changed. The longest listen after the first took 0.96 seconds
with the five-minute window and 1.71 seconds with the whole call.

`python3 Tests/live_speakers_check.py --me VOICE` records a separate 30-second
`say` sample of one of three voices as the My voice profile, then scores the
share of microphone chunk time rightly marked Me or not:

| My voice | Others | Right |
| --- | --- | --- |
| Karen | Daniel, Samantha | 92% |
| Rishi | Daniel, Fred | 97% |
| Moira | Tessa, Samantha | 100% |
| Samantha | Daniel, Karen | 92% |
| Fred | Daniel, Rishi | 97% |
| Tessa | Moira, Samantha | 95% |

With a 9-second sample the profile was 1.2 to 1.36 from the same voice in the
meeting, past the 0.6 cutoff, and the longest-voice rule decided: Karen 39%,
Rishi 32%, Moira 0%. A recording with less than about 20 seconds of speech
gave a profile 1.0 to 1.4 from the same voice in a longer recording, and 22
seconds or more gave 0.25 to 0.37. Padding a short sample with silence did not
help. That is why the sample is 30 seconds and one with less than 20 seconds
of the main voice is refused. A `say` voice is identical in every recording,
so these figures are an upper bound for real voices.

Not exercised: a real call, real voices, the labels appearing in the
transcript while a meeting records, Record My Voice and the microphone
sample, the Models settings row, the French strings on screen, and CPU use or
transcription delay with live labels running beside the speech model.

- [ ] With Speaker detection installed, record a call with two or more people
  on the other side. Their lines show Speaker 1, Speaker 2 a moment after each
  line appears, your lines stay Me, and the live transcript keeps up. When the
  meeting ends, Finding speakers runs and the numbers stay with the same
  people.
- [ ] Without Speaker detection, a call's lines stay Them and nothing
  downloads.
- [ ] In Models > Meeting speakers, click Record My Voice and talk for 30
  seconds. The row shows Recording, then Record Again and Remove, and
  `Voices.json` has mode 0600 and a `me` entry. Stay silent for a second
  sample: the row says not enough of your voice was heard and the earlier
  profile is kept. Remove deletes the entry, and Forget Voices deletes the
  file.
- [ ] With a My voice profile and Tell apart people in the room on, hold a
  meeting where a person beside the Mac talks more than you. Your lines stay
  Me and theirs get a speaker number.

## Meeting speakers check, 2026-10-15, version 0.1.6

Apple M4 Pro, macOS 27.0.1, debug builds. `swift build`, all 291 tests in
`swift test` and `./scripts/build-app.sh` passed. The new tests cover these
behaviors:

- With room voices, the voice heard longest on the microphone outside echoes
  stays Me, and every other voice on either side gets a number and its
  embedding.
- Moving a Me line to a speaker, merging a room voice, and
  `Meeting.unusedAttendees`.
- A remembered voice is recognised at a distance of 0.591 and not at 0.610.
  Each name goes to the nearest voice only. An embedding of another size, or of
  length zero, never matches.
- A remembered voice is only suggested, and taking the suggestion stores
  nothing new. After detection through `MeetingModel`, the suggestion is
  offered and no name is written to the meeting in memory or on disk.
- Typing a name into a suggested speaker's field and erasing it, with a save
  in between, keeps the profile. Committing a different name deletes the
  profile behind the suggestion and stops suggesting it, and saving the meeting
  the profile came from doesn't store it again.
- After a merge through `MeetingModel.merge`, only the voice that kept the
  lines is stored, a reused number stores nothing, and a named speaker without
  lines is not stored. Deleting a meeting deletes its profiles and
  keeps other meetings' profiles.
- `VoiceStore` replaces one meeting's voices, sets an existing 0755 folder to
  0700, writes mode 0600, leaves an unreadable file unchanged, rejects version
  2, and `forget()` deletes the file.

The recognition and store tests failed when the code was broken on purpose
with a cutoff of 0.62 or 0.58, with `replaceVoices` ignoring a load error, and
with a voice that kept its recognised name being stored. The new tests also
failed when the code was broken on purpose in each of these ways: storing a
named speaker without lines, keeping a merged speaker's embedding, keeping a
rejected profile in the store, suggesting a rejected profile again, skipping
the cleanup on delete, and leaving the folder's mode unchanged. They also
failed when detection wrote a suggestion into the speaker names, when `merge`
kept the merged speaker's embedding, when every save rejected suggestions
again, and when a rejected voice stayed in the meeting it came from. The name
field's Return and focus handling, the invitee pick and the delete
confirmation were not run in the app. No real meeting, real
voice, onboarding screen or Models setting was exercised. How well room voices
are separated, and how often a remembered voice gets the right name, have not
been measured. Measuring either needs recorded meetings with known speakers:
`fetch_bench_corpus.py --meetings` and `scripts/evaluate_meetings.py` cover
call audio, and an in-room corpus with far-field microphones would have to be
added.

- [ ] Run setup on a fresh user. The model step lists Parakeet Ultra, and Apple
  on-device only when it supports the language on this Mac. Speaker detection
  shows below the speech models and nothing downloads until Download is clicked.
  Clicking it during the speech model download shows "Downloads when the speech
  model is ready" and it starts after that download. Its Cancel takes it off the
  queue, and cancelling the speech model download drops it too.
- [ ] With Apple selected and a language it does not support, the model step says
  so without changing `selectedModelID`, and Continue stays off. Back then Skip
  still leaves setup. Download or Use moves to the new model and turns Continue on.
- [ ] With the same setup, Models shows Apple as "Selected · Unavailable" with no
  active checkmark and its Use button off, and picking another model works.
- [ ] With Use Calendar on, record during an event with invitees. The button
  beside a speaker's name field lists the invitees, and picking one fills the
  name and removes it from the other speakers' lists.
- [ ] Turn on Tell apart people in the room. Hold a meeting with a second
  person beside the Mac and a call on headphones. Your lines stay Me, the
  person in the room gets a speaker number, and the call's people get others.
  Repeat with the call on the Mac's speakers.
- [ ] Turn on Remember named voices. Name a speaker in a meeting recorded since
  BetterWispr opened, and check that `Voices.json` appears with mode 0600. In
  the next meeting with the same person, their speaker's name menu starts with
  "Sounds like" and the name, and the name field stays empty until you pick it.
  Type a different name, erase it, click elsewhere, and check the profile is
  still in the file. Name that speaker someone else, press Return, and check
  the old profile leaves the file. Delete the meeting, check the confirmation
  says it forgets the voices named in it, and check its profiles leave the
  file. With Remember named voices off, the confirmation doesn't mention
  voices.
- [ ] Forget Voices asks first, then deletes `Voices.json`. Replace the file
  with text that isn't JSON. The next meeting shows an error naming the file
  and leaves it as it was, and Forget Voices still deletes it.
- [ ] Turn off Wi-Fi and repeat the remembered voice check. Suggestions
  appear without network access.

## Speaker detection check, 2026-10-14, version 0.1.6

Apple M4 Pro, macOS 27.0.1, debug builds. `swift build`, all 180 tests in
`swift test` and `./scripts/build-app.sh` passed. Tests cover the install check
(the marker and every pinned model folder must exist) and a cancelled wait
returning within 5 seconds while the work behind it keeps running.
`swift run BetterWisprCLI --download-speaker-detection` installed 15,468,430
bytes of models into
`~/Library/Application Support/BetterWispr/Models/models/argmaxinc/speakerkit-coreml`
and its verification load passed. A stand-in 0.1.5 folder at
`~/Library/Application Support/FluidAudio/Models/speaker-diarization` holding
the BetterWispr install marker was removed after the install, and the Parakeet
folder beside it was left alone. `--model parakeet-110m --meeting` ran on
16 kHz WAV files made with `say`, alternating Samantha and Daniel. With 0.5 s
pauses the four lines were labelled 1, 2, 1, 2. With no pauses, the 20-second
chunks were cut at 10.3, 21.1 and 30.8 s, within 0.15 s of the real voice
changes, into five lines labelled 1, 2, 2, 1, 2, which matches who spoke. These
are synthetic voices, not people on a call. macOS 14, an Intel Mac, a real
call, Skip and quitting during detection in the app, and the Models download
button have not been exercised.

- [ ] On macOS 14.2 or later, install Speaker detection in Models. Hold a call
  with at least two remote people, stop the meeting and check that "Telling the
  speakers on the call apart" appears, then Speaker 1, Speaker 2 labels and name
  fields. Type a name and check the transcript, Copy transcript and regenerated
  notes.
- [ ] Press Skip during detection. The notes start at once and the meeting keeps
  Them.
- [ ] Quit during detection, relaunch and check no `betterwispr-meeting-voices-`
  file is left in the temporary folder.
- [ ] With 0.1.5's Speaker detection installed, update to 0.1.6. Models shows
  Speaker detection as not downloaded. Download it and check that
  `~/Library/Application Support/FluidAudio/Models/speaker-diarization` is gone.
- [ ] Turn off Wi-Fi after installing and run a meeting. Speakers are labelled
  without network access.

## Accuracy and meetings check, 2026-10-12, version 0.1.5

Apple M5, macOS 27.0.1, release builds of `BetterWisprCLI`. Every check below
ran through the CLI, which reuses the app's providers, cleanup, meeting chunker,
Speaker detection and notes writer. [Accuracy](accuracy.md) has the numbers.

- `--bench` on 597 held-out EdAcc segments with Parakeet v3 and Ultra, Light
  cleanup, with and without vocabulary, before and after the phrase booster and
  cleanup changes.
- `--meeting` on four 10-minute AMI meetings and six EdAcc calls with v3 and
  Ultra, scored by `scripts/evaluate_meetings.py`. It replaces
  `--find-speakers` from the check below. Rebuilding the corpus with
  `fetch_bench_corpus.py --meetings` gave the same AMI speaker turns and the
  same number of samples, with a few samples differing by 1 in 16 bits. The
  scored EdAcc calls came from an earlier fetcher, and the rebuilt ones scored
  within 0.3 points of them.
- `--meeting SEGMENTS.jsonl --notes` with Apple Intelligence on seven meetings,
  three runs each, before and after the notes changes. The filler filter was
  checked against every decision and action item from those runs and 21 more.
- Light cleanup re-run on the raw text of 290 dictations saved on this Mac.
- `swift build`, `swift test`, `python3 Tests/evaluate_check.py`,
  `python3 Tests/release_check.py` and `./scripts/build-app.sh` passed on a
  copy of exactly the committed files, 111 tests in `swift test`.

Not exercised in the app: the global shortcut, microphone capture and paste
with the changed cleanup and booster, a live meeting with call audio, Speaker
detection and notes after a real call, and the Home "Try Parakeet Ultra" detail
and Recommended badge.

- [ ] With Parakeet v3 selected, Home shows "Try Parakeet Ultra" and Models
  marks Ultra Recommended. Nothing downloads until Download is clicked.
- [ ] Add "Claude" to Vocabulary and dictate "it runs in the cloud". "cloud"
  stays.
- [ ] Dictate "Let's meet at 5, no, at 6 pm" with Light cleanup. Expect "Let's
  meet at 6 pm".

## Dock visibility check, 2026-10-11

On arm64 macOS 26.6.1, `swift build`, all 110 tests in `swift test`, and
`./scripts/build-app.sh` passed. Settings tests cover the visible-Dock default
for older workspaces and persistence of the hidden preference. A live launch of
`.build/out/Products/Debug/BetterWispr.app` with `showInDock: false` finished
launching and reported `.accessory` activation policy through
`NSRunningApplication`. The rebuilt app was left running with that preference
off. The visible preference also produced `.regular` during an earlier launch
probe. A probe attempting another Carbon hotkey registration was inconclusive;
it does not establish whether the app receives Option–Space events.

Not exercised: changing the toggle through the UI, reopening from the menu bar,
dictation/paste with the dashboard closed, login-item launch, or macOS 14.
UI automation was not enabled for this session.

## Speaker detection check, 2026-10-11, version 0.1.5

macOS 27.0.1. `swift run BetterWisprCLI --download-speaker-detection` installed
21 MB into `~/Library/Application Support/FluidAudio/Models/speaker-diarization`
and its verification load passed. `--find-speakers`, since replaced by
`--meeting`, ran the app's
`SpeakerRecording` path on two 35.5 second WAV files made with `say`, cut into
5-second pieces. Lines were Samantha (0 to 9.8 s), Daniel (to 21.6 s), Samantha
(to 26.6 s) and a third voice. With Rishi as the third voice the pieces were
labelled 1, 1, 2, 2, 1, 3, 3, 3, as expected. With Karen as the third voice,
Karen was merged into Samantha (1, 1, 2, 2, 1, 1, 1, 1): two similar synthetic
female voices became one speaker. Each run took about 3 seconds and left no
temporary files. These are synthetic voices, not people on a call. A real call,
Skip, quitting during detection, renaming in the app and macOS 14 hiding the
download have not been exercised. The remaining steps moved to the 0.1.6 check
above.

## Speaker correction check, 2026-10-14, version 0.1.6

`swift test` covers `Meeting.assign`, `Meeting.mergeParticipant`,
`Meeting.nextParticipant`, the labels and summary fingerprint after a change, and
loading settings saved before `dismissedSpeakerDetectionOffer`. The menus and the
download card have not been exercised in the app, and no download was run.

- [ ] Open a finished meeting with Them lines and no speaker detection. Click a
  Them line's speaker name, choose New speaker, and check it reads Speaker 1 and a
  name field appears. Right-click the line's bubble and check the same menu opens
  rather than only the text menu.
- [ ] Move a Them line to another speaker and back to Them, and a Me line to a
  speaker and back to Me. Right-clicking a line's selected text still offers
  Copy.
- [ ] With two or more speakers, use Merge into on one. Its lines take the other
  speaker's label, a typed name moves across when the target has none, and the
  summary shows as out of date.
- [ ] While a meeting records, transcribes or finds speakers, no speaker menu or
  Merge into menu shows.
- [ ] Without speaker detection, a finished meeting with Them lines
  shows the download card. Download shows progress, Cancel stops it, a failure
  shows Retry, and success hides the card. Don’t show again hides it in every
  meeting after relaunch. Nothing downloads until Download is clicked.
- [ ] With speaker detection installed, the card never shows.

## Live meeting capture recheck, 2026-10-10, version 0.1.4

Same Mac, model and kind of script as the check below, after the start, idle
flush and echo changes, on the MacBook Pro microphone and speakers. Each run
played five `say` lines 4 seconds apart, the first 1 second after Start Meeting
Notes was clicked.

- After a relaunch, the first line was fully transcribed and its entry appeared
  0.97 seconds after it ended, while the model was still loading when it played.
  The other entries took 0.7 to 1.1 seconds, except one at 2.5 to 2.75 seconds.
- After a rebuild, "Them" entries appeared 0.87, 1.72, 1.0, 0.96 and 0.92
  seconds after each line ended.
- In the first meeting after another rebuild, the first two entries were on
  time, then every later entry appeared together 55 to 57 seconds after the
  start, about 10 seconds after Stop. This was seen once and did not happen in
  the run after the next rebuild. The cause was not found; contention with the
  launch warm-up compiling the same models is a guess.
- The echo filter, run on copies of the three saved meetings, hid 11 of 13 "Me"
  echoes completely. The other two kept words the model invented from the echo,
  "it's a good idea." and "in the video.", which do not appear in the remote
  text. Before the run start fix, those two also kept a leading "The".
- A 10 second sample during a meeting with the notetaker window and the pill
  showing found the main thread idle 48% of the time and in window server
  commits in 17% of samples, against 15% and about 60% in the earlier check.
  Nothing in the meters changed between the two, and the difference is not
  explained.

Not exercised: AirPods in these runs (the user reported a working AirPods test),
a USB microphone, a real call and the user's own speech.

## Live meeting capture check, 2026-10-10, version 0.1.4

On an Apple M5 with macOS 26.6.2, a debug app bundle with Parakeet TDT v3 and
one vocabulary term was driven from the menu bar by a script. It played seven
`say` lines, alternating two output paths, and read the saved meeting file every
0.1 seconds to time each entry. Every line plays through the system output, so the
tap records all seven as "Them" and the microphone hears them from the speakers.
These runs check timing, chunking and echo removal, not the user's own speech.

- AirPods Pro as input and output: the microphone opened at 24 kHz and once
  switched to 48 kHz mid-meeting; the recorder restarted it and the meeting
  continued. The AirPods were not worn, so their microphone also heard the Mac
  speakers. Before the noise floor change, idle AirPods noise was 0.003 to
  0.005 RMS, above the 0.002 threshold, and the headset's exact-zero dropout
  slices made the old quietest-slice estimate zero, so every slice counted as
  speech. After it, "Me" chunks were 3 to 11 seconds, except one 20.02 second
  first chunk. The first remote line was cut short once as the microphone
  started; a Bluetooth profile switch is a guess, not measured.
- "Them" entries appeared 0.9 to 6.2 seconds after a line ended across three
  AirPods runs, 0.9 to 1.6 seconds in the last. A 6.2 second wait was seen once
  and is not explained.
- "Them" chunks were stamped 3.7 seconds early, because the tap delivers nothing
  until something plays and chunk times counted only delivered audio. One echo
  fragment, "Friday morning.", fell outside the 3 second overlap window and
  stayed under "Me". With chunks stamped by capture time, on the built-in
  microphone and speakers, "Them" chunks started when each line played. The echo
  filter hid five of seven "Me" echoes in the first meeting after launch and six
  of seven in the next. The rest kept misrecognized words that do not match the
  remote text: "the first time.", "you a little bit of a little bit" and
  "campaign budget today.".
- With the app already warm, "Them" entries appeared 0.9 to 1.0 seconds after a
  line ended. The first entry took 11.3 seconds in the first meeting after the
  app was rebuilt and 2.9 seconds after a plain relaunch. The command line tool
  spent 21.1 seconds loading the models the first time after a rebuild and
  0.24 seconds the next time, and recognized each 3 to 6 second chunk in 0.05 to
  0.07 seconds. The cause of the 2 seconds after a relaunch was not found.
- During a meeting with the notetaker window and the pill showing, a 10 second
  sample found the main thread idle 15% of the time and waiting on window server
  commits in about 60% of samples, from the animated level meters. Capping the
  waveform at 30 frames per second raised idle time to 23% in one run and was
  not kept.

Not exercised: a USB microphone, a real call, AirPods worn in the ears, the
user's own speech overlapping remote speech, and AirPods as input with the Mac
speakers as output.

## Meeting chunks and echo filter check, 2026-10-09, version 0.1.4

On an Apple M5 with macOS 26.6.2, a temporary test replayed a real 8.9 second
microphone recording (48 kHz mono, speech with short pauses) four times in a row
through `MeetingChunkWriter` in 20 ms buffers. Before the change it produced
chunks of 30.00 and 5.60 seconds, so the first words waited 30 seconds and a
sentence was cut at the boundary. After it, the chunks were 8.82, 8.90, 8.90 and
8.90 seconds, each ending at a pause, plus a 0.08 second chunk with no speech
that was discarded. The echo filter was run on a copy of a saved real meeting
with 41 segments: 11 "Me" segments were trimmed and two were hidden because
fewer than three of their words were left. In two of three trimmed segments
checked by hand, every removed word appeared in order in the overlapping "Them"
text. In the third, a "yes yes" that may have been the user's own reply was
removed with the remote question it sat between. In a release build
that took about 1 ms, and about 9 ms for a synthetic 410 segment meeting. The two
new tests fail on the previous code. A live meeting with AirPods or a USB
microphone, speaker playback picked up during a live call, and changing the output
device during a meeting have not been exercised.

## Email command, "sorry" repairs and Style apps check, 2026-10-09, version 0.1.4

On an Apple M5 with macOS 26.6.2, Parakeet TDT v3 transcribed eight
`say`-synthesized clips through `BetterWisprCLI`. They were then run through
Light cleanup, voice commands and the email composer in a test. "I live in
Mdabad, sorry, in Delhi." became "I live in Delhi." and "Let's meet at 5 sorry
at 6." became "Let's meet at 6.". "Thanks for coming, sorry for the wait."
stayed. Two clips came back as "Mdabadsari", which no text rule can split.
"Write an email to Sarah saying I will be on holiday tomorrow. Thanks. Best
regards, Cardic." became a "Hi Sarah," email with the sign-off on its own lines.
The model heard "Kartik" as "Cardic", which a Vocabulary entry would fix. The
new "sorry" rule changed none of the 190 saved dictations on this Mac. None of
those dictations had a tone applied, because every app they went to (T3 Code,
Chrome, Brave, VS Code, Finder and Slack) uses a context set to Formal.
`swift build`, `swift test` (94 tests), `Tests/evaluate_check.py` and
`scripts/build-app.sh` passed, and the app launched. Screen capture returned a
black image, so the Style page footer, the capsule, toast and page animations
and a live email dictation into Mail have not been seen or exercised.

## Parakeet v3 languages and booster check, 2026-10-09, version 0.1.4

On an Apple M5 with macOS 26.6.2, the release `BetterWisprCLI` ran Parakeet TDT
v3 over 355 read-speech clips in eight languages, once with each clip's language
and once on automatic. [The accuracy notes](accuracy.md#parakeet-tdt-v3-baseline-2026-10-09)
list the per-language results. Before the booster fix, a German clip on
automatic with `--vocabulary` turned "meine" into "Mike" and "Zauber" into
"Zowber". After it, the German output was unchanged and an English clip on
automatic was still boosted. `swift build`, `swift test` and
`Tests/evaluate_check.py` passed. The new language test fails when one listed
code is changed to one FluidAudio does not accept. The Settings language picker
was not opened in the running app, and live dictation in a non-English language
has not been exercised.

## Bluetooth playback check, 2026-10-09, version 0.1.3

The user reported that YouTube audio in their AirPods lost quality while
BetterWispr ran, but not while Wispr Flow ran. Their saved settings chose the
AirPods as the microphone with Keep microphone ready enabled, so the AirPods
input stayed open whenever the app ran. A Core Audio probe on the user's MacBook
Pro read the AirPods output nominal rate as 48000 Hz idle, 24000 Hz while the
AirPods microphone was captured, and 48000 Hz while the built-in microphone was
captured. Keep microphone ready was removed, superseding the standby notes
below, and while the lid is open Automatic now uses the built-in microphone
instead of a Bluetooth default input. With AirPods as the macOS default input and
output, a temporary test ran the shared `MicrophoneInput` path for 2 seconds
per case. Automatic resolved to MacBook Pro Microphone, received 101,760 frames
and left the AirPods output at 48000 Hz. Choosing the AirPods received 49,912
frames and dropped the output to 24000 Hz. The test process had no microphone
permission (status not determined), so this measured device selection and
playback rate, not captured speech. `swift build` and `swift test` (89 tests)
passed, and the new selection test fails when the Bluetooth check is reverted.
Selection with the lid closed, and closing the lid during a recording, have not
been exercised on hardware.

## Microphone recovery check, 2026-10-08, version 0.1.3

Audio follow-up: the user reported that engine recovery alone still clipped
speech. Local diagnostics then measured 100 ms AVAudioEngine tap batches,
Bluetooth format changes from 48 to 24 kHz, and a hardware startup call blocking
the main thread for 2.56 seconds. The replacement input-only Audio Queue uses
20 ms buffers and starts off the main actor. It leaves a running queue alone
when the native rate changes. Live short dictations showed roughly 0.1–0.25 s
recognition time, while cold AirPods starts delivered about half a second of
zeros before nonzero input. These are individual diagnostic observations, not
latency or recognition benchmarks. A short recording passed the volume gate
but returned empty recognition, so lowering the gate alone would not solve it.

The user explicitly chose the new opt-in “Keep microphone ready” setting to
avoid repeated hardware wake-up. Its idle callback discards audio without any
file or speech-provider access. Existing settings default to disabled.
Automated coverage includes first-buffer/stop-boundary waiting, cancellation,
timeout, quiet speech across buffer sizes, digital-silence waveform recovery,
format conversion and the setting's backward-compatible decoding/round-trip.
`swift build`, `swift test` (87 tests), app packaging, strict signature checking
and both 0.1.3 bundle version fields passed. After enabling standby through the
native Settings switch with the user's permission, no recording file was open
while idle. The next AirPods dictation delivered a nonzero first buffer about
57 ms after startup began and returned nonempty recognition in about 96 ms.
The cold-start silent prelude was absent in that sample. The user subsequently
reported continued clipping, incorrect words and no-speech failures with
standby enabled, so that observation did not establish a fix. Physical
Bluetooth/USB hot-plug remains manual.
On 2026-10-09 the final build passed all 87 tests again and was relaunched;
the saved standby choice reopened the AirPods input queue automatically.

The 2026-10-09 follow-up found complete digital silence in some warm recordings
(including a 12.4-second session), despite fast queue startup. The same synthetic
spoken phrase converted to 24 and 48 kHz CAF transcribed correctly through the
installed Parakeet model at both rates. This rules out a simple rate-conversion
failure for those samples, not a live capture failure. Standby was opening a
different queue from each recording; capture now shares one queue per device.
`swift build` and all 88 tests passed, including delivery to overlapping
subscribers, independent detach and exclusion of audio preceding attachment.
App packaging, strict signature verification and both 0.1.3 version fields
passed. In the launched app, four consecutive AirPods dictations attached to
the original standby queue (two subscribers, no additional hardware starts),
captured nonzero speech and returned nonempty recognition. The user reported
that normal chat now felt like it was working well. This is positive dictation
feedback, not a scored accuracy test. A live meeting with this shared stream
and physical device switching remain unverified.

Capsule follow-up: `swift build`, `swift test` (84 tests; live provider tests
opt-in) and `./scripts/build-app.sh` passed. The rebuilt native app was launched;
its compact 132 × 36 hands-free pill and separate cancel/finish controls were
visually inspected. Clicking × stopped capture and displayed the cancellation
card with Undo and a progress line. Automated checks cover quick-tap conversion,
stale releases, single-use Undo, settings snapshots, dismissal/expiry audio
cleanup and old timers not replacing a newer phase. Live held-shortcut timing,
Undo transcription/paste into another app, sound quality and accessibility
display settings remain manual checks.

Further capsule refinement: the hands-free pill is now 108 × 28 points, with
18-point circles inside 24-point hit areas; the notetaker pill is 60 × 26.
Successful paste returns to idle without a completion card or announcement.
Four original, locally bundled soft-pluck cues replace macOS alert sounds.
`swift build`, `swift test` (87 tests), app packaging and strict code-signature
verification passed. A separate app-bundle probe resolved and decoded all four
sounds from its copied Resources folder. The rebuilt app's smaller hands-free
pill and cancellation were visually checked. Live notetaker sizing, listening
quality and successful-paste behavior remain manual checks.

The subsequent refinement widens the notetaker pill to 100 × 26 points and
replaces the synthesized cues with Kenney UI Audio clicks. Build, all 87 tests,
app packaging and strict signature verification passed again; the updated app
was relaunched while dictation and meeting capture were idle.

Final sound refinement removes the generated and Kenney packs, including their
download cache and the stale sound bundle in the packaged app. Only the local
Wispr Flow default cues remain. All four local WAVs match their source bytes
and decode with macOS `afinfo`; missing cues stay silent in the automated check.
`swift build`, all 87 tests, app packaging and strict signature verification
passed. Card expiry now uses an absolute monotonic deadline with zero tolerance
so the Undo countdown and audio cleanup finish together.

The supplied 23:43 crash report identifies a MainActor assertion in the Audio
Queue microphone callback. Its explicit `@Sendable` annotation is retained and
documented. After relaunching the rebuilt app, native microphone startup and
two completed dictations were observed while the user interacted; the reported
crash did not recur. This does not establish recognition accuracy or device
switching behavior. Listening quality remains a user check.

The duplicate-sound follow-up removes the post-insertion completion cue and
its local WAV. Hold and hands-free dictation retain the recording-stop cue;
notetaker has no feedback-sound calls. Build, all 87 tests, app packaging and
strict signature verification passed. The app was relaunched after confirming
both recording modes were idle. Live listening was not exercised in this pass.

- `swift build` and `swift test` passed (82 tests; live notes-provider tests
  remain opt-in). Synthetic checks cover dictation switches between 8, 16, 24,
  44.1 and 48 kHz, mono/stereo conversion, repeated switches, meeting chunk
  formats and offsets, and coalescing/cancelling engine notifications.
- `./scripts/build-app.sh` produced a signed debug bundle with both version
  fields set to `0.1.3`.
- The rebuilt native app started capture with AirPods Pro explicitly selected.
  Its temporary CAF grew beyond 1 MB; Escape returned to idle and removed it.
  The microphone picker was switched to the built-in mic and back during
  capture, with no displayed capture error, then the test was cancelled.
- A separate command-line probe lacked microphone permission and did not
  record. The native app used its existing permission. These checks establish
  capture and cancellation, not speech-recognition accuracy.
- Still pending: physical Bluetooth/USB connect and disconnect, Bluetooth
  profile renegotiation, live meeting microphone/system-audio continuity,
  denied permissions and testing on the minimum supported macOS version.

## Release check — 2026-10-08, version 0.1.0

Base commit: `490ae9787842548c49bd70ad93a200f53062add0`, plus the dashboard
Escape-cancellation fix. Apple M5 MacBook Pro (32 GB), macOS 26.6.2 (25G83),
Swift 6.3.3; built-in MacBook Pro microphone, Parakeet TDT v3, automatic language.

- `swift package clean` removed generated builds, module caches and app bundles.
  Dependency checkouts, installed speech models and saved user data were retained.
- `swift build`, `swift test`, `swift build -c release`, `swift test -c release`
  and both app packaging configurations passed. Each test suite passed 60 test
  functions and skipped the one opt-in live test. Python evaluator checks passed.
- `BETTERWISPR_LIVE_NOTES=1 swift test --skip-build --filter
  liveNotesProvidersGenerateFromSyntheticMeeting` passed all three synthetic
  cases: Claude Code, Codex and the local Ollama-compatible API. The release app's
  own **Test notes model** also succeeded with Claude Code.
- Fresh debug and release CLI processes, with networking denied by
  `sandbox-exec`, transcribed synthetic speech with Parakeet v3 and returned
  empty text for digital silence. Missing audio, unavailable Whisper Turbo,
  unknown models and repeated CLI options failed with the expected errors.
  Whisper Turbo is not installed; its recognition was not exercised.
- The native app opened, restored saved settings/history/meetings and displayed
  Models, Vocabulary, Settings and all three meeting-detail tabs. Microphone
  recording and menu cancellation worked. Escape initially failed to cancel;
  the dashboard now handles the native exit command. Retesting the rebuilt
  release app and a copy extracted from its DMG confirmed Escape returns to
  idle without adding history or leaving new temporary audio files.
- Developer ID signatures, hardened runtime, bundled framework signatures and
  DMG integrity passed. **The initial run was blocked:** `scripts/release.sh` failed
  at notarization with HTTP 403: a required Apple developer agreement is missing
  or expired. That run produced a signed but unnotarized `release/BetterWispr.dmg`;
  no stapling or appcast was produced, and no release was published.

Still pending: real speech through the global hold/toggle shortcut into another
app, paste and clipboard restoration, denied permissions, live system-audio
meetings, microphone hot-plug, long recordings, Apple/Whisper recognition and
minimum-supported-macOS checks. A pre-existing 4 KB dictation CAF from an earlier
run remained in the temporary directory; normal cancellations in this run
cleaned up, but crash/forced-quit cleanup was not exercised.

Local logs are in `.build/release-check/`. The signed, unnotarized DMG SHA-256 is
`b7c46f85a8a17b3cc9dec80eb348cd45bda0d0e7a58d9ddcae75eafe9b7c7a48`.

Shipping workflow follow-up on 2026-10-08:

- `make test` passed, including the new release-script checks. Shell syntax
  checks passed for both release and DMG scripts.
- Real DMG packaging completed and `hdiutil verify` passed for
  `.build/release-check/BetterWispr-packaging-check.dmg`.
- Real `make ship` stopped at preflight because `betterwispr-notary` has not
  been configured in Keychain. Existing artifacts were unchanged. No live
  notarization or stapling was completed in this follow-up.

After credential setup, the script's misleading setup advice for agreement
errors was corrected. Shell syntax and release-script checks passed, including
missing credentials, HTTP 401, agreement-specific HTTP 403, other HTTP 403 and
network failures. A subsequent real `make ship` passed Apple's access check and
completed successfully:

- Apple accepted submission `27bcf9d0-0416-42c9-838f-5cb4c66effaf`.
- Stapling succeeded and Gatekeeper reported `Notarized Developer ID`.
- `release/appcast.xml` was generated; its file length and Sparkle signature
  were verified against the final DMG.
- Final `release/BetterWispr.dmg` SHA-256:
  `a5e6584c55491a04334c6b5bfdf8654fea4cc85fdb5c28d536e0fb56b6abd4f4`.
  These files are ready for publishing; no GitHub release was published.

### Separate Apple Silicon and Intel releases — 2026-10-08

`make ship` completed for both architectures using saved Keychain credentials.
Both DMGs were notarized, stapled and accepted by Gatekeeper. Each was mounted
read-only to check the packaged executable's architecture, version and code
signature. Both appcast signatures were verified with CryptoKit against the
public key embedded in their packaged app, without reading private signing keys.

| Artifact | Apple submission | SHA-256 |
| --- | --- | --- |
| `release/BetterWispr-arm64.dmg` | `c2b32935-0d1b-4d79-8a2a-c34293bdde5b` | `750a5f3ee22fa8848f365e71bf4dfbbf674fff5d514a2324a251826f3f3fb174` |
| `release/BetterWispr-x86_64.dmg` | `d9d9a12c-0e71-4bcf-bde3-2e6962ed6d6f` | `0b7adcb99fa69f58413e128ff06f7d73c893adf99036f88c04c57362c6bd0275` |

- Native `make test` passed, including regression checks for architecture
  selection, separate submissions, feed requirements and failures in either build.
- The website's type checks, production build and all 12 static-page checks
  passed with separate Apple Silicon and Intel download links.
- The Intel CLI ran under Rosetta with networking denied. Parakeet v3 returned
  the synthetic sentence "This is a local release test. The meeting is on Friday."
  and an empty result for digital silence.
- Intel unit tests compiled, but this Xcode installation has an ARM-only
  `swiftpm-testing-helper`, so it cannot load the Intel test bundle. The Intel
  unit suite did not run. Physical Intel hardware and minimum-macOS behavior
  remain unverified; the Rosetta smoke tests do not establish those results.

Logs: `.build/release-check/dual-arch-release.log`, `native-tests.log`,
`intel-tests.log`, `intel-speech.log` and `intel-silence.log`. Neither the GitHub
release nor the updated website has been published in this check.

## Validation record — 2026-10-08

Environment: Apple M5, macOS 26.6.2 (25G83), development working tree.

- Native Swift build succeeded; all three Swift tests and the Python evaluator
  checks passed. The app bundle was packaged, its ad-hoc code signature verified,
  and the native app launched and visually inspected in a screenshot.
- Downloaded Whisper Tiny and its tokenizer explicitly, then ran file recognition
  in a **fresh process with networking denied** by `sandbox-exec`. The public
  [whisper.cpp JFK sample](https://github.com/ggml-org/whisper.cpp/blob/master/samples/jfk.wav)
  (11 seconds, 16 kHz mono Int16) produced:

  > And so my fellow Americans ask not what your country can do for you ask what you can do for your country.

  One run took approximately **1.17 seconds including model loading**. This is
  a single functional smoke test, not a general accuracy or latency benchmark.
- A two-second digital-silence WAV produced an empty transcript with exit code 0
  under the same network restriction after the shared silence guard was added.
- After `--download-phrase-booster` (99 MB), Parakeet v3 with networking denied
  transcribed a `say`-synthesized clip with `--language en --vocabulary
  "Granola,Vercel,Supabase,MDX"` and spelled all four terms as listed. Without
  the vocabulary it wrote "granula", "Versal" and "Superbase". On a second clip,
  `--language de` left the listed names misspelled, as intended for the
  English-only booster. Single runs on synthetic audio, not an accuracy
  measurement.
- **Not exercised:** live microphone dictation, interactive permission prompts,
  automatic paste/clipboard restoration, and a representative accuracy corpus.
  The manual checks below remain pending even where a related file test passed.

Reproduce the local file checks after building the CLI:

```sh
swift build --product BetterWisprCLI
.build/debug/BetterWisprCLI --download-model parakeet-v3
curl -fL https://raw.githubusercontent.com/ggml-org/whisper.cpp/master/samples/jfk.wav -o /tmp/betterwispr-jfk.wav
sandbox-exec -p '(version 1) (allow default) (deny network*)' .build/debug/BetterWisprCLI --transcribe-file /tmp/betterwispr-jfk.wav --model parakeet-v3 --language en
python3 -c 'import wave; w=wave.open("/tmp/betterwispr-silence.wav","wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000); w.writeframes(bytes(64000)); w.close()'
sandbox-exec -p '(version 1) (allow default) (deny network*)' .build/debug/BetterWisprCLI --transcribe-file /tmp/betterwispr-silence.wav --model parakeet-v3 --language en
```

Downloads happen before the restricted process. Test audio is not committed to
the repository. `sandbox-exec` is a macOS development verification tool, not the
app's runtime sandbox or a cross-platform test dependency.

## Phrase booster validation record, 2026-10-10

Environment: Apple M5, macOS 26.6.2 (25G83), debug app bundle from the working
tree on top of 836452d, Parakeet TDT v3 with the phrase booster installed,
English, Light cleanup, Left Option hold-to-talk, MacBook Pro microphone and
speakers.

- `swift build`, `swift test` (98 tests) and `python3 Tests/evaluate_check.py`
  passed. With the guard for widened replacements disabled,
  `boostedReplacementsNeverSwallowNeighbouringWords` failed.
- The running build was quit and the rebuilt bundle launched. Vocabulary showed
  "Phrase booster is on", and "Supabase" and "Vercel" were added through the
  Add a Word form.
- With an empty TextEdit document focused, a script held Left Option, played
  "We deploy the frontend on Vercel and keep the data in Supabase." through the
  speakers with `say -v Samantha` and released. TextEdit received "We deploy the
  front and on Vercel and keep the data in Supabase." about 0.7 s after the
  release, and the history entry recorded 2 vocabulary fixes. The clipboard held
  the dictation briefly, then matched the earlier image clipboard byte for byte
  1.5 s later.
- "We should render the page before the release and say thanks to everyone."
  was pasted unchanged with 0 vocabulary fixes, and the clipboard was restored.
- Holding Left Option, speaking, then pressing Escape in BetterWispr showed
  "Transcript cancelled" with Undo. Nothing reached TextEdit within 7 s, no
  history entry was added and the clipboard was unchanged.
- **Not exercised:** a human voice at the microphone, Bluetooth headsets,
  non-English live dictation, Undo after cancellation, switching apps during
  transcription, and the network-denied run with the new floor. Synthetic
  speech played through speakers is not a measure of accuracy.

## Automated checks

```sh
swift build
swift test
python3 Tests/evaluate_check.py
python3 Tests/release_check.py
./scripts/build-app.sh
```

Inspect failures and preserve exact commands/results. Swift tests cover only the
behaviors asserted in `Tests/BetterWisprCoreTests/`; the Python check covers
scoring, Unicode normalization, empty references, invalid input and the evaluator
CLI. Neither recognizes microphone audio.

Release script checks use stub tools to exercise Keychain setup arguments,
credential preflight, notarization failure handling and bounded Finder-busy
retries. They do not access Keychain, mount disk images or submit to Apple.

## First launch and permissions

- [ ] Launch the packaged app with `./scripts/run.sh`; the dashboard and menu-bar
  entry appear without requiring an account.
- [ ] Start with microphone permission denied. No recording proceeds; the app
  gives a useful recovery path. Grant permission in System Settings and retry.
- [ ] Deny Speech Recognition permission for the Apple provider. It reports the
  denial; Whisper remains usable after its model is installed.
- [ ] Choose a locale without available Apple on-device support. The app reports
  unavailability and does not send audio to a server.
- [ ] Deny Accessibility. Dictation and manual copy remain usable; automatic
  insertion explains its permission requirement rather than pretending it worked.

## Disk image and first launch

- [ ] Run `bash scripts/create-dmg.sh .build/debug/BetterWispr.app /tmp/BetterWispr.dmg`
  and open the DMG in Light and Dark Mode. BetterWispr and Applications sit either
  side of the arrow, their Finder labels are readable, and the install line stays
  visible with Finder's path bar shown.
- [ ] Drag BetterWispr to Applications and open it. The welcome guide appears once.
  Quit on the model step and relaunch; the guide reopens on that step. Finish it,
  quit and relaunch; the dashboard opens. Help > Show Welcome Guide replays it.
- [ ] Upgrade from 0.1.0 after finishing its welcome guide. The dashboard opens and
  `defaults read org.betterwispr.app onboardingCompleted` no longer finds the key.
  Move the workspace folder aside and relaunch; the welcome guide appears.
- [ ] In the welcome guide, download Parakeet TDT v3, then press ⌥ Space and Escape
  while it downloads. The download continues, the percentage only rises, and the
  model becomes active. Cancel a second download and retry it after a network drop.

## Recording, capsule and cancellation

- [ ] Leave Settings → General → Show in Dock off, the default. The Dock icon stays hidden while
  the menu bar icon remains. Close the dashboard and dictate into TextEdit with
  ⌥ Space in hold and toggle modes; the capsule must not steal focus and paste
  must still reach TextEdit. Reopen Dashboard and Settings from the menu bar.
  Quit and relaunch; Dock visibility stays off and the shortcut works. Turn
  Show in Dock back on; the icon returns and stays on after relaunch. Repeat
  with Open at login enabled after logging in.
- [ ] Focus a TextEdit document, press **Option–Space**, speak a distinctive sentence,
  and press it again. The capsule appears at bottom center without stealing focus;
  level animation responds to actual microphone input. Final text is recoverable.
- [ ] Check the built-in mic and one external input. Verify audio rate/channel
  conversion by comparing a short recording with the recognized text.
- [ ] Try 1-second, 10-second and longer dictation. Say a word immediately at start
  and another immediately before stop; neither boundary should disappear.
- [ ] Record silence, fan noise and keyboard clicks. Log any inserted text; do not
  assume an energy threshold is a reliable speech detector.
- [ ] Repeat rapid start/stop, stop while preparation is pending, and cancel during
  recording/recognition. Only one session is active; no later transcript is pasted
  after cancellation. The microphone indicator turns off.
- [ ] With the dashboard focused, click Start Dictating, then press Escape.
  It returns to Start Dictating with "Cancelled.", adds no history entry and
  offers Undo for five seconds when speech was captured, then removes the
  session's temporary audio. Escape still cancels shortcut capture
  in Settings without changing the saved shortcut.
- [ ] With TextEdit focused, speak and press Escape during a hands-free recording,
  during transcription, and while still holding ⌥ Space in push to talk. Each shows
  "Transcript cancelled" with Undo and pastes nothing. Once the capsule is idle,
  Escape reaches TextEdit again. Escape never stops a running notetaker. With a
  ⌘ ⌥ dictation shortcut, ⌘ ⌥ Escape still opens Force Quit while dictating.
  With an Fn shortcut, pressing Esc while holding Fn cancels. With a ⌘ ⇧ dictation
  shortcut, holding the chord and pressing Esc cancels, bare Esc still cancels
  hands-free, and Escape reaches the app once the capsule is idle.
- [ ] On macOS 26 or later with Reduce Transparency off, dictate over a plain white
  window. The capsule stays dark and its white text and icons stay readable. Repeat
  with Reduce Transparency on, where the capsule is an opaque dark fill.
- [ ] Push to talk: Settings > Shortcut shows "Dictation shortcuts" and its
  caption, and Configure… opens the Shortcuts dialog with ⌥ Space under Push to
  talk. Hold ⌥ Space, speak, release. The 96 × 28 point capsule shows only the
  wider waveform, with no cancel or finish buttons. Text is inserted once. Tap
  ⌥ Space briefly, both before and after the bars move; no hands-free pill
  appears, it shows "Keep holding ⌥ Space." and pastes nothing.
- [ ] Hands-free: double-tap fn with the capsule idle. The 108 × 28 point pill
  appears with separate × and ✓ controls and stays after the key is released.
  Double-tap fn again and it finishes. Holding fn for longer than a tap while fn
  is not a push-to-talk trigger does nothing. Repeat the double-tap inside
  another app so the fix does not depend on the capsule having focus.
- [ ] Function-key interception, with fn not listed as a push-to-talk trigger:
  a single 🌐 press no longer opens the emoji picker or starts macOS dictation,
  fn ⌫ deletes, fn ← and fn → move, and an F-key still performs its system
  action. With fn listed under Push to talk, holding fn dictates and fn ⌫
  passes through: the dictation ends on the fn release and nothing is left
  recording. A chord made after the microphone opened ends that dictation the
  way letting go of a push-to-talk key does, so a chord with nothing said shows
  "No speech heard."; a quick chord before the microphone opens shows nothing.
  This holds while BetterWispr's key tap is running. With Press 🌐 key to set to
  Do Nothing, or Input Monitoring denied, fn is heard by a modifier listener
  instead, and the same chord ends the same way: a quick fn ⌫ does not hand the
  session to hands-free listening, and fn with a second modifier such as ⌘
  ends it too.
- [ ] A second trigger in the same group: add a side mouse button or F-key to
  Push to talk, hold it, and tap the other push-to-talk trigger while holding
  it. The dictation keeps recording until the trigger that started it is
  released.
- [ ] Modifier-only trigger: add Right ⌥ to Push to talk with Accessibility
  granted. Hold Right ⌥, speak, release; text is inserted once. Without
  Accessibility the dialog offers the grant.
- [ ] Hold mode: Settings > Shortcut names it "Hold or tap" and its caption
  explains both. Hold ⌥ Space, speak, release. The 96 × 28 point capsule
  shows only the wider waveform, with no cancel or finish buttons. Text is
  inserted once. Tap ⌥ Space briefly; recording stays active hands-free and
  expands to the 108 × 28 point pill with separate × and ✓ controls.
  Release before the bars move; it shows "Keep holding ⌥ Space." and pastes nothing.
- [ ] Hold only mode: choose "Hold only" in Settings > Dictation > Shortcuts. Hold ⌥ Space,
  speak, release; text is inserted once. Tap ⌥ Space briefly, both before and
  after the bars move; no hands-free pill appears, it shows "Keep holding
  ⌥ Space." and pastes nothing. Repeat with an Fn shortcut and a modifier-only
  shortcut such as Right ⌥.
- [ ] Capsule position: in Settings > App pick each of the five previews in turn.
  The capsule moves while it stays on screen: Bottom center, Bottom left and
  Bottom right sit just above the Dock as a horizontal pill, and Left edge and
  Right edge sit halfway down the screen, 16 points from the visible edge and
  clear of a left or right Dock or the notch. The side capsules turn a quarter
  turn so their long axis follows the edge, their labels read bottom to top,
  and their cards grow inward. The capsule glides to the new spot instead of
  jumping, and the hover controls, live preview and every card arrive with it.
  With the meeting prompt set to Top center, a detected meeting still appears at
  the top center, horizontal. Right-click the hover controls to change the
  position from the capsule.
- [ ] With the capsule on a side edge, dictate in hold and toggle modes and
  press Escape mid-recording; text still pastes into the focused field and Esc
  still cancels. Hover the pill, use its controls and right-click it; every card
  opens inward from the edge and reads bottom to top. Repeat on a second display:
  the capsule follows the window with focus, and a display change, a Space change
  or a full-screen app leaves it fully visible.

- [ ] The idle capsule has no hide button. Right-click it and choose Hide capsule:
  it hides and a toast points to Floating recording capsule in Settings; Undo
  brings it back. Turning that setting off hides it too.
  Dictating while it is hidden still shows the capsule.
- [ ] Upgrading a Hold or tap workspace: with a workspace saved before this
  change whose shortcut was Option Space and whose mode was Hold or tap, launch
  the build. Settings > Shortcut lists ⌥ Space under Push to talk, holding it
  dictates and releasing finishes, and tapping it briefly still hands over to
  hands-free listening with the pill and its × and ✓ controls, which pressing it
  again finishes. Adding a new trigger offers no way to choose that tap, and
  removing ⌥ Space takes the tap with it.
- [ ] A hands-free trigger: in the Shortcuts dialog move ⌥ Space from Push to
  talk to Hands-free mode, removing it from the first group before adding it to
  the second, because the dialog refuses a trigger both groups share. Press ⌥
  Space once and speak. The 108 × 28 point capsule has
  nine waveform bars, a gray × button and a white ✓ button. The circles are
  18 points across with 24-point hit areas. Clicking ✓
  finishes, as does pressing ⌥ Space again; clicking the waveform does nothing.
  During preparation/transcription, × works and ✓ is disabled.
- [ ] Connect Screen Sharing to another Mac and control it with Edit > Use
  Shared Clipboard on. Click a text field on the remote screen and dictate two
  different phrases. Each phrase is pasted on the remote Mac once, not "v" and
  not the previous phrase, and Use Shared Clipboard is still checked afterwards.
  Repeat with Use Shared Clipboard off. Switch to another app during the second
  of wait; nothing is pasted and the toast says the text was copied. Dictate into
  TextEdit on this Mac afterwards; it still pastes and the clipboard is restored.
- [ ] Cancel capture or transcription using ×, Escape or the menu. The capsule
  morphs into "Transcript cancelled", with Undo when audio is recoverable and
  a five-second progress line. Undo transcribes that audio once with its original
  model/settings/destination. Switching apps still prevents automatic paste.
  Expiry, dismissal, quitting or a new session discard the cancelled audio.
  Cancel before capture starts or after delivery begins: no Undo is offered.
- [ ] With Dictation sounds enabled, a start cue plays once when the capsule
  switches to Listening, and finishing, cancellation and errors play quiet cues
  after microphone capture stops. No start cue plays when starting fails
  (microphone denied, no input, model missing). Turning the setting off silences
  them; recording meeting audio also suppresses them. Start a new dictation during
  a cue: playback stops before capture. Check reduced motion and increased contrast.
- [ ] In Settings > Feedback with Dictation sounds on, each of Start, Finish, Cancel
  and Needs attention lists the files in `/System/Library/Sounds` and shows
  Tink, Purr, Bottle and Basso on a fresh install. Picking a sound plays it once
  and the next dictation uses it, also after relaunch. With a meeting recording,
  picking a sound stays quiet. Put `finished.wav` in `SoundOverrides` and reopen
  Settings: the Finish picker is greyed out, says the file plays instead, and
  dictation plays the file. Turning Dictation sounds off hides the pickers.
- [ ] With an API connection selected, dictate for about five minutes. The
  transcript pastes in the order spoken. Cancel while it transcribes: no text
  pastes. Against a test endpoint that answers one clip with HTTP 429 and then
  recovers, the dictation still completes in order. When it keeps answering 429,
  the failure card offers Try again, nothing pastes, and with history on History
  lists the recording under Not transcribed.
- [ ] In Settings > Feedback, Sound volume starts at the old fixed level on a workspace
  saved before the setting existed. Letting go of the slider plays the start
  sound once at the new level, and start, finish, cancel, needs-attention and
  `SoundOverrides` cues all follow it, also after relaunch. With a meeting
  recording, letting go stays quiet. VoiceOver reads the slider as Sound volume.
  Turning Dictation sounds off hides the slider and keeps its value.
- [ ] Select an API connection to an endpoint that is down and dictate. The
  failure card's Try again transcribes the same recording once the endpoint is
  back, without starting a new dictation. Before retrying, History lists the
  recording under Not transcribed with Transcribe, Show in Finder and Delete, and
  the file in `Failed Dictations` is 0600. A successful retry removes it.
- [ ] Quit BetterWispr from the menu bar while dictating, and again while a long
  dictation is transcribing. After relaunch, History lists each one under Not
  transcribed, and Transcribe produces the text and removes the row.
- [ ] Turn off Save dictation history and repeat both checks. Try again still works
  on the failure card, but nothing appears in `Failed Dictations`. Delete a kept
  recording while its failure card is showing. Try again then starts a new
  dictation. Quit during the cancelled card. No recording is kept, and no
  `betterwispr-*.caf` is left in the temporary folder.
- [ ] Keep recordings in `Failed Dictations`, then turn off Save dictation history.
  The folder empties, Not transcribed disappears, and the caption says no audio
  is kept. A failure card that was showing still offers Try again from memory.
- [ ] With an API connection selected, the button on a kept recording and on the
  failure card reads Send to and the connection's name, and its help names the
  endpoint. With a local model they read Transcribe and Try again. A failing local
  model never sends audio to a connection.
- [ ] `tmutil isexcluded` on `Failed Dictations` reports it as excluded. With Keep
  history at 3 days, a kept recording older than 3 days is gone at the next launch.
- [ ] Dictate for 12 minutes in toggle mode with Parakeet, Whisper, Apple and an
  API connection. No countdown appears and recording continues past 10:00 until
  you stop it, then the whole transcript pastes. With Show words as you speak on,
  the Parakeet preview stops following after ten minutes while recording
  continues. Hold mode behaves the same while held. With an API connection the
  capsule asks before sending, and with automatic paste it asks before pasting,
  with no countdown on either card. Don't send leaves the recording on the failure
  card and, with history on, in History. Copy instead leaves the text on the
  clipboard. Escape answers no to both. Both questions stay away under 10:00.
  Past 5:00 the capsule waveform keeps moving and answers to your voice about half
  a second late, and with the dashboard open its timer advances a second at a time
  without skipping one. The recording and the whole transcript are unaffected, and
  a dictation under 5:00 looks as it did before.
- [ ] In Settings > Dictation, Stop long dictations after shows 30
  minutes on a workspace saved before this change. Set it to 15 minutes and
  toggle-record past 15:00: the recording finishes by itself, a Recording stopped
  toast names the 15 minute limit, and what was captured is transcribed and pasted
  as usual. A dictation stopped by the cap still delivers once, and Escape or the
  cancel shortcut still cancels it. The frame ceiling of 4,278,190,080 frames
  (about 24 hours 45 minutes at 48 kHz) and what reaches the file at the limit are
  covered by `theWriterStopsAtItsFrameLimitAndKeepsWhatItCaptured` and
  `theHardStopFinishesTheRecordingInsteadOfDroppingIt`, not by a real recording.
- [ ] Set Stop long dictations after to 2 hours and toggle-record past one hour. A
  short toast reminds you it is still recording and names the limit, without taking
  focus or changing the capsule, and comes back each hour. With 15 minutes or 30
  minutes no reminder appears, because the cap ends the recording first. At 1 hour
  the reminder and the stop land within one audio buffer, so either order is fine.
- [ ] Unplug the only microphone during a long dictation. The failure card offers
  Try again on what was captured, and with history on History lists it.
- [ ] Turn on Hide capsule while dictating, with the floating capsule both on
  and off. Dictate in hold and toggle mode. No capsule appears while listening
  or transcribing, the menu bar icon is a microphone while listening, the text
  pastes, and
  Show words as you speak is greyed out. Escape, the cancel shortcut and the menu
  bar Cancel still cancel, and the Cancelled card with Undo appears. A failed
  dictation, copy-only and Transcript ready still show their cards. Dictate past
  10:00: the capsule stays hidden and recording continues.
  Meeting recording still shows its pill. Dictating during a meeting hides the
  pill and a meeting prompt until the dictation ends, then both return. Turning
  the setting off restores the capsule during dictation.
- [ ] Turn off Tell me when no speech is heard and stay silent through a dictation.
  The capsule closes with no card and no sound. Start a dictation with the
  microphone disconnected or denied: the error card and its sound still appear.
  With Send to Claude on, dictate again during the countdown and stay silent: the
  card still appears and says the earlier dictation was pasted but not sent.
- [ ] Meeting recording uses a 100 × 26 point pill, thirteen waveform
  bars, green border and stop square. Clicking it still stops the notetaker.
- [ ] Keep another app focused and hover the microphone, notetaker icon and chevron.
  The tooltip changes to "Dictate" with the shortcut, "Start notetaker" and
  "Open meeting notes" respectively. Move between them and then away; tooltips
  update without flickering and the controls collapse without taking focus.
- [ ] Trigger a dictation error and a notetaker error. Each replaces the pill with
  one rounded glass card, with a warning/title row, message below and a dismiss
  button. Accessibility errors keep the Allow action; errors during a meeting
  retain Stop notetaker. Check reduced motion, reduced transparency and increased contrast.
- [ ] In the Shortcuts dialog, remove ⌥ Space from Push to talk and add ⌃⌥D
  there instead. ⌥ Space no longer starts dictation; ⌃⌥D holds dictation and is
  still set after relaunch. Repeat for a two-modifier chord such as ⌘ ⇧, which
  also dictates only while both keys are held. While recording a shortcut, Esc
  cancels and keeps the old one. Held modifiers show as you press them. A letter
  alone or with only ⇧ is refused with a beep. An F-key alone such as F5 is
  accepted. A trigger another app already holds is saved, and the status bar in
  the dashboard warns that dictation has no shortcut until another is chosen,
  while the rest of the triggers keep working; the dialog itself says nothing.
  Reset to default restores ⌥ Space.
- [ ] In the Shortcuts dialog, add left Option alone under Push to talk. With
  Accessibility enabled, it saves as Left Option, holds dictation inside
  BetterWispr and TextEdit, and survives relaunch. Repeat for right Option,
  Control, Shift and Command, and for Fn (🌐), which saves as Fn. Fn with ⌘ or
  another modifier, and arrow or F-key presses while holding Fn, must not start
  dictation. The opposite-side key alone must not trigger dictation. Releasing
  the chosen key must finish the dictation even if another modifier is down.
  Recording ⌥ Space must still save the combination, not Option alone.
  Cancelling capture, closing the dialog and Reset must remove the temporary
  listeners.
- [ ] With Accessibility denied, adding a modifier-only trigger saves it and the
  dialog explains the missing permission with an Allow… button, while the
  trigger does nothing until it is granted. Revoke permission with a saved
  modifier trigger, relaunch, then grant it again and return to BetterWispr; it
  resumes working. Ordinary combinations remain available.
- [ ] On a fresh install, open Settings > Shortcut and confirm the Cancel
  shortcut is empty and its caption says Escape still cancels. Record ⌃⌥K. With
  no dictation running, confirm ⌃⌥K still reaches other apps. Start a dictation
  into another app, press ⌃⌥K, and confirm the capsule shows Cancelled, no text
  is pasted, audio cleanup runs and Undo restores the recording. Confirm ⌃⌥K
  reaches other apps again once the capsule closes, and Escape still cancels.
- [ ] Try to record a modifier alone (such as Left Option) as the Cancel
  shortcut and confirm a toast refuses it and the setting is unchanged. Try the
  dictation shortcut as the Cancel shortcut, and the Cancel shortcut as the
  dictation shortcut, and confirm each is refused with a toast and both stay
  as they were. Try a combination another app holds and confirm the failure
  toast. Clear turns the Cancel shortcut off, and relaunching keeps the setting
  you left, set or cleared.
- [ ] Disconnect the input device during capture; retry after reconnecting.
- [ ] Move between Spaces, fullscreen windows and monitors. Confirm capsule
  positioning, keyboard controls, VoiceOver labels and reduced-motion behavior.

## Appearance

- [ ] Choose Cream in Settings > General > Appearance with macOS in Dark Mode. The app
  switches to the light appearance and every dashboard page has a cream page,
  including under the toolbar, with lighter cream cards on Home and Transcribe.
  Check empty and filled History and Insights, Notetaker with and without a
  selected meeting, Settings, Models, Vocabulary, Style and About. Forms show
  no white scroll background, and buttons, pop-ups, segmented controls, search
  fields and the sidebar look as they do in Light.
- [ ] With Cream on, open the Welcome Guide on macOS 14 and on 15 or later, and
  start a meeting so the Notetaker panel docks. Both are cream, including the
  area under the title bar.
- [ ] Measure primary and secondary text on the cream page and cards with a
  contrast checker. Primary text is at least 4.5:1. Secondary text matches Light.
  Check increased contrast and reduced transparency.
- [ ] Switch between System, Light, Cream and Dark. Light and Dark look as they
  did before Cream, and the theme survives relaunch.

## Pausing music while dictating

Manual checks. Unit tests cover the pause and resume bookkeeping with a fake
player; real playback and the Automation prompt need these steps.

- [ ] Music playing: open Music, turn on Settings → Feedback → Pause music while
  dictating and allow the Automation prompt. Play a track and dictate. Music
  pauses when the capsule appears and resumes as soon as the recording stops.
  Repeat with a dictation cancelled with Escape and with "No speech heard."
- [ ] Spotify playing: repeat the check with Spotify.
- [ ] Nothing playing: with Music and Spotify paused or stopped, dictate. Neither
  starts playing afterwards. With Music paused and Spotify playing, only Spotify
  resumes.
- [ ] Play Music again yourself during a dictation. It keeps playing when the
  dictation ends. Known limit: a track you pause yourself during a dictation
  looks the same as one BetterWispr paused, so it resumes.
- [ ] Automation permission denied: deny the prompt, or turn the app off under
  Privacy & Security → Automation. Dictation works normally, the music keeps
  playing and no prompt or error appears during dictation.
- [ ] App not open when the toggle was turned on: turn the setting on with
  Spotify closed, then open Spotify, play and dictate. No prompt appears during
  dictation and Spotify keeps playing. Turning the setting off and on with
  Spotify open asks for permission. A closed app is never launched.
- [ ] Quit mid-dictation: start dictating while Music plays and quit from the
  menu bar. Music resumes and BetterWispr quits.
- [ ] Quick tap: tap the shortcut, cancel at once and start again. Music is
  paused during the new recording and resumes after it; it never plays while
  the microphone is open.
- [ ] Start meeting notes while Music plays. Music keeps playing.

## Muting other apps while dictating

Manual checks. Unit tests cover the mute bookkeeping and every exit with a fake;
the real tap, real audio, call detection and the permission prompt need these
steps.

- [ ] On by default: with a workspace saved before the setting existed, the first
  dictation while a video plays asks for System Audio Recording, and once allowed
  the video goes silent while you speak. With the setting off, a video stays audible
  and no prompt appears, including with Pause music while dictating on.
- [ ] Browser video: with Settings → Feedback → Mute other apps while dictating on, play
  a YouTube video in Safari, then in Chrome, and dictate. The video goes silent once
  recording starts, keeps playing, and is audible again as soon as the recording
  stops. Repeat with a cancelled dictation and with "No speech heard."
- [ ] Nothing playing: dictate with no app playing audio. The capsule and the
  shortcut respond normally, and the dictation stops when asked. With Pause music
  while dictating on and Music playing, Music resumes when the recording stops.
- [ ] After a silent dictation: dictate with nothing playing, stop, then start a
  video. It is audible, apart from at most a moment at the very start. Note how long
  that moment is. Quit during a silent dictation: the app quits without waiting.
- [ ] Model load: with a model that takes a while to load and a video playing, start
  a dictation. The video stays audible until recording starts.
- [ ] Question card: record a dictation long enough to reach the question card. The
  video is audible while the card waits.
- [ ] Quit: quit from the menu bar while dictating with a video playing. The video is
  audible again.
- [ ] Own sounds: with Dictation sounds on and a video playing, dictate. The Start,
  Finish and Cancel sounds are heard while the video is silent.
- [ ] System Audio Recording: with BetterWispr not yet allowed under Privacy &
  Security → Screen & System Audio Recording (`tccutil reset AudioCapture
  org.betterwispr.app`), turn the setting off and on. macOS asks once, and no
  prompt appears during dictation. Note whether the video is silenced and whether
  a message appears after denying the prompt.
- [ ] Your own mute: mute the Mac, then dictate and stop. The Mac is still muted.
- [ ] Volume untouched: the menu bar Sound icon and the output volume don't change
  during a dictation. Press the volume keys mid-dictation; the video stays
  silent until the recording stops.
- [ ] Output switch: start a video on the speakers, connect AirPods mid-dictation.
  The video stays silent on the AirPods until the recording stops.
- [ ] Crash: start dictating with a video playing and run `killall -9 BetterWispr`.
  The video should be audible again without relaunching. This has not been
  verified; if it stays silent, record it in `docs/architecture.md`.
- [ ] Calls: dictate during a Zoom or FaceTime call, and during a Google Meet call in
  a browser, with the microphone in use. The call stays audible. Repeat with the
  call muted in the app, which may release the microphone, and note what happens.
- [ ] Meeting notes recording: dictate during meeting notes with a call or video
  playing. It stays audible.
- [ ] macOS 14.0 or 14.1, if available: the setting isn't shown and no System Audio
  Recording prompt appears.

## Clipboard and insertion

- [ ] Start with a known clipboard string, dictate into TextEdit and verify final
  insertion. Paste manually afterward: with "Copy to clipboard" on the transcript
  pastes again, with it off the prior clipboard was restored.
- [ ] Turn off both "Paste into the active app" and "Copy to clipboard". Dictation
  must leave the clipboard untouched and show no toast.
- [ ] While dictating or transcribing, the capsule must show only the waveform,
  never the recognized text.
- [ ] Finishing dictation plays one stop cue. Successful paste returns directly
  to idle without another sound, message or announcement. Copy-only still shows
  "Copied to clipboard"; with both output options off it shows "Transcript ready".
- [ ] Notetaker starts, stops, finishes its notes and displays errors silently.
- [ ] On a Mac without `SoundOverrides`, start, finish, cancellation and
  attention play the macOS sounds Tink, Purr, Bottle and Basso. Locally
  installed override cues (`started.wav`, `finished.wav`, `cancelled.wav`,
  `attention.wav`) replace them one by one and play from an app moved outside
  the build directory. Check quality and volume on speakers and headphones.
  Listen for the start cue in the transcript of a dictation that begins right
  after the cue on speakers.
- [ ] Repeat with a clipboard image or rich text; the app must preserve supported
  pasteboard representations, not just plain text.
- [ ] Change clipboard contents while recognition/paste is pending. New user
  clipboard contents must not be replaced by an old snapshot.
- [ ] With "Copy to clipboard" off, the pill returns to idle as soon as the text
  appears, without a spinner after the paste. Start a second dictation within
  half a second of the first paste; both transcripts are pasted, and pasting
  manually afterwards gives the clipboard from before the first dictation.
- [ ] Switch to another app while recognition is pending. It must not paste into
  the newly focused app. The capsule shows "Copied, not pasted." with the text
  and a Copy button, with a progress line that empties over five seconds before the card closes.
  ⌘V pastes the text, and Copy copies it again, closes the card and shows the
  "Copied" toast. Start a new dictation while the card is open; the card must
  give way to the recording pill and never show the earlier text again. The
  current guard checks the app process, not changes between fields inside the
  same app; record this limitation when testing.
- [ ] Quit the original destination app before recognition finishes. Verify the
  same card and no paste into a replacement app.
- [ ] Disable automatic paste. Dictation/history still work and no keystroke is
  sent to the frontmost app.
- [ ] Revoke Accessibility and dictate. The capsule shows "Copied, not pasted."
  with an Allow button. Grant it, rebuild with `scripts/build-app.sh`, and check
  that paste still works without granting again.

### Voice commands and learned corrections

- [ ] With English or Auto language, say "hello comma how are you question mark".
  Expect "Hello, how are you?" or the model's casing of it.
- [ ] Say "Send it Monday. Sorry, remove that. Send it Tuesday." Only "Send it
  Tuesday." is pasted. "Please remove that file" stays as spoken.
- [ ] In Mail, say "Write an email to Sarah saying I will be on holiday
  tomorrow, thanks, best regards" and your name. Expect "Hi Sarah,", the body
  and "Best regards," with your name on separate lines. "I will write an email
  later" stays as spoken.
- [ ] Say "I live in Ahmedabad sorry in Delhi". Expect "I live in Delhi". "Sorry
  for the wait" and "sorry in advance" stay as spoken.
- [ ] In Slack, say "ping at the rate KV". Expect "ping @KV". Whether Slack then
  opens its mention picker is Slack's behavior; record what happens.
- [ ] Say "question mark" alone until the model mishears it, for example as
  "Kocia Mark". Add that as a Vocabulary phrase written as "question mark" and
  say it again. Expect "?". "In a coma" and "at the red light" stay as spoken
  unless you added "coma" or "at the red" yourself.
- [ ] Dictate a name into TextEdit, fix the spelling within 30 seconds and wait
  about 4 seconds. Expect a "Learned" toast and a Learned entry in Vocabulary.
  Repeat in Notes and in a freshly launched Electron app such as Claude or
  Slack. The Electron field becomes readable about two seconds after the paste.
- [ ] Dictate into a chat field such as Messages or Slack, fix a word, wait about
  a second and press Return. Expect a "Learned" toast. Fixing and sending
  within a fraction of a second learns nothing, by design.
- [ ] Click Undo on a "Learned" toast. Only the words that toast named leave
  Vocabulary.
- [ ] Dictate at the start of a field that already has text after it, and at
  the end of one that has text before it, then fix a word. Both are learned.
- [ ] With Light cleanup, dictate "we can meet today" and change "meet" to
  "meat". It is learned. Switch to Medium with a notes model set up, delete the
  entry and repeat: expect no toast, while a misheard name fix still shows one
  within about 7 seconds. Stop the notes model (quit Ollama, for example) and a
  name fix is still learned by the rules.
- [ ] Fix a word with the pencil in History. The raw transcription stays
  unchanged and the word appears in Vocabulary as Learned.
- [ ] Turn off "Learn from my corrections" and repeat. Nothing is learned.
- [ ] Turn off "Notify when a word is learned" and fix a word. No toast appears
  and the word appears in Vocabulary as Learned. The switch stays off after a
  relaunch and hides while "Learn from my corrections" is off. Other toasts, such
  as removing a word from Vocabulary, still appear.
- [ ] Type in a password field after dictating. Nothing is read or learned.

### Writing modes

- [ ] In Style, add a mode for TextEdit with Casual tone. Dictate "Hello Sam. I
  will call you tomorrow." into TextEdit and into Notes. Only TextEdit uses the
  Casual tone. Turn the mode off and TextEdit uses its default tone again.
- [ ] Add a mode for `github.com` with Medium cleanup. Dictate in a GitHub tab and
  in another tab of Safari, Chrome, Arc and Brave. Only the GitHub tab uses the
  mode. `gist.github.com` matches; `notgithub.com` does not. Record any browser
  whose address is not read. Click into a page with an embedded iframe and
  confirm the page's address, not the iframe's, picks the mode. Replace the
  entry with `*.github.com` and confirm `gist.github.com` still matches.
- [ ] Check that the empty Trigger word field suggests "casual mode". Give the
  mode the trigger word "casual" and say "casual see you at five" in Notes. The
  mode is used and "casual" is removed. "I like casual clothes" keeps the word
  and uses no mode. "Let's keep it casual." uses the mode and types "Let's keep
  it.", which is expected and matches VoiceInk.
- [ ] A mode with only a trigger word shows no Screen context picker. Give the
  `github.com` mode Medium cleanup and Screen context Off while Use screen
  context is on. Dictate in a GitHub tab in Safari with a notes model that logs
  requests. No selected text, clipboard or window text is sent.
- [ ] Select Parakeet with the phrase booster, Light cleanup and Use screen
  context. Open a Slack or Messages chat that shows an unusual name such as
  Pannekeet or Supabase and say it in a sentence. Expect the on-screen
  spelling when the plain result was misspelled, ordinary words left alone,
  no Vocabulary fix counted in Insights and no request to any notes model or
  speech API. With an API speech connection selected, nothing changes.
- [ ] With Medium cleanup, add the instruction "Use British spelling." Dictate
  "the color of the organization" in the mode. Expect British spelling from the
  notes model; outside the mode, American spelling stays.
- [ ] Revoke Accessibility. Website modes stop matching, app modes still work and
  dictation is not delayed by more than half a second.

### Cleanup provider

- [ ] Choose Medium on the Style page. The Cleanup provider picker shows "Same
  as notes" with the notes model's name. Dictate an English sentence with a
  repair ("at 5, no, at 6"); the capsule says "Editing with" the notes model.
- [ ] Choose another Ollama model or a notes API connection as the cleanup
  provider. Medium dictation uses it while meeting notes and Ask keep theirs.
  The footer under Auto cleanup names that provider and no longer says it is
  the meeting notes model. Remove that API connection; the picker returns to
  "Same as notes".
- [ ] Choose Light and set the selected text shortcut. The Cleanup provider
  picker stays visible, and the footer says the shortcut sends your selection
  to it. Clear the shortcut; the picker and that sentence hide.
- [ ] Choose an unavailable cleanup provider (Apple Intelligence off, or a CLI
  with no model). The Style page shows the reason, Medium dictations get Light
  cleanup and no other provider is asked.

### Selected text cleanup

- [ ] On a fresh install, Settings > Dictation > Shortcuts shows "Clean up selected text"
  with "Set Shortcut…". Record ⌃⌥C. In TextEdit, select "so um we should
  probably ship it on friday i think" and press ⌃⌥C. A "Cleaning up…" toast
  names the cleanup provider, then the edit replaces the selection and the
  toast says "Cleaned up". ⌘Z in TextEdit brings the original back, and the
  clipboard holds what it held before.
- [ ] Press ⌃⌥C with nothing selected, with three words, with a French
  sentence and in a password field. Each shows its own toast and changes
  nothing. With an unavailable cleanup provider the toast gives the reason and
  no other provider is asked.
- [ ] Press ⌃⌥C, then switch apps or change the selection before the edit
  arrives. Nothing is pasted, the toast says "Copied, not pasted" and ⌘V pastes
  the edit. Click Cancel on the progress toast in another run; nothing is
  pasted or copied. Pressing ⌃⌥C while an edit runs shows the progress toast
  again.
- [ ] Put the same sentence twice in one editor. Start cleanup on the first,
  then select the second before the edit arrives. Repeat by selecting identical
  text in another field or window of the same app. Each copies the edit without
  replacing text. An app that supplies selected text but no selected range also
  copies instead of pasting.
- [ ] Press ⌃⌥C during a dictation. The toast says "Finish dictating first" and
  the dictation continues. Press ⌃⌥C with a slow provider, then start a
  dictation before the edit arrives. The same toast appears, and nothing is
  pasted or copied. Revoke Accessibility and press it; the toast offers Allow.
- [ ] Try a modifier alone, Escape with a modifier, the dictation shortcut and
  the Cancel shortcut as this shortcut, and this shortcut as the other two.
  Each is refused with a toast, and Escape's toast says Esc cancels a
  dictation. Clear turns it off, ⌃⌥C reaches other apps again, and relaunching
  keeps the setting you left.
- [ ] Repeat in Safari or Chrome text areas, Notes, Mail and Slack. Record the
  apps whose selection can't be read; they show "No selected text found".

## Dictation languages and Chinese script

- [ ] With a Whisper model and Detect automatically, Dictation languages shows
  under Spoken language; with Parakeet, Apple or a fixed language it hides.
  Pick English and Spanish, quit and relaunch, and the menu still reads
  "English, Spanish". All languages clears the list.
- [ ] With English and Spanish picked, dictate a Spanish and an English
  sentence, then speak a third language you know. The first two come out in
  their language. The third is decoded as English or Spanish, so expect a
  translation or garbled text rather than a transcript in that language.
  Note how much longer stop-to-final takes than with All languages.
- [ ] Set Spoken language to Chinese, choose Simplified, and dictate a Mandarin
  sentence; Whisper may write it in Traditional characters. The pasted text and
  History show Simplified; History's Original transcription shows what the
  model wrote. Repeat with Traditional.
- [ ] On Detect automatically with Simplified chosen, dictate Chinese and then
  Japanese. Only the Chinese dictation is converted.
- [ ] Add a vocabulary entry written in Traditional characters, choose
  Traditional, and dictate the phrase. The entry applies to the converted text.

## Offline models and failure recovery

- [ ] Install a Whisper model/tokenizer explicitly. Verify progress, local storage
  and that cancellation leaves no model falsely marked ready.
- [ ] Quit BetterWispr, disconnect networking, relaunch, select the installed
  model and dictate. A warm already-loaded model alone is not an offline-load test.
- [ ] Monitor outbound connections in an appropriate local network tool while
  preparing with downloads disabled and transcribing. No speech/model request
  should occur; account for unrelated OS traffic separately.
- [ ] With networking disabled, choose an uninstalled model. Get a clear setup
  error instead of a stalled download or silent engine switch.
- [ ] Using a disposable model copy, test a missing tokenizer file, truncated
  weights and failed/incomplete installation. Keep the working model untouched.
- [ ] Install a Parakeet model and confirm the phrase booster arrives with it.
  Delete only the booster folder, then download it from Vocabulary. Verify
  the progress state, the installed confirmation, and that a dictation with a
  listed name uses the listed spelling without relaunching. Cancel a booster
  download and confirm it is not reported as installed.
- [ ] Compare Small, Turbo and Large v3 on the same clips; record peak memory,
  first load, warm inference and stop-to-final time. Test cancellation under load.
- [ ] Set Unload speech model when idle to 5 minutes with Turbo loaded. After
  five idle minutes, Activity Monitor shows BetterWispr's memory drop; the next
  dictation loads the model again, offline, and transcribes. A dictation or
  transcription in progress at the five-minute mark keeps the model until it
  finishes. Waking the Mac or unlocking the screen does not load it again.

## Local history and privacy

- [ ] Enable history, dictate, relaunch and confirm raw/final text and settings
  persist. Dashboard totals derive from actual saved sessions.
- [ ] Disable history, dictate again and relaunch. That new transcript must not
  have been persisted. Delete existing history entries explicitly and verify
  they stay deleted after relaunch.
- [ ] Set Keep history to a limit that would delete dictations. The alert states
  the count. Cancel changes nothing. Delete removes only those dictations, and
  the limit survives relaunch. Meetings and file transcriptions stay.
- [ ] The alert says usage totals and Insights will shrink. With a limit set,
  relaunching with an expired dictation shows a toast naming how many went and the
  limit. With Save history off, the picker hides and a saved limit deletes nothing
  on relaunch.
- [ ] With an age limit set, move the Mac's date ahead by more than a day and
  relaunch. Nothing is deleted. Set the date back: the dictations made meanwhile
  stay. A date left ahead for a day counts as correct and age limits apply.
- [ ] With a limit set, confirm older dictations go at launch and after a dictation.
  In a read-only temporary profile, a failed save deletes nothing and the new
  dictation stays listed until a later save writes it.
- [ ] Verify temporary audio removal after success, error and cancellation. Force
  termination is a separate check: record whether recovery removes orphaned files.
- [ ] In a temporary profile, supply malformed JSON or an unsupported schema
  version. The app reports the problem and preserves the original file.
- [ ] Add vocabulary with punctuation, accented letters, Hindi combining marks,
  overlapping phrases and literal `$`/backslash text. Confirm whole-word matching,
  no cascading replacements and access to the original transcription.

## Bring your own model / API connections

Automated coverage uses synthetic audio and stub HTTP responses. It checks old
settings decoding, URL/key validation, the three request/response formats,
48 kHz stereo CAF conversion to 16 kHz mono WAV, Sarvam chunk coverage, real
Keychain insert/read/rotation/deletion using disposable test keys, redirect
refusal, no requests in preparation, and cancellation of an in-flight request.
These checks do not establish live provider acceptance or recognition quality.

- [ ] Add Sarvam and Smallest connections using your own keys. Saving makes no
  request. Select Use and dictate, then start a meeting with each provider.
  For Smallest choose an explicit spoken language; Pulse Pro needs English.
- [ ] Select an unsupported language or Smallest with automatic language. The
  error appears before recording begins, and no audio is uploaded.
- [ ] Dictate longer than 30 seconds with Sarvam. Confirm the full transcript and
  inspect words around each 25-second boundary; fixed cuts may affect recognition.
- [ ] Connect an OpenAI-compatible server over localhost HTTP without a key, then
  an HTTPS endpoint with a Bearer key. Confirm both dictation and meeting chunks.
- [ ] Relaunch with a selected connection. Its selection persists; its key is
  absent from workspace JSON and history exports. Rotating/removing a key takes
  effect on the next recording. Editing the URL requires a new key and selecting
  Use again if the edited connection was active.
- [ ] Try an invalid key, quota error, unsupported model, malformed JSON, stopped
  local server and redirect. Surface a useful error without exposing response
  bodies or credentials. Never switch to another endpoint automatically.
- [ ] Cancel during upload/response and rapidly start another recording. No late
  result enters history or gets pasted; temporary audio is removed. Quit during
  an API meeting and verify the same cleanup.
- [ ] Select a built-in model and disconnect networking. It still runs locally;
  neither saved connections nor Keychain configuration trigger network requests.

## Updates

`./scripts/test-update.sh` checks a real update from an older build to a newer
one on this Mac. It builds the app, makes 0.0.1 and 0.0.2 copies with the
`org.betterwispr.app.updatetest` bundle identifier, and signs them the way
`release.sh` does, but without a timestamp or notarization. It packages 0.0.2
as a DMG and signs it with `sign_update --account betterwispr`, then serves an
appcast on `127.0.0.1`. The script installs 0.0.1 in a temporary folder and
points it at that appcast with the `SUFeedURL`, `SUEnableAutomaticChecks` and
`SUAutomaticallyUpdate` defaults. It waits until the app logs "Update ready to
install on quit", then quits the app. It passes when the installed bundle
reports 0.0.2 and passes `codesign --verify --deep --strict`. The app runs with
`CFFIXED_USER_HOME` set to a temporary folder, so it leaves your Application
Support data alone. The real `org.betterwispr.app` defaults and installed app
are never touched. On exit, the script removes the test defaults, caches,
launchd jobs and temporary files. If the shell cannot script Finder, the DMG
skips the window layout from `create-dmg.sh`, because Sparkle does not use it.
The script does not cover the permission prompt, the toast buttons, relaunch,
Gatekeeper or notarization.

- [ ] Settings shows the installed version under About. "Check for Updates…" in
  About and in the app menu opens Sparkle's update window and is disabled while
  a check is already running.
- [ ] Change both update toggles, quit and relaunch. Both keep their values, and
  "Download and install automatically" is disabled while automatic checks are off.
- [ ] Install an older signed release, publish a newer GitHub release with its
  `appcast.xml`, then check for updates. The older build downloads, verifies and
  installs the newer one and relaunches at the new version.
- [ ] With automatic installs off, leave the older build running in the
  background past a scheduled check while another app is active. A toast offers
  Update, the menu bar shows "Install BetterWispr" with the new version, and
  either one brings Sparkle's update window to the front.
- [ ] With automatic installs on, let a scheduled check download the update. A
  Restart toast and the menu bar item appear, and either one installs the update
  and relaunches at the new version.
- [ ] Turn off automatic checks and relaunch. A network monitor shows no request
  for the appcast until you choose "Check for Updates…".

## Meeting notes

Validation on 2026-10-08 for BYOK/subscription notes:
- `swift build`, `swift test` (61 tests, live-provider test disabled by default),
  and `./scripts/build-app.sh` passed. Added checks cover old settings/summary
  decoding, real CAF chunk writing and conversion through stubbed speech/notes HTTP,
  raw transcript persistence and export, malformed/failed/truncated responses,
  cancellation, CLI process timeout/large output/interactive replies, model catalog
  parsing and explicit selection persistence, long thoughts and echo filtering.
- `BETTERWISPR_LIVE_NOTES=1 swift test --filter liveNotesProvidersGenerateFromSyntheticMeeting`
  passed all three provider cases using synthetic text: signed-in Claude Code,
  signed-in Codex, and Ollama's OpenAI-compatible HTTP endpoint with `llama3.1:8b`.
  Requires both CLIs already signed in and that Ollama model already installed;
  this command never downloads models. A first local-API run exposed an invalid
  structured response; JSON-object output plus explicit string/array types in the
  prompt fixed the observed schema mismatches before the passing run.
- Native capture test: Parakeet v3 recorded microphone (Me) and synthetic playback
  through the system-audio tap (Them), stopped, and automatically generated a saved
  Ollama summary with decisions and an action item. Speaker audio was also picked
  up by the microphone; the new filter hid the matching Me segment after relaunch.
- The Models “Test notes model” button returned a real Claude summary. The saved
  test meeting was then updated with a synthetic QA thought and regenerated with
  Claude Code. This checks combined thoughts/transcript input, not recognition
  accuracy. No live cloud API key endpoint was exercised.
- Native model pickers showed all 12 Claude and 7 Codex models reported by the
  installed CLIs. Choosing Claude Sonnet and testing returned a summary labeled
  `claude-sonnet-5-5`; live tests also checked explicit default-model generation
  and summary provenance for both CLIs. Catalog counts depend on the CLI/account.
- After relaunching the final packaged app, the saved synthetic meeting regenerated
  with `Claude Code · claude-sonnet-5-5`. Its summary combined the spoken Friday
  launch/$500 budget with the personal QA sign-off thought. The selected model
  survived the relaunch and the summary footer showed the exact model ID.

Additional regression checks:
- [ ] Add a notes API connection using a complete chat-completions URL, custom
  model ID and key. Saving sends nothing; select it under Notes model and test.
  Rotate its key, change its URL, remove it and relaunch. Speech selection stays
  unchanged, keys stay in Keychain, and an edited active URL needs selection again.
- [ ] Add a notes API connection and pick each Provider preset. Name, URL and
  model ID fill in, a typed key clears, and Custom keeps the URL with an empty
  model ID. Save each with its provider's key, select it and test. Editing a
  saved connection shows no Provider menu.
- [ ] Select Claude Code or Codex, choose a discovered model or enter an exact ID,
  and test. Refresh the catalog and relaunch: the chosen ID should stay selected,
  and generated summaries should name it. Signed-out, missing/outdated CLI and subscription-limit failures should
  be actionable without exposing provider output or starting another provider.
- [ ] With Claude Code signed in with an API key or gateway, leave Allow any Claude
  Code sign-in off: notes and Ask report the switch and send nothing. Turn it on and
  the notes picker says Any sign-in while Ask and Cleanup say Subscription. Sends to
  shows the destination, and notes send nothing until you confirm it. Change the
  sign-in or add `ANTHROPIC_BASE_URL` to Claude Code's settings: Check again and the
  next notes run ask you to confirm again. Corrupt that settings file: notes and
  Medium cleanup send nothing. Medium dictation with this sign-in sends nothing and
  gets Light cleanup, and generated summaries name the destination. A request that
  reaches the spending limit reports it and keeps the meeting.
- [ ] Edit thoughts during summary generation. The completed summary should be
  marked for update until regenerated with the new text. Cancel generation and
  verify the previous summary remains intact with no late replacement.
- [ ] Take a call on speakers. Stay quiet while the other side talks, then
  answer while they are still talking. The transcript removes your microphone's
  copy of their words and keeps your answer; "Show repeated microphone audio"
  shows the original. Repeat a sentence of theirs a minute later; it stays.
- [ ] Say a sentence, pause for a second, and watch the "Me" entry appear within a
  few seconds, with the built-in microphone, AirPods and a USB microphone, in a
  quiet and a noisy room. Talking without a pause still adds an entry at least
  every 20 seconds.


UI validation on 2026-10-08: inspected the packaged native app in dark appearance
with a temporary synthetic meeting. Verified the meeting sidebar, separate
My thoughts / Transcript / Summary tabs, transcript search, the Parakeet v3
selection, and persisted thoughts and action-item edits. Removed the synthetic
meeting afterwards. `swift build`, all 40 Swift tests, and app packaging passed.
Live capture, summary generation, compact-window layout, and the OS checks below
were not exercised in this UI pass.

- [ ] Resize to the minimum window size; all three tabs and recording controls
  stay usable, and the current-note column hides instead of squeezing the list.
  Search notes, open a note, step with the arrows, and return with the back button.
- [ ] Select an installed model in the Notetaker settings menu, start a meeting, and
  confirm the header identifies that model. Missing models must require an
  explicit installation in Models; starting a meeting never downloads them.

- [ ] Close the dashboard and hover over the floating capsule. The meeting button
  appears in its own capsule beside the microphone, with "Start notetaker" on hover.
  Its chevron opens Meetings without starting a recording. Click the record icon: the
  meeting card docks on the right and recording starts. Move the pointer away: the
  single waveform/stop capsule stays visible and stops capture when clicked;
  the microphone and chevron are hidden throughout notetaker capture.
  The green outline appears only during notetaker recording, never during dictation
  or while the notetaker is still starting. While
  finishing or writing notes, a second meeting cannot be started. With an
  uninstalled model selected, the button opens Models with the download message.
- [ ] Start the first meeting on macOS 14.2 or later. macOS asks for system audio
  access with the `NSAudioCaptureUsageDescription` text. Allow it, play a video
  call or any audio, and confirm "Them" transcript entries appear and the Them meter moves.
- [ ] Deny system audio access, start a meeting and talk for 20 seconds. The
  banner shows the call audio hint, and Open Settings opens Screen & System
  Audio Recording. Me transcript entries still appear.
- [ ] Hold a call through headphones, then through the built-in speakers. With
  speakers, note how often the other side's words also appear as "Me" through
  the microphone. Record the result; do not assume either way.
- [ ] Start a meeting on the built-in microphone, then connect AirPods or another
  headset and choose it from the card menu mid-meeting. Both meters keep moving and new Me and Them entries keep
  appearing after the switch.
- [ ] With Microphone set to Automatic, connect and disconnect AirPods and a USB
  mic during a meeting. The card's microphone label follows the macOS default
  input each time, AirPods included, and Me entries keep appearing. Pick a
  specific mic from the card menu mid-meeting; capture switches to it without
  stopping the meeting.
- [ ] With Microphone set to Automatic and AirPods as the macOS input and
  output, play a video and dictate. The picker shows "Automatic" with the
  AirPods name, the waveform follows your voice, and playback drops to call
  quality only while recording and recovers after it stops. Choose the built-in
  microphone in Settings and repeat; the video keeps full sound quality.
- [ ] With Microphone set to Automatic and AirPods as the macOS input, start a
  meeting with the lid open, then close the lid on an external display. Me
  capture stays on the AirPods and keeps producing entries, before and after
  the lid opens again. Repeat during a dictation; speech from before and after
  closing the lid is transcribed.
- [ ] With the AirPods chosen in Settings, start dictation. Repeat immediately
  after connecting them and after an app starts/stops headset playback. The
  waveform moves and stopping produces a nonempty recording. Repeat with a USB microphone.
- [ ] During dictation, change the macOS default input between the built-in mic
  and a USB mic, then choose the AirPods in Settings and disconnect/reconnect
  the headset. Speech captured before
  and after each switch is retained at the correct speed. Repeat with the AirPods
  as the macOS default; Automatic records from the AirPods.
- [ ] During a meeting, repeat those switches and headset profile changes.
  "Me" capture resumes, earlier chunks remain, offsets stay ordered, and
  "Them" capture continues. Repeat with a specifically selected microphone.
- [ ] Stop or cancel immediately during a device switch in both dictation and
  meetings. No delayed retry reactivates the microphone or adds a stale result.
- [ ] Make every input unavailable during capture. Dictation reports a capture
  failure after its retries; meetings report the microphone issue and keep
  system audio running. Reconnecting an input resumes the meeting microphone.
- [ ] Choose a USB mic in Settings, unplug it, and dictate. Dictation uses
  Automatic; the picker shows the mic as "(not connected)". Plug it back in
  and it is used again without reselecting. Repeat with saved AirPods turned
  off and another Bluetooth headset as the macOS input; dictation records from
  that headset.
- [ ] The microphone list in Settings and in the card matches System Settings,
  Sound, Input, and never lists "CADefaultDeviceAggregate" or
  "BetterWispr Meeting Audio", including while a meeting is recording.
- [ ] With BetterWispr already running, join a Teams desktop call with the mic
  on. Dismiss the meeting prompt, leave the call, then start a second call
  without quitting either app. Check that the prompt appears once in each call.
- [ ] Meeting prompt position: with Top center chosen, join a Zoom call and a
  Google Meet call. "Meeting detected" appears top center below the menu bar
  and the notch, on the display holding the call window (try a second display
  and a full-screen call). After answering, the capsule returns to the bottom.
  Bottom center matches the earlier placement.
- [ ] Meeting prompt timeout: with 15, 30 and 60 seconds, the seconds left count
  down beside Start notetaker; at zero the prompt closes, nothing records and it
  doesn't return during that call, only after the app stops and starts a new
  one. With Never it stays until answered. VoiceOver reads "Closes in N seconds
  without recording", and with Reduce Motion on the digits change without
  animating.
- [ ] Start notetaker from the capsule and from the menu bar with another app
  focused. A card docks to the right edge of the current screen without stealing
  focus. The expand button opens the meeting in the dashboard and closes the
  card; deleting the meeting closes the card.
- [ ] Record a meeting of 30 minutes or more. The transcript keeps up within a
  few chunks, memory stays bounded, notes are written, and the meeting file
  reopens after relaunch.
- [ ] Quit BetterWispr from the menu bar mid-meeting. The meeting is kept with
  the segments transcribed so far and a duration, and no
  `betterwispr-meeting-*.caf` files remain in the temporary folder.
- [ ] With Apple Intelligence on, stop a meeting and confirm the summary, key
  points, decisions and action items. Ticking an action item survives relaunch.
  A title you typed before the notes were written is kept.
- [ ] With Apple Intelligence off or unsupported, stop a meeting. The transcript
  and notes are saved, and Generate summary is disabled with the reason shown.
- [ ] With Apple Intelligence, generate notes for a meeting of 10 or more parts.
  Notes are written for the whole meeting instead of "The model couldn't condense
  this meeting enough". The notes model picker beside Generate summary is
  disabled while any meeting is processing, and choosing another model there
  changes the model that writes the next summary.
- [ ] Start Notetaker from the dashboard. The card docks beside the call, and the
  dashboard stays on the list instead of showing the live transcript. Stop the
  meeting; the dashboard opens the finished note on its Summary tab.
- [ ] With Ollama running and a model pulled, choose it under Notes model in the
  Notetaker settings menu. Stop a meeting; the title and summary are written by
  that model. Embedding and cloud models are not listed. Quit Ollama and Generate
  summary says Ollama isn't running; Apple Intelligence is never used instead.
- [ ] Disconnect networking, then start, record, stop and summarize a meeting with
  an installed model. Everything works and a network monitor shows no requests.
- [ ] Back-to-back meetings: stop a meeting with speech in its last seconds and
  start the next one at once. The capsule offers the next call, the docked card
  switches to the new meeting, and the first meeting's row shows Transcribing,
  Finding speakers and then Writing summary. Its last words stay in its own
  transcript and never appear in the new one. The new meeting records and
  transcribes normally, and the dashboard does not jump to the first note while
  the new one records.
- [ ] Back-to-back meetings: cancel the new meeting while it says Preparing. The
  first meeting still finishes its transcript and notes. Repeat with Cancel on
  the first meeting's Writing summary step; the new meeting keeps recording.
- [ ] Back-to-back meetings: quit mid-overlap. Both meetings are kept with their
  durations and no `betterwispr-meeting-*.caf` files remain in the temporary
  folder.
- [ ] Open a meeting with a transcript and thoughts, choose Ask and ask about
  something said in it. The answer names the lines it used, "Answered with"
  shows the Ask model, and a question the meeting does not cover says so
  instead of inventing an answer.
- [ ] Click a transcript citation: the Transcript tab opens with that line
  tinted and scrolled into view, even with transcript search text entered.
  Click a My thoughts citation: My thoughts opens. Repeat in the docked card.
- [ ] On the Notetaker page, ask a question answered in an older meeting. The
  citation shows that meeting's title, and clicking it opens the meeting on the
  cited line. Go back; the question and answer are still there.
- [ ] Choose a different Ask provider in Models and in the Notetaker settings
  menu. Ask uses it while summaries keep the notes model; "Same as notes"
  follows the notes model again. Select a notes API connection for Ask, then
  remove it or change its URL; Ask returns to "Same as notes".
- [ ] With Summary language set to Same as meeting, record a meeting in German
  (Spoken language German, then again with Detect automatically) and let
  Apple Intelligence, the built-in model and one cloud provider write notes.
  The title, overview, key points, decisions and action items are in German.
- [ ] Choose French as Summary language in the Notetaker settings menu and
  generate a summary for a German meeting. The notes are in French. Choose a
  language Apple Intelligence doesn't support on this Mac: Models and the
  Generate summary card say so, and no English summary is written.
- [ ] Choose an unavailable Ask provider (Apple Intelligence off, or a CLI with
  no model). The Ask field is disabled with the reason, and no other provider
  is asked.
- [ ] Ask with a slow model, then press Cancel, go back to the list, or open
  another meeting before it answers. The request stops (no CLI process left, no
  late answer appears) and a new question can be asked.
- [ ] Back-to-back meetings: while the first meeting still shows Transcribing,
  Finding speakers or Writing summary, open it and choose Ask. The field reads
  "Ask about the transcript so far", the answer cites lines already shown, and
  the Ask tab stays open when the summary finishes. Ask on the Notetaker page
  during the overlap; lines from both meetings can be cited.
- [ ] Ask about one meeting and about all meetings, then quit and relaunch. Both
  threads come back with their citations and "Answered with" lines, and their
  citations still open the cited lines. A failed or cancelled question is gone.
- [ ] Press Clear on each thread. A confirmation appears, Clear empties only that
  thread, and it stays empty after a relaunch. Clear on a failed question with no
  saved answers removes it without asking.
- [ ] Quit, replace `~/Library/Application Support/BetterWispr/ask.json` with
  invalid JSON and relaunch. The Notetaker page says it couldn't be read, meetings
  still load, asking still works, and the file's bytes are unchanged after quit.
- [ ] Ask on the Notetaker page about two meetings, then delete one of them. The
  answers citing it disappear, and the others remain after a relaunch.
- [ ] While a meeting records for more than five minutes, open its Ask tab and
  press What did I miss?. The answer cites only lines from the last five
  minutes and no My thoughts. Within the first seconds, before any line, it says
  nothing was transcribed. The button is gone once recording stops.
- [ ] On the Notetaker page, set When to Today, Past 7 days and Past 30 days,
  and With to one invitee. Answers cite only matching meetings. A combination
  with no meetings shows "No meetings match these filters." and disables Ask.
  With no Calendar invitees in any meeting, the With menu is hidden.

### Calendar events

Automated tests cover choosing the event, video link detection, the invite text
given to the notes model, invitee names in the meeting's speech hints,
discarding a cancelled event meeting, and loading settings and meetings saved
before Calendar. None of them touches EventKit or the
permission prompt. Run these checks on a Mac whose Calendar app has at least an
iCloud or local calendar, a Google or Exchange account, a calendar shared with
you, and a subscribed calendar. Reset the permission first with
`tccutil reset Calendar org.betterwispr.app`.

- [ ] Launch the packaged app, finish onboarding and start and stop a meeting with
  Use Calendar off. macOS never asks for Calendar access, and Settings lists no
  calendars.
- [ ] Turn on Use Calendar in Settings. macOS asks once, with the
  `NSCalendarsFullAccessUsageDescription` text. Allow it. Every calendar that
  Calendar shows appears under its account, shared and subscribed calendars
  included, each switched on. The Calendar row under Permissions shows granted.
- [ ] Reset the permission, turn Use Calendar on and deny. The toggle turns back
  off, the Calendars pane of Privacy settings opens, and starting a meeting gives
  an untitled note as before. The Calendar row under Permissions opens the same pane.
  Allow BetterWispr there without quitting it, come back and turn Use Calendar on.
  The calendars appear without a relaunch.
- [ ] Grant access, then create a timed event starting in three minutes with two
  invitees and a Zoom link. Start a meeting. The note takes the event title, and
  the meeting header lists the invitees, without you and without rooms. Stop it.
  The written notes keep the event title. Record whether the summary names the
  invitees who spoke and leaves out those who did not; do not assume either way.
- [ ] Overlap that event with one without a video link that started later. The
  meeting takes the event with the Zoom link. Decline the Zoom event, or have its
  organizer cancel it, and start again. The meeting takes the other event.
- [ ] Turn off the event's calendar in Settings and start a meeting. The note is
  untitled and lists no one. Turn it back on and relaunch; the choice persists.
- [ ] Repeat the event check with an event on a shared calendar and on a
  subscribed calendar, then with an all-day event only. Shared and subscribed
  events name the note; the all-day event does not.
- [ ] Disconnect networking and start a meeting during an event already synced.
  The note still takes its title and invitees, and a network monitor shows no
  requests from BetterWispr.
- [ ] Start a meeting during an event and cancel it before anything is
  transcribed. The note is discarded, not kept with only the event title.
- [ ] Revoke access in System Settings while Use Calendar is on and switch back.
  The Permissions row shows Calendar as not granted, the calendar list is gone,
  the Use Calendar caption asks for access, and new meetings are untitled. Allow
  BetterWispr again in System Settings, leaving the toggle on, and switch back.
  The calendars return without a relaunch, and a new meeting takes the event.
- [ ] With access granted and every calendar on, click Start Notetaker during an
  event. The window keeps responding while the note starts. Double-click Start
  Notetaker; only one meeting starts.

### Connected apps

`MCPServerTests` drive `MCPServer.reply(to:)` with temporary folders. They cover
the handshake, the tool list, each tool, paging, date ranges, the refusal while
the setting is off or the workspace is unreadable, skipped meeting files and
protocol errors. `python3 scripts/mcp-smoke.py` runs the built bundle with
`--mcp` against a temporary home with one synthetic meeting and prints the
exchange. Neither one opens Settings or connects a real AI app. Use meetings you
are willing to send to that app's provider.

- [ ] In Settings > Meetings > Connected apps, the toggle is off on a new install and after
  updating from 0.1.5. Turn it on. The Claude Code, Claude Desktop and Cursor,
  and Other apps rows appear, each with the path of the running app. Each Copy
  button copies its snippet, and VoiceOver reads "Copy Claude Code setup".
- [ ] Run the copied `claude mcp add` line, start Claude Code in a different
  folder and run `/mcp`. betterwispr shows as connected with three tools. Ask for the last meeting's
  action items. Claude calls `list_meetings` and `get_meeting`, and the answer
  matches the meeting in BetterWispr.
- [ ] Add the copied snippet to Claude Desktop's config, keeping any servers
  already there, and restart it. Ask it to search meetings for a phrase said in
  one of them and to open the match. Repeat with Cursor's `~/.cursor/mcp.json`.
- [ ] Turn Connected apps off while Claude Desktop stays open. Its next tool call
  answers that Connected apps is off, without a restart. Turn it back on and the
  next call works.
- [ ] Ask about a meeting longer than an hour. The reply arrives in parts, and
  the app follows the continue offset to the end of the transcript.
- [ ] While an app is connected, record a meeting. BetterWispr keeps recording
  normally, and the new meeting appears in `list_meetings` once it is saved.
- [ ] Watch a network monitor while an app calls the tools. The `BetterWispr
  --mcp` process makes no connections.

## Usage telemetry check, 2026-12-21

`TelemetryTests` cover the queue bound and persistence, batch splitting, retry
and its limit, the bounded flush, the opt-out path, the install identifier, the
transport configuration and the redaction boundary. They never open a socket.
The app ships with no collector configured, so `NoOpTelemetryTransport` is
active and nothing leaves the Mac.

- [ ] Build the app with no telemetry keys. Settings > Privacy shows Share
  anonymous usage data on. Watch a network monitor through a launch, a dictation
  and a quit: the app makes no request, and no `telemetry-queue.json` appears in
  `~/Library/Application Support/BetterWispr/`.
- [ ] To watch a batch, set `POSTHOG_HOST` to a local HTTP echo server (loopback
  is allowed over http) and `POSTHOG_API_KEY` to a test value for the app process
  only, then dictate once and quit. The request goes to `<host>/batch/` with
  `api_key`, and a `batch` holding one `dictation_completed` entry whose
  properties name the duration and word-count buckets, the engine, the model ID,
  the app version, the macOS version, the architecture and `$geoip_disable:
  true`. It contains no transcript, path or prompt.
- [ ] With that collector stopped, queue three dictations and quit within two
  seconds. The queue file holds the events; start the app with the collector
  running and they arrive as one batch, without duplicates in the app's history.
- [ ] Turn Share anonymous usage data off while events are queued. The queue
  file is gone, the Keychain item `com.betterwispr.telemetry` (`install-id`) is
  gone, and no request is sent. Turn it on again and a new install ID appears in
  the next batch.
- [ ] Quit within two seconds of a dictation. The app leaves promptly and the
  unsent events stay queued for the next launch.

## Accuracy

- [ ] Follow [the corpus and scoring protocol](accuracy.md). Use consented natural
  speech and human references; do not use synthetic demo text as an app benchmark.
- [ ] Compare raw/normalized WER and CER, entity/number correctness, silence
  hallucinations, rejected speech and correction time on the same held-out clips.
- [ ] Separate language/accent/device groups and latency measurements. Record
  settings and model hashes; do not report another project's paper numbers as
  BetterWispr results.

## Capsule placement, 2026-12-21, version 0.1.6

Apple M4 Pro, macOS 27.3, debug build. `swift build`, `./scripts/build-app.sh`,
`python3 scripts/localization.py check` and `swift test --filter Capsule` ran.
The 33 capsule tests passed, including the placement geometry, panel-size,
inset, pill-offset, held-pill and workspace-key migration checks. A full
`swift test` run also fails 4 to 5 timing tests in `CapsuleTests`,
`LiveTranscriptionTests`, `SpeechTests`, `YTDLPTests` and `AskThreadTests`,
which is the same pattern already recorded above; those tests pass alone.

Checked against the built bundle on a 1512 x 982 display:

- The saved workspace keeps a placement written under the old `capsulePosition`
  key: a workspace file holding only `capsulePosition: bottomCenter` opened at
  bottom centre with the panel 440 x 240 at (536, 730). Settings writes the new
  `capsulePlacement` key.
- Each of the five previews in Settings moves the live capsule: bottom centre at
  (536, 730), bottom left at (16, 730), bottom right at (1056, 730), left edge at
  (0, 278) and right edge at (1192, 278), the side panels 320 x 460 and flush
  with the visible frame.
- A placement change glides. Sampling the panel origin every 12 ms from the
  built bundle: bottom centre to left edge ran 536,730 -> 593,643 -> 537,608 ->
  429,542 -> 336,485 -> 260,438 -> 0,278 over 1.12 s; right edge to bottom
  centre ran 1192,278 -> 1196,347 -> 1084,412 -> 974,476 -> 801,576 -> 536,730
  over 1.03 s. Both are monotone, with no off-screen frame and no streak across
  the display. The panel steps once while the pill keeps its place as the window
  resizes, then glides.
- A move between opposite edges (farther than 0.6 x the screen width) cross-fades
  instead of sliding: left edge to right edge held alpha 1.00, hid the panel,
  swapped the origin to 1192,278 and faded back in over ~120 ms. Before this
  change the same click slid the panel to x = -282 and streaked about 1,474
  points across the display.
- With the capsule docked on the left edge, an idle -> recording -> cancel cycle
  kept the panel at (0, 278) 320 x 460 throughout: one sample, no re-animated
  placement and no growth from the panel centre.
- The side card is a vertical layout, not a rotation: 196 points wide inside the
  320 x 460 panel, upright "Finish dictation", a vertical level meter, and the
  idle stack of mic, notetaker and menu reading top to bottom. Screenshots of
  both edges, idle and dictating, are on the pull request.
- With the capsule on the left edge, a dictation started from the mic control
  pasted "Docked on the left edge the capsule still" into a focused TextEdit
  document, and the cancel control showed "Transcript cancelled" with Undo.
- The right-click menu on a side placement opens with "Capsule position" and
  lists all five placements, checked on left edge.
- Not exercised: a second display, a Dock on the left or right edge, the notch
  on a built-in display, a full-screen app, VoiceOver reading the side capsules,
  and the placement animation with Reduce Motion enabled.

## Dictation translation

- [ ] In the Shortcuts dialog, add F5 under Push to talk and turn on Use the
  internal keyboard's microphone key, which appears with an F5 rule in either
  list. With standard function keys off, press the microphone key without Fn
  from TextEdit: holding it dictates and releasing it finishes. Verify automatic
  paste. Move F5 to Hands-free and repeat: the option stays on and the same
  press now toggles. Moving F5 out of both lists, or resetting the dialog, turns
  the option off and restores the key. Turn the
  option off and verify that the same key opens Apple Dictation when configured
  to do so. Repeat with an unrelated keyboard remapping, then with a conflicting
  mapping. Check that the unrelated rule survives and the conflict is refused.
  Quit normally with the option enabled. The key should open Apple Dictation
  while BetterWispr is closed, and work in BetterWispr again after relaunch.
  After a forced quit with the option active, reopen BetterWispr and verify
  the key returns to Apple until manually enabled again. Turn the option off,
  quit, and verify it stays off on the next launch.

- [ ] From the menu bar, choose English for the next dictation. Focus an editor,
  dictate in French with Parakeet, and verify the live preview remains French.
  Stop and verify English is pasted and History can copy the French source.
  The next dictation should use the normal delivery path.
- [ ] Start a longer dictation. After the first sentence, turn on translation
  with the globe and choose a target in the language menu. Finish speaking and
  verify both sentences are translated. Start another dictation and verify that
  the target is remembered and translation starts off. Repeat in hold and toggle
  modes, including releasing the shortcut with the language menu still open.
- [ ] In TextEdit, use hold mode with translation off. While holding ⌥ Space,
  dictate, open the language list, and move the highlight with the arrow keys.
  Release ⌥ Space without closing the list. Verify it closes, the dictation
  stops, and the original text is pasted with Accessibility enabled. Type `X`
  without clicking again; it should appear at the cursor in TextEdit even if
  Accessibility is off and BetterWispr could only copy the dictated text.
- [ ] With a custom Cancel shortcut configured, open the language list during
  dictation. Escape should close only the list. Reopen it and press the custom
  shortcut: the recording should cancel and releasing ⌥ Space should paste
  nothing. In toggle mode, also switch to another app with the list open and
  verify the list closes without pulling keyboard focus back to BetterWispr.
- [ ] With spoken translation commands on, dictate “Dans le mail écris traduis
  en anglais et ajoute le lien”. The text should be transcribed as one ordinary
  sentence. Try “Traduis en anglais. Le build est prêt.” with the switch on and
  off. With it on, the command should be recognized if the speech engine
  punctuates the opening clause.
- [ ] With Ollama chosen as the translation provider, translate a dictation
  and verify no confirmation appears: Ollama runs on this Mac.
- [ ] For a remote translation provider, decline the confirmation. The original
  dictation should still be pasted, and History should list it without a
  translation. Translate again and let it fail (for example with the provider
  unreachable) to check that the card offers Copy original and Retry
  translation. During a new translation, press Escape and verify a late reply
  never appears in History, the clipboard or the editor.
- [ ] Change the focused field while translating. Verify the result is copied
  for manual paste. With Send after paste on, verify a translation in the
  original field is pasted for review without sending it.

## Capsule drag and placement

Manual checks, not run unless a result is recorded here.

- [ ] Rest the pointer on the pill, drag it, and confirm four marked places appear with the nearest one lit.
- [ ] Drop on each of top, bottom, left and right; relaunch and confirm the place is kept.
- [ ] Drag starting on the microphone button and confirm no dictation starts.
- [ ] Sweep the pointer past the resting pill and click beside it; the capsule stays closed and the click reaches the app.
- [ ] At the top, confirm toasts appear below the capsule. Repeat on a second display and with a notch.
- [ ] On the left and right edges, speak and confirm the level meter moves across the card.

# Privacy

BetterWispr can send anonymous usage counts so we know which features work and
where dictation and meeting notes break. This page lists exactly what is sent,
what is never sent, how long it is kept and how to turn it off.

## Status of this build

The app ships with no PostHog project key configured, so the no-op transport is
active and nothing leaves your Mac. When a key and host are supplied, PostHog
receives only what is described below. You can turn the switch off at any time
in **Settings › Privacy**.

## Where it goes

Batches are posted to PostHog, a product analytics service, at
`<host>/batch/`. Each batch carries the project API key, one entry per event, and
the install identifier as PostHog's `distinct_id`. The API key ships with the
app, not in your account, and is never written to disk.

Location is not collected. Every event sets `$geoip_disable` to true, so PostHog
does not turn your IP address into a city or country. PostHog still receives the
connecting IP address to accept the request; the project's data settings keep it
out of reports.

## What is sent

One switch, **Settings › Privacy › Share anonymous usage data**, is on by default.
When it is on and a collector is configured, BetterWispr sends these events:

| Event | Properties |
| --- | --- |
| App launched | App version, macOS version, CPU family (arm64 or x86_64) |
| Dictation completed | Recording duration bucket, word-count bucket, speech engine (`apple`, `whisperKit`, `parakeet`, `cohere`, `codex` or `api`), model ID, whether formatting ran |
| Transcription failed | An error code such as `model_unavailable`, `rate_limited` or `network` |
| Model installed or uninstalled | Model ID |
| Meeting notes started | Speech engine and model ID |
| Meeting notes stopped | Recording duration bucket |
| Setting changed | The setting's name and the option chosen, such as `cleanup` = `medium` |
| Onboarding step reached | The step number |

Buckets are coarse on purpose:

- Duration: under 5 seconds, 5–30 seconds, 30 seconds–2 minutes, 2–10 minutes,
  over 10 minutes.
- Word count: none, 1–10, 11–50, 51–200, over 200.

Every batch also carries a random install identifier, described below, and the
same app version, macOS version and CPU family as the launch event.

## What is never sent

- Transcripts, either raw or corrected, in any form.
- Audio, recordings, or anything about the microphone signal.
- Clipboard contents.
- Window titles, on-screen text, or the names or bundle IDs of other apps.
- File paths, file names or URLs.
- Meeting content, meeting titles, calendar events, speaker names or notes.
- Prompts, styling examples, vocabulary entries, or anything you typed.
- API keys, connection endpoints, Codex credentials or Keychain values.
- Account, email, name, hostname or hardware serial number.

Properties are limited to a fixed list of keys, and every identifier that
leaves the app is cut to the shape of an identifier. There is no free-text field
in the payload, so a transcript or prompt has no way to be sent.

BetterWispr has no crash-reporting SDK, no third-party analytics SDK and no
third-party trackers.

## Install identifier

The first event gets a random UUID generated on your Mac, stored in the macOS
Keychain next to the app's other secrets. It is not derived from your account,
your email, your hostname or any hardware serial, and it is only used to count
distinct installs and trends, not to follow one person across products. Turning
telemetry off deletes it, and turning it back on creates a new one.

## Retention

- On your Mac: unsent events wait in a queue file readable only by your macOS
  user, holding at most 500 events. Sending removes each batch once the
  collector acknowledges it. Turning telemetry off deletes the whole queue.
- At PostHog: events are kept for 90 days, set as the project's event retention,
  and then deleted. Reports are built from aggregated counts.

## Turning it off

Turn off **Share anonymous usage data** in **Settings › Privacy**. That stops
every send immediately, deletes queued events and removes the install
identifier. The app keeps working exactly the same. Turning telemetry off is
never punished with fewer features, and it is never used as a fallback for a
failed local feature.

## What we do with it

Counts of launches, dictations, failures, model installs and feature switches
tell us which platform versions break, which speech models fail in the field and
which settings people change or abandon. We do not sell this data, do not run
advertising and do not build profiles.

## Questions

Open an issue at <https://github.com/opennookorg/betterwispr/issues>.

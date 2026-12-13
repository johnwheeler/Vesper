# How Vesper 0.3 works

## From a project to a note

`Composition` is a value model. It has no dependencies on SwiftUI, Core Audio or a plug-in format. Each project has one master phrase A, a dictionary of phrases and an ordered list of arrangement cards. Two cards can reference the same phrase. A linked phrase overlays individual harmony, control, lane, clip and cell fields on A. Detaching it materializes the inherited values. Card identity stays stable when cards move.

Each track has a persistent numeric slot and a musical role. The role defines the generator and available lanes. A strip stores its own name, optional instrument descriptor and opaque state, MIDI mapping, mix, inserts, groove and seed stream. Reordering changes the displayed order and MIDI track order while the slots stay put. A duplicate gets a fresh slot and insert UUIDs. The copy retains its musical seed and initially agrees with its source, then edits and plug-in instances diverge independently.

Only drums have five lanes. Each other role has one lane. A chord or Free MIDI onset can contain up to eight distinct pitches. A voice within an event is addressed by lane, bar, nominal sixteenth and voice index. The timing grid has 960 ticks per quarter note.

## Resolution and links

The resolver computes effective harmony first, then drum and chord donors, then their dependents. This order is independent of the displayed rack. A bar’s cache key includes its musical inputs, donor rhythm, voicing source, feel and any relevant previous motif or next chord. Mutes are applied after resolution so a silent kit can drive another part.

Kick interlock starts from the authored bass mask each time. Uncontested and pinned positions are reserved before collisions are moved to the next available step with at most one wrap. Impossible attacks are reported. Borrowed rhythms use the chosen drum track. Deleting a drum source materializes dependent pulses in each phrase. An arpeggiator can use the current harmony or the step-level voicing of one Chords track. It anticipates the first voicing in a bar and uses harmony if the source bar is empty or the source is removed.

A rhythm lock stores the heard mask. Pitch and expression locks retain their resolved fields. An explicit relative pitch pin follows its chord. Short-lived holds preserve the sound at unlock until the next composition edit. Continuous pattern changes fit the stored pitch sequence to new onsets. Disjoint selections keep intervening notes in place. The editor uses per-field pins for hand edits.

A tie is stored on its start step as the number of additional bars. A zero overrides an inherited tie. The resolver leaves the authored hits editable and calculates the active span in a forward pass. The timing pass suppresses later attacks in the lane and extends each sounding voice at the start step through the final bar. A deliberately early subsequent attack can shorten that boundary. Linked arpeggios read the sustained voicing. Playback, MIDI and WAV consume the same resolved events.

## Groove, variation and arrangement

The transport defines global sixteenth swing. A track can inherit it or run its own eighth or sixteenth swing. Eighth swing stretches both sixteenths inside the first eighth and shortens both inside the second. Each template provides timing and velocity offsets. Strength scales the template, and Nudge adds a constant track displacement.

Humanization uses separate triangular draws for timing, velocity and gate. The stream is keyed by project seed, musical lineage, strip seed, lane, bar, step and the saved performance seed. A repeatable take index is added for song occurrences with **Vary each song repeat** enabled. Resolved attack times are clamped to the phrase, ordered and given positive gates. MIDI and the audio scheduler consume the same timeline. A phrase loop uses the same take on every pass.

`Explorer` takes a snapshot, revision and explicit sets of bars and steps. Its generator, dimension, bank and amount define the candidate set. Each preview is a sparse patch plus its resolved events. The browser suppresses unchanged and already presented fingerprints, tracks choices by bank and uses a separate cache for each variation amount. Returning to an earlier bank regenerates it deterministically. A constrained selection can have fewer than eight useful choices. The contextual loop spans the selected range even when edits apply to disjoint bars.

A commit records one project snapshot in a 256-entry undo history. The audio thread never mutates the project. Undo preserves current monitor settings where tracks still exist. Plug-in state is captured before graph edits and file writes.

## Rendering

`StudioHost` converts a timeline to an immutable C++ plan on the control side. A latest-request mailbox hands it to the audio thread. During playback a phase-preserving switch can occur on the next sixteenth, including inside a hardware buffer. The renderer reconciles notes at the boundary, keeps a fractional clock anchor across wraps and retires old plans off the render thread.

`StudioAudio` preallocates stereo channel blocks, sidechain taps, delay buffers and insert storage while the output is stopped. The callback consumes the current plan and atomic control updates. The host performs no file I/O or plug-in loading in the render loop. Plug-ins run in process and control their own resource use.

Keyboard audition uses a separate monophonic MIDI command on the selected instrument. Moving to a new key releases the previous one. The timeline and preview coordinate ownership of the same pitch so releasing a preview leaves a sustained timeline key sounding. Quick taps have a minimum duration, focus loss ends the preview and a 15-second ceiling handles a lost release. Applying a pitch edits the composition in one undoable operation. Mapping a non-drum track to a kit materializes its rhythm in the selected lane in each section while retaining the channel identity and processing chain.

The path is instrument → ordered inserts → fader and pan → direct mix and two post-fader sends → return inserts and faders → master inserts → master fader. There is no master saturation or limiter. A peak latch drives the overload indicator. Returns with no available inserts are silent. A bypassed but loaded insert passes dry audio.

For sidechains, Vesper renders all instruments first, then copies only the requested sources into pre-insert taps. It processes each channel’s inserts in a second pass. A track can therefore trigger an earlier track, a later track, a return or Master. Reciprocal detector routes cannot feed back because no insert output ever reaches a tap. Channel mute, solo, pan and faders come after the tap. A musical section mute prevents note generation. An AU uses input element 1. A VST3 uses its first auxiliary audio input. Mono inputs receive a downmix. Missing sources are cleared when their tracks are deleted.

Vesper measures reported plug-in delay after graph changes and checks it again when starting from stopped. Fixed stereo buffers align each insert’s dry branch, all tracks before the send split and the direct and return branches before the master. The sum of the slowest track, slowest return and master delay is trimmed from the start of a WAV render. When detector inputs are connected, the host aligns the instrument outputs before capturing the taps. Each detector also receives the delay contributed by upstream inserts, including the paths to returns and Master.

## Plug-ins

Each instrument is keyed by track slot and each insert by UUID. The host discovers Audio Units by component description and VST3 plug-ins from local bundle metadata. Both formats share the processing order, mixer, state storage, delay compensation and editor lifecycle. Scanning runs off the audio thread. Loading and closing a plug-in uses the control thread. A rejected replacement leaves the prior project in place.

- **Audio Units** use native stereo `aumu` instruments and `aufx` or `aumf` effects. The host supplies MIDI, transport callbacks, a stereo pull callback for effects, document property lists and a native or generic editor.
- **VST3** uses a native C++ bridge. A saved identity includes the bundle identifier, bundle filename and advertised class ID when present. Only a match in the standard system or user VST3 folder can be instantiated. Bundles without a category use an unambiguous same-name AU classification where possible. Other bundles are visible in both lists and checked on selection. Components receive note events with sample offsets, tempo and transport context. Edits travel through preallocated parameter queues. Processor and controller streams are saved separately within one opaque payload. The native editor attaches to an NSView, with a normalized parameter panel as fallback.

An empty or unavailable instrument produces silence. Unavailable inserts are skipped. Their descriptors and state are retained for later recall. WAV export reports unavailable plug-ins and rejects a timeline where every active MIDI track lacks an instrument.

## Files and delivery

`ProjectFile` accepts format 3 and generator 2. Validation checks identifiers, relationship targets, roles, mixer ranges, unique inserts, sidechain source IDs, ties, harmony, MIDI ranges and arrangement lengths before replacing the active document. Project writes are atomic.

Type 1 MIDI contains a conductor and one named track per strip, with port metadata where needed. WAV uses a separate offline graph at 48 kHz. It settles mixer ramps, submits the non-looping timeline, renders constant-size blocks and trims the exact reported processing delay, renders the selected tail and writes stereo 24-bit PCM. A tail ends with a 25 ms fade. The temporary file replaces the destination only after a successful render. Cancelled or failed renders leave the old file intact.

The debug app can run controller checks and capture its own window. The release product excludes those entry points. Test fixtures and installed plug-in probes belong to the test and Lab targets.

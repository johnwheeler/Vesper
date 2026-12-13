# Vesper 0.3 verification

The checks below ran on an Apple M2 Ultra, macOS 27.2.1, using the toolchain in [Build](Build.md). Test projects were generated in temporary directories. The application starts empty. The screenshots illustrate editing with local test inputs. See the [test commands](Build.md#optional-plug-in-checks) to reproduce the audio checks.

## Functional results

| Check | Result |
|---|---|
| Swift release suite | 78 tests passed, including timing, deterministic generation, linked variations, locks, track conversion, effects, preview ownership, ties, cancellation and file validation. |
| MIDI round trip | Apple MusicSequence and a separate standard-library parser read a 12-bar, three-section file with 391 notes, 6 tracks and 46,080 ticks. A separate tied-chord test counted one note pair per pitch across four bars. |
| Native window and document checks | A double-click event on the title bar filled a 2,560 × 1,410 visible desktop. A second event restored the same 1,200 × 797 frame and origin. The app opened a new-format project via Launch Services and located its guide. |
| Controller interactions | Verified an empty launch, a three-bar chord, untie from a continuation, undo, preview and cancel with no edit, conversion from Bass to Closed hat, inserts on all bus types, sidechain selection, undo, redo and source removal. |
| Real-time event trace | At 120 BPM and 48 kHz a three-bar sustain sent one note-on at frame 0 and its first note-off at frame 288,000. Rapid changes, lost releases and an audition overlapping a playback key ended with no stuck notes. |
| Dry signal and file protection | A dry master retained linear gain above full scale, the peak latch fired, empty returns contributed no audio and unloaded instruments were silent. Missing plug-ins and cancellation left an existing WAV intact. |

## Plug-in checks

- Instrument audition checked Addictive Drums 2 as an Audio Unit and VST3. MIDI notes 36, 38, 42, 44, 46, 49 and 60 all produced output while stopped. A Bass pattern retained its onset mask and played back with the selected Closed hat mapping.
- Sidechains used Trackspacer 2.5 in both formats. A muted, zero-gain trigger changed track RMS from 0.05962 to 0.02658. A silent target produced zero leakage. Both returns and Master responded. Changing the order of the tracks preserved the result. Inserting bypassed plug-ins with reported delay left the compensated track, return and master WAV comparisons identical in the measured channel.
- Audio Unit exercised state, recall and a silenced hardware callback with TAL U-No-LX-V2. Apple plug-ins covered AU filters, AUReverb2, AUPeakLimiter, wet mix, bypass and delay compensation. Third-party inserts combined TAL-Chorus-LX and ValhallaSupermassive with Apple components.
- Mixed formats verified AU and VST3 input and effect combinations, duplicate and reordered inserts, state restoration, a stereo render and a silenced run on the output clock. The live run counted 340 note-ons and 340 note-offs with zero render errors, gaps or late callbacks.

## Playback stress checks

Six independent AU sampler instances ran on the system output clock at 44,100 Hz with a 512-frame device buffer. The diagnostic sink measured the final mix and then silenced it. Five parts changed during the run. A sixth held a four-bar reference note because musical rests in the original test grid made a silence detector ambiguous. Both runs included tempo and selection changes, bursts of requests, rotating mutes and a stop or panic check.

| Internal slice | Elapsed | Engine blocks | On / off | P95 selection preparation | Maximum callback | Longest silence |
|---|---|---|---|---|---|---|
| 128 frames | 61.31 s | 21,100 | 1,638 / 1,638 | 0.072 ms | 0.967 ms | 0.02 ms |
| 256 frames | 61.45 s | 10,576 | 1,592 / 1,592 | 0.068 ms | 0.874 ms | 0.02 ms |

Both runs reported zero discontinuities, render errors, late callbacks, unresolved final requests or active notes at shutdown. Preparation time excludes musical quantization, plug-in delay and hardware buffering. Results depend on the chosen instrument and Mac.

## Scope

Checks used the plug-ins listed above and in-process stereo hosting. They do not certify every installed component, hardware device or third-party preset. The window test used AppKit hit testing and synthesized double-click events inside the diagnostic build. The real-time tests measured digital signals with the test bus silenced. See [Limitations](Limitations.md) for the format and routing boundaries.

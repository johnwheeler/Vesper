# Vesper 0.3

A macOS phrase editor for writing parts, trying alternatives and arranging a song with your own Audio Units and VST3 plug-ins. The app starts with an empty eight-bar phrase and five MIDI tracks. There are no bundled instruments, processors, demo songs or sample libraries. The stereo master starts dry.

![The selected bass channel, its instrument, a sidechained Trackspacer insert and the score](Documentation/Screens/Channel.png)

## Build and run

Use an Apple silicon Mac with macOS 26 or later and Xcode 26. The app builds from source with Swift Package Manager.

```sh
git clone https://github.com/johnwheeler/Vesper.git
cd Vesper
Scripts/build.sh release
open dist/0.3/Vesper.app
```

Run `Scripts/test.sh` for the offline test suite. See [Build and test](Documentation/Build.md) for toolchain details and optional plug-in checks.

**This version reads project format 3 only.** Save new work in a new file. There is no conversion of older projects.

## First notes

1. Click a track name or a bar. The left channel strip follows your selection. Click **Add instrument**, choose Audio Units or VST3, then search for a plug-in. Click the loaded slot to open its editor or the arrow to change or remove it.
2. Click one of the starter rhythms in the track row, or select bars and choose **Pattern**. Press **Space** to start or stop. Tracks marked **MIDI only** stay silent until you load an instrument. You can export their notes at any time.
3. Click a step number to select without painting. Press **N** or click **Keyboard**. Click and drag across the piano or use its labelled computer keys. Z and X move by octaves. The left and right arrows audition one semitone at a time. The MIDI number is independent of the octave labels used by a plug-in.
4. Choose **Step** to set the selection, **Bar hits** to replace each hit in the selected bars with one note, or **Drum lane** to set a kit mapping. Click **Apply** or press Return. Esc cancels the note edit. Changing the instrument is a separate action.

### Turn Bass into a hi-hat

Keep the Bass pattern, load your kit in the Bass channel strip, press **N** and audition the kit. MIDI 42 is a useful starting point for a closed hat. Choose **Drum lane → Closed hat → Apply**. Vesper changes the role to Drums and moves the rhythm in each section onto the chosen lane, preserving the instrument, inserts, fader, pan and sends. Command-Z undoes the conversion.

On an existing drum track, click the number beside any lane to audition its mapping. Individual pitch overrides take precedence over the lane mapping. If the same kit is used for several lanes, each lane shares the instrument, inserts and channel controls.

![Auditioning a hi-hat through an installed drum kit](Documentation/Screens/Keyboard.png)

## Hold a note across bar lines

On a melodic track, choose **Hold** or **Sustained** for a downbeat attack, or use any existing pattern. Click the first bar and Shift-click the last bar in that row. Optionally click a step number to start on a specific attack. Press **T** or click **Tie**.

Vesper holds that note or chord until the end of the last bar, without striking it again when the harmony changes. A single bar selection extends through the next bar. Use the arrow beside **Tie** to choose an end explicitly. The link glyph and dimmed steps show the span. **Untie** from any covered bar restores the underlying hits. Ties stay inside the current phrase. A plucked instrument or one-shot sample may decay even when its MIDI note stays held.

![A sustained chord across three bars](Documentation/Screens/Tie.png)

## Plug-ins and sidechains

- **Add effect** appends a plug-in to the channel. Use the power button to bypass, the name to open the plug-in, or the sliders for wet mix, reordering and removal. You can also right-click an insert.
- **Sidechain** appears below effects with a compatible auxiliary input. Choose the source track. For kick-driven ducking, put a compressor on the bass and choose a dedicated kick track. Enable external input in the compressor if required. The source is the whole instrument signal, before inserts, sends, pan, fader, mute and solo. Silence its pattern in a section to stop triggering there.
- **A**, **B** and **Master** open their inserts from the strip. To share a reverb, insert your own on A, set its internal mix fully wet and raise Send A. An empty return is silent. Bypassing a loaded return effect can pass the dry signal. Mute the return to silence it.
- **M** opens the full mixer for comparing channels. Watch the master meter. A red peak indicates overload. Reduce the level or add your own dynamics processor.

## Write and arrange

| Action | How |
|---|---|
| Select a range or separate items | Shift-click or Command-click bars or step numbers. Drag over steps to paint. |
| Change a note by hand | Select its number and press N. On Free MIDI the small inline piano writes immediately. Use Chord to stack pitches. |
| Shape a performance | Press G for groove, swing, timing, gate and velocity variation. Reroll changes the performance seed. |
| Explore alternatives | Pick a dimension and press E. Try 1–8, hold 0 to compare, R for another bank, Return to keep, Esc to cancel. L locks a dimension in the editor. |
| Add or duplicate | Command-T adds a track. Command-D duplicates the selected track. Choose a role independently of the instrument. |
| Arrange sections | V creates a linked variation. The + beside the cards repeats existing material. Drag cards to reorder and use each card’s menu to set repeats. Choose Song to play the arrangement. |
| Resize the window | Double-click empty space along the top bar to fill the available desktop. Double-click again to restore the previous frame. |

## Save and export

Command-S saves a `.vesper` project including the plug-in references, states, note edits and sidechain routes. Save explicitly. Command-B renders the song to a stereo 48 kHz, 24-bit WAV. The File menu also exports a phrase or a Type 1 MIDI file. MIDI includes tracks without instruments. WAV uses the loaded mix. A missing instrument stays silent and missing inserts are skipped during playback. Resolve unavailable plug-ins before rendering WAV.

Open **Help → Vesper Quick Start** for the printable guide. See [Limits](Documentation/Limitations.md), [Engine](Documentation/Architecture.md) and [Verification](Documentation/Verification.md) for details.

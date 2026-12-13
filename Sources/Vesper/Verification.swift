#if DEBUG
    import SwiftUI
    import Composition

    extension Workbench {
        func documentCheck() async {
            for _ in 0..<80 {
                if url != nil || error != nil { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            let guide = Bundle.main.url(forResource: "Vesper Quick Start", withExtension: "pdf")
            if let url, let guide, project.songBars == 12, Timeline.song(project).length == 46080,
                project.arrangement.map(\.phrase) == ["A", "B", "A"] && !dirty
            {
                print("Document open passed", url.lastPathComponent, guide.lastPathComponent)
            } else {
                print("Document open failed", project.name, project.songBars, error ?? "No error")
            }
            NSApp.terminate(nil)
        }
        private func testGrid(length: Int = 4, expanded: Bool = false) -> Project {
            var p = Project(length: length, seed: 33)
            for t in Track.starter {
                let pattern = StartPattern.choices(t)[0]
                for lane in t.lanes {
                    for bar in p.bars { p.phrases["A"]![lane, bar].pattern = pattern.steps(lane) }
                }
            }
            p.phrases["A"]![.bass].rhythm = .interlock
            p.phrases["A"]![.bass].drumSource = Track.drums.id
            p.phrases["A"]!.harmony[0] = Harmony(Chord(50, .min9))
            p.phrases["A"]!.harmony[3] = Harmony(Chord(48, .seventh))
            p.phrases["A"]![.lead, 0].sequence = [62, 65, 69, 72, 69].map { .absolute([$0]) }
            if expanded {
                _ = p.duplicateTrack(.lead)
                _ = p.addTrack(.notes)
            }
            return p
        }
    }
#endif

#if DEBUG
    @preconcurrency import ScreenCaptureKit

    extension Workbench {
        func gallery() async {
            try? await Task.sleep(for: .milliseconds(800))
            guard let window else { return }
            let dir = diagnosticRoot.appending(path: ".build/gallery")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            func shot(_ name: String) async throws {
                try await Task.sleep(for: .milliseconds(330))
                let content = try await SCShareableContent.currentProcess
                guard let screen = content.windows.first(where: { $0.windowID == window.windowNumber }) else {
                    print("No app window available"); return
                }
                let filter = SCContentFilter(desktopIndependentWindow: screen)
                let cfg = SCStreamConfiguration()
                cfg.showsCursor = false; cfg.ignoreShadowsSingleWindow = true
                cfg.width = Int(screen.frame.width); cfg.height = Int(screen.frame.height)
                let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
                let rep = NSBitmapImageRep(cgImage: img)
                try rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: name + ".png"))
            }
            do {
                window.setContentSize(NSSize(width: 1440, height: 900))
                try await shot("launch")
                func ready() async throws {
                    for _ in 0..<600 {
                        if !loading { return }
                        try await Task.sleep(for: .milliseconds(15))
                    }
                    throw MusicError.blocked("Waiting for the plug-in")
                }
                var kitGrid = testGrid(length: 8)
                if let kit = UnitInfo.scan().first(where: { $0.shortName.contains("Addictive Drums 2") }) {
                    kitGrid[strip: .bass].sound = kit.sound
                }
                installProject(kitGrid, url: nil)
                try await ready()
                select(.bass, 0, extend: false, toggle: false)
                openKeys()
                keyboard?.destination = .drum(.closed)
                keyboard?.set(42)
                try await shot("keyboard")
                closeKeys()
                var side = testGrid(length: 8)
                let au = Sound(id: "61756D75:73616D70:6170706C", name: "Apple: AUSampler")
                side[strip: .bass].sound = au
                side[strip: .drums].sound = kitGrid[strip: .bass].sound ?? au
                side[strip: .drums].name = "Kick"
                for lane in Track.drums.lanes where lane != .kick { side.phrases["A"]![lane] = Part() }
                if let key = UnitInfo.scan(effects: true).first(where: { $0.shortName.contains("Trackspacer") }) {
                    var fx = Insert(plugin: key.sound)
                    fx.sidechain = Track.drums.id
                    side[strip: .bass].effects = [fx]
                }
                installProject(side, url: nil); try await ready()
                select(.bass, 0, extend: false, toggle: false)
                try await shot("channel")
                window.setContentSize(NSSize(width: 1150, height: 765))
                try await shot("key-small")
                window.setContentSize(NSSize(width: 1440, height: 900))
                installProject(testGrid(length: 8, expanded: true), url: nil)
                select(.chords, 0, extend: false, toggle: false); select(.chords, 2, extend: true, toggle: false)
                toggleTie(); notice = nil
                try await shot("tie")
                toggleTie(); notice = nil
                select(.lead, 0, extend: false, toggle: false); select(.lead, 2, toggle: true)
                inspect(.lead, 0, toggle: false); inspect(.lead, 6, toggle: true)
                try await shot("selection")
                steps = nil
                grooveTrack = .lead
                try await shot("groove")
                grooveTrack = nil
                openMixer(.track(.lead))
                play(at: 0)
                try await shot("mixer")
                mixer = .master
                try await shot("master")
                mixer = .returnA
                try await shot("return")
                stop(true); notice = nil
                mixer = nil
                select(project.tracks.last?.lane, 0, extend: false, toggle: false)
                try await shot("free")
                select(.lead, 0, extend: false, toggle: false); select(.lead, 2, toggle: true)
                explore(); chooseGenerator(.motif)
                try await shot("generator"); finish(false)
                window.setContentSize(NSSize(width: 1150, height: 765))
                select(.bass, 0, extend: false, toggle: false)
                try await shot("channel-small")
                openMixer(.track(.lead))
                try await shot("mixer-small")
                mixer = nil
                select(project.tracks.last?.lane, 0, extend: false, toggle: false)
                grooveTrack = track; try await shot("groove-small"); grooveTrack = nil
                try await shot("free-small")
                window.setContentSize(NSSize(width: 1440, height: 900))
                installProject(testGrid(), url: nil)
                select(.kick, 0, extend: false); try await shot("drums")
                select(nil, 3, extend: false); try await shot("harmony")
                select(nil, 0, extend: false); dim = .voicing; try await shot("voicing")
                select(.lead, 0, extend: false); try await shot("lead")
                steps = Positions(0...6); toggleLock(.pitch); try await shot("fragment")
                steps = nil; bars = Positions(project.bars); toggleLock(.rhythm)
                explore(); try await shot("alternatives"); finish(false)
                vary(); transform(.kick, half: false); transform(.lead, half: true)
                select(.bass, 0, extend: false); try await shot("bass")
                select(.arp, 0, extend: false); try await shot("arp")
                window.setContentSize(NSSize(width: 1150, height: 765))
                select(.lead, 0, extend: false); steps = Positions(0...14); try await shot("small")
                steps = nil; bars = Positions(project.bars); toggleLock(whole: true)
                explore(); try await shot("locked-small"); finish(false); undo(); notice = nil
                select(.chords, 0, extend: false); try await shot("chords")
                select(nil, 0, extend: false); try await shot("harmony-small")
                dim = .voicing
                modify("Test inversion") { $0.harmony[0] = Harmony(Chord(46, .maj9, inversion: 3, spread: true)) }
                try await shot("voicing-small")
                select(.kick, 0, extend: false); try await shot("drums-small")
                installProject(Project(name: "An eight-bar idea in F sharp minor", tonic: 6), url: nil)
                try await shot("new")
                window.setContentSize(NSSize(width: 1440, height: 900))
                installProject(testGrid(), url: nil)
                select(nil, 3, extend: false); explore()
                try await shot("audition")
                window.setContentSize(NSSize(width: 1150, height: 765))
                try await shot("audition-small")
                finish(false)
                window.setContentSize(NSSize(width: 1440, height: 900))
            } catch { print("Gallery error", error) }
            installProject(testGrid(), url: nil)
            NSApp.terminate(nil)
        }
    }
#endif
#if DEBUG
    import StudioHost
    extension Workbench {
        func integration() async {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: root) }
                try await Task.sleep(for: .milliseconds(600))
                precondition(
                    project.name == "Untitled" && !dirty && !song && resolved.events.isEmpty
                        && project.plugins.isEmpty)
                print("Blank launch with five silent MIDI tracks passed")
                try await titleBarCheck()
                installProject(Project(), url: nil)
                for t in project.tracks { select(t.lane, all: true); pattern(StartPattern.choices(t)[0]) }
                precondition(Set(resolved.events.map(\.track)).count == 5)
                print("Five parts from New passed")
                installProject(testGrid(), url: nil)
                func ready() async throws {
                    for _ in 0..<300 {
                        if comparison?.preparing != true && !loading { return }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    throw MusicError.blocked("Timeout preparing audition or loading plug-in.")
                }
                let original = resolved.events
                song = true; play(at: 3 * Double(barTicks))
                try await Task.sleep(for: .milliseconds(200))
                select(nil, 3, extend: false)
                explore(); try await ready()
                preview(1); preview(8); preview(2)
                try await Task.sleep(for: .milliseconds(350))
                precondition(audibleSlot == 2)
                hold(true)
                try await Task.sleep(for: .milliseconds(270))
                precondition(audibleSlot == 0)
                hold(false)
                try await Task.sleep(for: .milliseconds(270))
                precondition(audibleSlot == 2)
                switchBank(1); try await ready(); preview(4)
                switchBank(-1); try await ready()
                precondition(comparison?.selected == 2)
                let choice = display.events
                comparison?.amount = 0; prepareBank(); try await ready()
                precondition(comparison?.selected == 0 && display.events == original)
                comparison?.amount = 100; prepareBank(); try await ready()
                precondition(comparison?.selected == 2 && display.events == choice)
                mix { $0.rack[0].mute = true }
                let blockedSave = save()
                precondition(!blockedSave)
                modify("Should not edit") { $0.harmony[1] = nil }
                finish(false)
                precondition(
                    playing && song && project.rack[0].mute && history.count == 0 && resolved.events == original)
                stop(); song = false; mix { $0.rack[0].mute = false }
                print("Playing audition, bank back, monitor and cancellation passed")
                select(.lead, 0, extend: false)
                steps = Positions(0...6); toggleLock(.pitch)
                select(.lead); toggleLock(.rhythm); dim = .pitch
                explore(); try await ready()
                preview(3)
                let pitched = display.events
                finish(true)
                precondition(resolved.events == pitched)
                undo(); undo(true)
                precondition(
                    resolved.events == pitched && resolved[.lead, 0].hits.prefix(3).flatMap(\.notes) == [62, 65, 69])
                vary(); transform(.kick, half: false); transform(.lead, half: true)
                precondition(resolved[.lead, 1].hits.count == 3 && project.inherited("A")[.lead, 1].rhythmLocked)
                edit("Repeat A") { $0.arrangement.append(Section("A")) }
                chooseCard(0); modify("Parent chord") { $0.harmony[1] = Harmony(Chord(43, .min7)) }
                let timeline = Timeline.song(project)
                precondition(timeline.length == 46080 && project.resolve("B").chords[1].name == "Gm7")
                print("Pin, pitch, commit, undo, linked variation passed")
                let firstSection = project.arrangement[0].id
                moveCard(from: 0, to: 2)
                precondition(card == 2 && project.arrangement[card].id == firstSection)
                moveCard(from: 2, to: 0)
                precondition(card == 0 && project.arrangement[card].id == firstSection)
                changeScope(true)
                play(at: Double(project.ticks) - 200)
                try await Task.sleep(for: .milliseconds(300))
                precondition(clock.card == 1 && card == 1 && display.phrase.id == "B")
                select(nil, 3, extend: false)
                precondition(!followSong)
                explore(); preview(1); preview(8); preview(2)
                try await ready()
                try await Task.sleep(for: .milliseconds(250))
                precondition(audibleSlot == 2)
                stop()
                let resumeAt = Double(project.ticks) + (comparison?.resumeTick ?? 0)
                finish(false)
                try await Task.sleep(for: .milliseconds(250))
                precondition(
                    playing && song && clock.card == 1 && clock.songTick >= resumeAt
                        && clock.songTick < resumeAt + 960)
                stop(); changeScope(false); chooseCard(0)
                print("Reorder, following playback and restoring a paused audition passed")
                let broken = root.appending(path: "Broken.vesper")
                try Data("bad JSON".utf8).write(to: broken)
                let state = project
                play(at: 0)
                try await Task.sleep(for: .milliseconds(250))
                let playingAt = audio.status.sampleTime
                load(broken)
                let message = error
                error = nil
                try await Task.sleep(for: .milliseconds(250))
                precondition(message != nil && state == project && playing && audio.status.sampleTime > playingAt)
                print("Rejected invalid document while playing:", message ?? "")
                stop()
                let path = root.appending(path: "Round trip.vesper")
                try ProjectFile.save(project, to: path)
                let copy = try ProjectFile.open(path)
                precondition(Timeline.song(copy).events == timeline.events)
                var missingCase = copy
                missingCase.rack[1].sound = Sound(
                    id: "aumu:12345678:DEADBEEF", name: "Missing test synth", state: Data([3, 14, 159]))
                installProject(missingCase, url: path)
                try await ready()
                precondition(missing.contains(.bass) && !rack.available(.bass))
                var fallback = project
                try rack.store(in: &fallback)
                try ProjectFile.save(fallback, to: path)
                let missingCopy = try ProjectFile.open(path)
                precondition(missingCopy.rack[1].sound == missingCase.rack[1].sound)
                print("Missing AU silence and payload preservation passed")
                installProject(testGrid(), url: nil)
                precondition(audio.status.renderErrors == 0)
                try await expandedIntegration(root: root)
                print("Integration passed")
                NSApp.terminate(nil)
            } catch {
                print(error)
                fatalError("Integration failed")
            }
        }
    }
#endif
#if DEBUG
    extension Workbench {
        func expandedIntegration(root: URL) async throws {
            func ready() async throws {
                for _ in 0..<1000 {
                    if comparison?.preparing != true && !loading { return }
                    try await Task.sleep(for: .milliseconds(10))
                }
                throw MusicError.blocked("Timed out in the mixer controller checks.")
            }
            installProject(testGrid(length: 8, expanded: true), url: nil)
            let initial = resolved
            select(.lead, 0, extend: false, toggle: false); select(.lead, 2, extend: false, toggle: true)
            inspect(.lead, 0, toggle: false); inspect(.lead, 6, toggle: true)
            precondition(bars == Positions([0, 2]) && steps == Positions([0, 6]))
            adjustEvent(.velocity, value: 81)
            for b in project.bars {
                for h in initial[.lead, b].hits {
                    if bars.contains(b) && steps!.contains(h.step) {
                        precondition(resolved[.lead, b][h.step]?.expression.velocity == 81)
                    } else {
                        precondition(resolved[.lead, b][h.step] == h)
                    }
                }
            }
            undo(); precondition(resolved == initial)
            inspect(.lead, 9, extend: true, toggle: false)
            precondition(steps == Positions(6...9))
            steps = nil
            select(.lead); dim = .pitch
            explore(); chooseGenerator(.motif); try await ready()
            let page = comparison!.bank.candidates.map(\.fingerprint)
            switchBank(1); try await ready()
            let more = comparison!.bank.candidates.map(\.fingerprint)
            precondition(!more.isEmpty && Set(page).isDisjoint(with: more))
            comparison?.amount = 40; prepareBank(); try await ready()
            comparison?.amount = 100; prepareBank(); try await ready()
            precondition(more == comparison!.bank.candidates.map(\.fingerprint))
            switchBank(-1); try await ready()
            precondition(page == comparison!.bank.candidates.map(\.fingerprint))
            finish(false)
            print("Sparse selections, generator pages, amount recall and Shift anchor passed")
            play(at: 0)
            try await Task.sleep(for: .milliseconds(260))
            let previous = audio.status.tick
            duplicateTrack(.lead)
            let second = project.tracks.first { $0.id == 7 }!
            precondition(track == second && resolved.parts[second.lane] == resolved.parts[.lead])
            try await Task.sleep(for: .milliseconds(225))
            precondition(playing && audio.status.tick > previous && audio.meter(second.id) == 0)
            moveTrack(second, by: 1)
            settings(second, name: "Echo part", role: .arp, sound: nil)
            let arp = project.tracks.first { $0.id == second.id }!
            precondition(arp.role == .arp && track == arp && project[strip: arp].sound == nil)
            setFeel(arp) {
                $0.grid = .eighth; $0.swing = 66.7; $0.timing = 22; $0.seed = 27
            }
            precondition(project.buses.allSatisfy { project[effects: $0].isEmpty })
            guard let info = UnitInfo.scan(effects: true).first(where: { $0.shortName == "AULowpass" })
            else { throw MusicError.blocked("No Apple stereo effect available.") }
            openMixer(.track(arp))
            let a = Insert(plugin: info.sound), b = Insert(plugin: info.sound)
            addEffect(a, to: .track(arp)); try await ready()
            addEffect(b, to: .track(arp)); try await ready()
            moveEffect(b.id, on: .track(arp), by: -1)
            precondition(project[strip: arp].effects.map(\.id) == [b.id, a.id])
            changeEffect(b.id, on: .track(arp)) { $0.bypass = true }
            precondition(project[strip: arp].effects[0].bypass)
            undo(); try await ready()
            precondition(!project[strip: arp].effects[0].bypass)
            removeEffect(b.id, from: .track(arp)); try await ready()
            removeEffect(a.id, from: .track(arp)); try await ready()
            for bus in [Bus.returnA, .returnB, .master] {
                openMixer(bus)
                let insert = Insert(plugin: info.sound)
                addEffect(insert, to: bus); try await ready()
                precondition(project[effects: bus].map(\.id) == [insert.id] && rack.effect(insert.id) != nil)
                removeEffect(insert.id, from: bus); try await ready()
                precondition(project[effects: bus].isEmpty && rack.effect(insert.id) == nil)
            }
            precondition(project.plugins.isEmpty && audio.latencyFrames == 0)
            print("Empty track, return and master chains and explicit plug-in add/remove passed")
            try await Task.sleep(for: .milliseconds(200))
            precondition(playing && audio.status.playing)
            removeTrack(arp)
            precondition(!project.tracks.contains(arp))
            undo(); precondition(project.tracks.contains(arp))
            stop(true); mixer = nil
            print("Live duplicate, role, mixer, effect reorder, removal and undo passed")
            var empty = Project(length: 4, seed: 38)
            empty.rack.removeAll()
            installProject(empty, url: nil)
            precondition(track == nil)
            addTrack(.notes, name: "Custom keys")
            let custom = track!
            select(custom.lane, 0, extend: false, toggle: false)
            inspect(custom.lane, 0, toggle: false); inspect(custom.lane, 5, toggle: true)
            for n in [59, 62, 66, 71] { enterNote(n, on: custom.lane, stack: true) }
            precondition(resolved[custom.lane, 0][5]?.notes == [59, 62, 66, 71])
            precondition(resolved[custom.lane, 1].hits.isEmpty)
            stop(true)
            addTrack(.drums, name: "Kit one", pattern: .four)
            let kit = track!
            addTrack(.drums, name: "Kit two", pattern: .garage)
            let other = track!
            let lead = custom.lane
            precondition(acceptLink("lane:" + Lane(other, .closed).key, to: lead))
            precondition(proposedDonor == other && proposedLink == .closed)
            openLinks = nil
            edit("Borrow other kit") { try $0.borrowRhythm(.closed, to: lead, in: "A", source: other) }
            let pulse = resolved[lead, 0].mask
            removeTrack(other)
            precondition(resolved[lead, 0].mask == pulse && project.tracks.contains(kit))
            print("Empty score, chord entry, separate drum donors and source removal passed")
            let fx = Insert(plugin: info.sound)
            addEffect(fx, to: .track(custom)); try await ready()
            precondition(rack.effect(fx.id) != nil && missingEffects.isEmpty)
            duplicateTrack(custom); try await ready()
            let clone = track!, secondID = project[strip: clone].effects[0].id
            precondition(
                clone != custom && rack.effect(secondID) != nil && rack.effect(secondID) !== rack.effect(fx.id))
            let trackURL = root.appending(path: "Rack.vesper")
            var out = project
            try rack.store(in: &out)
            try ProjectFile.save(out, to: trackURL)
            installProject(try ProjectFile.open(trackURL), url: trackURL)
            try await ready()
            precondition(rack.effect(fx.id) != nil && rack.effect(secondID) != nil && !dirty)
            removeEffect(fx.id, from: .track(custom)); try await ready()
            precondition(rack.effect(fx.id) == nil && rack.effect(secondID) != nil)
            undo(); try await ready()
            precondition(rack.effect(fx.id) != nil && rack.effect(secondID) != nil)
            var missingProject = out
            let absent = Insert(
                plugin: Sound(id: "61756678:DEADBEEF:12344321", name: "Missing FX", state: Data([1, 2, 3])))
            missingProject.masterEffects = [absent]
            installProject(missingProject, url: nil); try await ready()
            precondition(missingEffects.contains(absent.id))
            var saved = project
            try rack.store(in: &saved)
            precondition(saved.masterEffects[0] == absent)
            precondition(audio.status.renderErrors == 0)
            print("Independent effect copies, state recall, removal, undo and missing plug-in bypass passed")
            installProject(testGrid(), url: nil)
            select(.chords, 0, extend: false, toggle: false)
            select(.chords, 2, extend: true, toggle: false)
            let before = resolved
            toggleTie()
            precondition(currentTie?.lastBar == 2 && currentTie?.step == 2)
            let held = resolved.events.filter { $0.track == .chords && $0.bar <= 2 }
            precondition(
                held.count == before[.chords, 0].hits[0].notes.count && held.allSatisfy { $0.end == 3 * barTicks })
            select(.chords, 1, extend: false, toggle: false)
            toggleTie()
            precondition(resolved.events == before.events)
            undo(); precondition(currentTie?.lastBar == 2)
            undo(); precondition(resolved == before)
            print("Multi-bar chord, untie from a continuation and undo passed")
            select(.bass, 0, extend: false, toggle: false)
            let sampler = Sound(id: "61756D75:73616D70:6170706C", name: "Apple: AUSampler")
            changeInstrument(sampler, track: .bass)
            try await ready()
            precondition(rack.available(.bass) && !showMixer)
            let savedKeys = project
            openKeys()
            previewKey(42, hold: true)
            try await Task.sleep(for: .milliseconds(100))
            precondition(
                !playing && keyboard?.note == 42 && audio.status.active == 1 && audio.meter(Track.bass.id) > 0)
            closeKeys()
            try await Task.sleep(for: .milliseconds(100))
            precondition(project == savedKeys && audio.status.active == 0)
            openKeys()
            keyboard?.chooseDrum(.closed, project: project)
            previewKey(44); applyKeys()
            let mapped = Lane(Track(Track.bass.id, .drums), .closed)
            precondition(keyboard == nil && lane == mapped && project[strip: mapped.track].mapping[2] == 44)
            precondition(resolved[mapped, 0].mask == before[.bass, 0].mask && rack.available(mapped.track))
            precondition(resolved[mapped, 0].hits.allSatisfy { $0.notes == [44] })
            undo(); try await ready()
            precondition(track == .bass && rack.available(.bass) && resolved.events == before.events)
            print("Preview without edits, channel instrument, Bass to Closed hat and undo passed")
            if let available = UnitInfo.scan(effects: true).first(where: { $0.shortName.contains("Trackspacer") }) {
                let effect = Insert(plugin: available.sound)
                let target = Bus.track(.bass)
                addEffect(effect, to: target); try await ready()
                precondition(audio.supportsSidechain(target, index: 0) && !showMixer)
                route(effect.id, on: target, from: .drums); try await ready()
                precondition(project[effects: target][0].sidechain == Track.drums.id && !showMixer)
                undo(); try await ready()
                precondition(project[effects: target][0].sidechain == nil)
                undo(true); try await ready()
                precondition(project[effects: target][0].sidechain == Track.drums.id)
                removeTrack(.drums); try await ready()
                precondition(project[effects: target][0].sidechain == nil && rack.effect(effect.id) != nil)
                print("Sidechain source, undo, redo and source removal passed")
            }
            installProject(testGrid(), url: nil)
        }
    }
#endif

#if DEBUG
    extension Workbench {
        func titleBarCheck() async throws {
            guard let window, let screen = window.screen, let content = window.contentView else {
                throw MusicError.blocked("Missing app window")
            }
            let desktop = screen.visibleFrame
            let original = window.frame
            let test = NSRect(
                x: desktop.minX + 23, y: desktop.minY + 26, width: min(desktop.width - 48, 1200),
                height: min(desktop.height - 56, 780))
            window.setFrame(test, display: true)
            try await Task.sleep(for: .milliseconds(120))
            let before = window.frame
            func doubleClick() throws {
                let point = NSPoint(x: window.frame.width * 0.34, y: window.frame.height - 9)
                let container = content.superview ?? content
                let hit = container.hitTest(container.superview?.convert(point, from: nil) ?? point)
                print("Header at", point, "hit", String(describing: hit))
                guard let bar = hit as? TitleBarSurface.DragArea,
                    let event = NSEvent.mouseEvent(
                        with: .leftMouseDown, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil,
                        eventNumber: 1, clickCount: 2, pressure: 1)
                else { throw MusicError.blocked("No double-click surface at \(point)") }
                bar.mouseDown(with: event)
            }
            try doubleClick()
            try await Task.sleep(for: .milliseconds(460))
            print("Maximized frame", window.frame, desktop)
            precondition(window.frame.equalTo(desktop))
            try doubleClick()
            try await Task.sleep(for: .milliseconds(460))
            print("Restored frame", window.frame, before)
            precondition(window.frame.equalTo(before))
            window.setFrame(original, display: true)
            print("Title bar double-click maximize and exact restore passed")
        }
    }
#endif

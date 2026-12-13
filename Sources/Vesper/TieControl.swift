import SwiftUI
import Composition

extension Workbench {
    var currentTie: Tie? {
        guard let lane, let tie = resolved[lane, bar].tie else { return nil }
        if tie.bar == bar, let step, step < tie.step { return nil }
        return tie
    }

    func toggleTie(through requested: Int? = nil) {
        guard !blocked, let lane, !lane.isDrum else { status("Select a melodic track or chord to tie."); return }
        let tie = currentTie
        if tie == nil && requested == nil && !bars.isContiguous {
            status("Shift-click the last bar to make a continuous selection."); return
        }
        let start = tie?.bar ?? bar
        guard
            let hit = tie?.step ?? resolved[lane, start].hits.first(where: { steps?.contains($0.step) ?? true })?.step
        else {
            status("Choose a note in bar \(start + 1) to hold."); return
        }
        let end = requested ?? (tie == nil ? max(bars.upperBound, start + 1) : nil)
        anchorSelection()
        var p = project
        do {
            try p.setTie(in: id, lane: lane, bar: start, step: hit, through: end)
            guard p != project else { return }
            commit(end == nil ? "Untie bars" : "Tie bars", to: p)
            if let end {
                status("Holding step \(hit+1) from bar \(start+1) through bar \(end+1)")
            } else {
                status("Tie removed · Original hits restored")
            }
        } catch { status(error.localizedDescription) }
    }
}

struct TieControl: View {
    let w: Workbench
    let color: Color
    var body: some View {
        let tie = w.currentTie
        let start = tie?.bar ?? w.bar
        HStack(spacing: 0) {
            Button {
                w.toggleTie()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "link").font(.system(size: 11, weight: .semibold))
                    Text(tie == nil ? "Tie" : "Untie").font(.system(size: 11.5, weight: .medium)).fixedSize()
                }.padding(.leading, 7).padding(.trailing, 5).frame(height: 24).contentShape(Rectangle())
            }.help(
                tie.map { "Untie bars \($0.bar+1)–\($0.lastBar+1)  T" }
                    ?? "Sustain the selected note or first hit through the selected bars or the next bar  T")
            Rectangle().fill(Color.line).frame(width: 1, height: 14)
            Menu {
                if let tie {
                    Button("Untie bars \(tie.bar+1)–\(tie.lastBar+1)") { w.toggleTie() }
                    Divider()
                }
                ForEach(Array((start + 1)..<w.project.length), id: \.self) { end in
                    Button {
                        w.toggleTie(through: end)
                    } label: {
                        if tie?.lastBar == end {
                            Label("Through bar \(end+1)", systemImage: "checkmark")
                        } else {
                            Text("Through bar \(end+1)")
                        }
                    }
                }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).frame(width: 19, height: 24)
            }.menuFace().help("Choose the last bar of the tie")
        }.foregroundStyle(tie == nil ? Color.white.opacity(0.86) : color)
            .plate(7, tie == nil ? Color.tile : color.opacity(0.15), tie == nil ? Color.line : color.opacity(0.28))
            .disabled(start + 1 >= w.project.length).fixedSize()
    }
}

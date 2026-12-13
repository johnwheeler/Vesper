import Foundation

package struct History: Sendable {
    public struct State: Sendable {
        package var project: Project
        package var card: Int
        package var caption: String
    }
    private var past: [State] = []
    private var future: [State] = []
    package var count: Int { past.count }
    package var canRedo: Bool { !future.isEmpty }
    package var undoLabel: String { past.last?.caption ?? "" }
    package var redoLabel: String { future.last?.caption ?? "" }
    package init() {}
    package mutating func record(_ caption: String, _ project: Project, _ card: Int) {
        past.append(State(project: project, card: card, caption: caption))
        if past.count > 256 { past.removeFirst() }
        future.removeAll(keepingCapacity: true)
    }
    package mutating func move(redo: Bool, from p: Project, card: Int) -> State? {
        guard let target = redo ? future.popLast() : past.popLast() else { return nil }
        let state = State(project: p, card: card, caption: target.caption)
        if redo { past.append(state) } else { future.append(state) }
        return target
    }
}

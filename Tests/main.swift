import Foundation

// Run with scripts/test.sh. Covers the rules that decide what gets hidden and how
// many times the real menu bar is touched to restore an arrangement.
nonisolated(unsafe) var failed = 0
func expect<T: Equatable>(_ actual: T, _ expected: T, _ why: String) {
    if actual == expected { print("ok    \(why)") } else { failed += 1; print("FAIL  \(why)\n      got \(actual)\n      expected \(expected)") }
}
let C = ControlItem.chevron.key, D = ControlItem.divider.key, A = ControlItem.alwaysDivider.key

/// Replays moves the way the menu bar would.
func apply(_ moves: [(key: String, next: String?)], to observed: [String]) -> [String] {
    var order = observed
    for move in moves {
        order.removeAll { $0 == move.key }
        order.insert(move.key, at: move.next.flatMap { order.firstIndex(of: $0) } ?? order.count)
    }
    return order
}

let base = Layout(shown: [C, "input", "stats"], hidden: ["h1", "h2"], alwaysHidden: ["w"])
let settled = ["w", A, "h1", "h2", D, C, "input", "stats"]

expect(base.moves(from: settled).count, 0, "a menu bar that already matches is left alone")

func drop(_ layout: Layout, _ observed: [String], _ dragged: String) -> Layout { layout.adopting(observed: observed, dragged: dragged) }

let order = ["w", A, "h1", "h2", D, "stats", C, "input"]
let dropped = drop(base, order, "stats")
expect(dropped.hidden, ["h1", "h2", "stats"], "with the arrow leftmost, dropping an icon just left of it hides that icon")
expect(apply(dropped.moves(from: order), to: order), ["w", A, "h1", "h2", "stats", D, C, "input"], "and the divider moves so it really disappears")

let passed = drop(base, ["w", A, "h1", "h2", D, "input", C, "stats"], C)
expect(passed.shown, ["input", C, "stats"], "dragging the arrow itself hides nothing: icons may stand on both sides of it")
expect(passed.moves(from: ["w", A, "h1", "h2", D, "input", C, "stats"]).count, 0, "and that arrangement is stable")
expect(drop(passed, ["w", A, "h1", "h2", D, "input", "stats", C], "stats").shown, ["input", "stats", C],
       "once icons stand left of the arrow, more can be dropped there and stay visible")
expect(drop(passed, ["w", A, "h1", "h2", "stats", D, "input", C], "stats").hidden, ["h1", "h2", "stats"], "while dropping past the divider still hides")

expect(drop(base, ["w", A, "h1", D, C, "h2", "input", "stats"], "h2").shown, [C, "h2", "input", "stats"], "dragging right of the arrow shows an icon")
expect(drop(base, ["h1", "w", A, "h2", D, C, "input", "stats"], "h1").alwaysHidden, ["h1", "w"], "dragging past the second divider always-hides it")
var lost = drop(base, ["w", A, "h1", C, "h2", D, "input", "stats"], C)
lost.keepUnhideableShown()
expect(lost.shown, [C, "input", "stats"], "the arrow itself can never be hidden")
expect(lost.hidden, ["h1", "h2"], "and dragging it there leaves the hidden icons hidden")

// The bug that prompted this app: the arrow drifts right of the input menu, which then gets hidden.
let drifted = ["w", A, "h1", "h2", "input", D, C, "stats"]
let repair = base.moves(from: drifted)
expect(apply(repair, to: drifted), settled, "an arrow that drifted past a shown icon is repaired")
expect(repair.map(\.key), ["input"], "and the repair takes a single move")

let shuffled = ["stats", C, "h2", "w", "input", A, D, "h1"]
expect(apply(base.moves(from: shuffled), to: shuffled), settled, "any shuffle converges to the saved order")

var generator = SystemRandomNumberGenerator()
expect((0..<500).allSatisfy { _ in let s = settled.shuffled(using: &generator); return apply(base.moves(from: s), to: s) == settled },
       true, "500 random shuffles all converge")

let quit = drop(base, ["w", A, "h2", D, C, "stats", "input"], "stats")
expect(quit.hidden, ["h1", "h2"], "an app that is not running keeps its place in the hidden section")
expect(quit.shown, [C, "stats", "input"], "while the visible reorder is still adopted")

var placed = base
placed.move("stats", to: .hidden, before: "h2")
expect(placed.hidden, ["h1", "stats", "h2"], "the editor inserts before the chosen neighbour")
expect(placed.shown, [C, "input"], "and an icon only ever lives in one section")

var fresh = base
fresh.ensurePlaceholders()
expect(fresh.hidden, [newItemsKey, "h1", "h2"], "without a choice, new icons are hidden")
fresh.move(newItemsKey, to: .shown, before: "stats")
fresh.insertNew("fresh")
expect(fresh.shown, [C, "input", "fresh", newItemsKey, "stats"], "a new icon appears exactly where the New Items placeholder sits")
expect(fresh.moves(from: settled).count, 0, "the placeholder never causes real icons to move")
expect(drop(fresh, ["w", A, "h1", "h2", D, C, "input", "fresh", "stats"], "stats").section(of: newItemsKey), .shown,
       "dragging icons in the menu bar does not lose the placeholder")

var indicators = passed
indicators.insertIndicator("wifi")
expect(indicators.shown, ["input", C, "wifi", "stats"], "system indicators appear right of the arrow")

let mic = "com.apple.controlcenter:AudioVideoModule"
var parked = base
parked.shown.insert(mic, at: 0)
expect(parked.moves(from: ["w", A, "h1", "h2", D, C, mic, "input", "stats"]).count, 1, "a returning microphone indicator goes back left of the arrow")
expect(parked.moves(from: settled).count, 0, "and its absence disturbs nothing")
expect(drop(parked, ["w", A, "h1", "h2", D, "stats", C, "input"], "stats").shown, [mic, C, "input"], "its place survives other drags while it is gone")
let beside = drop(parked, ["w", A, "h1", "h2", D, mic, "stats", C, "input"], "stats")
expect(beside.hidden, ["h1", "h2", "stats"], "an icon dropped left of the arrow is still hidden with the indicator there")
expect(beside.shown, [mic, C, "input"], "while the indicator stays")

var byHand = drop(base, ["w", A, "h1", "h2", D, mic, C, "input", "stats"], mic)
byHand.keepUnhideableShown()
expect(byHand.shown, [mic, C, "input", "stats"], "dragging the indicator itself left of the arrow leaves it exactly there")
expect(byHand.moves(from: ["w", A, "h1", "h2", D, mic, C, "input", "stats"]).count, 0, "without it being moved away again")

// "h1" was just used and still stands next to the arrow when another icon is dragged.
let using = ["w", A, "h2", D, "h1", C, "input", "stats"]
expect(base.visiting(in: using), ["h1"], "an icon that was just used is only visiting the shown icons")
expect(base.visiting(in: settled), [], "while icons in their usual place are not")
let duringVisit = base.adopting(observed: ["w", A, "h2", D, C, "stats", "input"], dragged: "stats")
expect(duringVisit.hidden, ["h1", "h2"], "rearranging others during the visit leaves it hidden")
expect(duringVisit.shown, [C, "stats", "input"], "and still adopts the rearrangement")

var indicator = base
indicator.hidden.append("com.apple.controlcenter:AudioVideoModule")
indicator.keepUnhideableShown()
expect(indicator.shown.first, "com.apple.controlcenter:AudioVideoModule", "privacy indicators cannot be hidden, macOS would fight back")

print(failed == 0 ? "all passed" : "\(failed) failed")
exit(failed == 0 ? 0 : 1)

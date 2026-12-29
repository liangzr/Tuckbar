import Foundation

enum Section: String, CaseIterable, Codable {
    case shown, hidden, alwaysHidden

    var title: String {
        switch self {
        case .shown: "Shown"
        case .hidden: "Hidden"
        case .alwaysHidden: "Always Hidden"
        }
    }
}

/// Autosave names of our own status items, which are also their window titles.
enum ControlItem: String, CaseIterable {
    case chevron = "TuckbarChevron"
    case divider = "TuckbarDivider"
    case alwaysDivider = "TuckbarAlwaysDivider"
    var key: String { "tuckbar:\(rawValue)" }
}

/// Stands for icons of apps that have never been seen; they join right before it.
let newItemsKey = "tuckbar:NewItems"

/// The arrangement the user asked for. This is the source of truth; the real
/// menu bar is corrected to match it whenever macOS or an app shuffles icons.
/// Keys are ordered left to right, and icons of apps that are not running stay.
struct Layout: Codable, Equatable {
    var shown: [String] = []
    var hidden: [String] = []
    var alwaysHidden: [String] = []

    subscript(section: Section) -> [String] {
        get {
            switch section {
            case .shown: shown
            case .hidden: hidden
            case .alwaysHidden: alwaysHidden
            }
        }
        set {
            switch section {
            case .shown: shown = newValue
            case .hidden: hidden = newValue
            case .alwaysHidden: alwaysHidden = newValue
            }
        }
    }

    /// The arrow itself, and privacy indicators that macOS puts straight back when they are hidden.
    static let unhideable: Set<String> = [ControlItem.chevron.key,
                                          "com.apple.controlcenter:AudioVideoModule", "com.apple.controlcenter:FaceTime",
                                          "com.apple.controlcenter:MusicRecognition"]

    mutating func keepUnhideableShown() {
        for key in hidden + alwaysHidden where Self.unhideable.contains(key) { move(key, to: .shown, before: shown.first) }
    }

    func section(of key: String) -> Section? { Section.allCases.first { self[$0].contains(key) } }

    /// Full left to right order, control items included.
    var sequence: [String] {
        alwaysHidden + [ControlItem.alwaysDivider.key] + hidden + [ControlItem.divider.key] + shown
    }

    /// Adds the arrow and the New Items placeholder to a layout that lacks them.
    mutating func ensurePlaceholders() {
        if section(of: ControlItem.chevron.key) == nil { shown.insert(ControlItem.chevron.key, at: 0) }
        if section(of: newItemsKey) == nil { hidden.insert(newItemsKey, at: 0) }
    }

    mutating func insertNew(_ key: String) { move(key, to: section(of: newItemsKey) ?? .hidden, before: newItemsKey) }

    /// System indicators such as the microphone come and go and belong in plain sight.
    mutating func insertIndicator(_ key: String) {
        let arrow = shown.firstIndex(of: ControlItem.chevron.key)
        shown.insert(key, at: arrow.map { $0 + 1 } ?? 0)
    }

    mutating func move(_ key: String, to section: Section, before next: String?) {
        for each in Section.allCases { self[each].removeAll { $0 == key } }
        let index = next.flatMap { self[section].firstIndex(of: $0) } ?? self[section].count
        self[section].insert(key, at: index)
    }

    /// Hidden icons that are only out because they were just used.
    func visiting(in observed: [String]) -> Set<String> {
        guard let divider = observed.firstIndex(of: ControlItem.divider.key) else { return [] }
        return Set(observed[divider...].filter { hidden.contains($0) || alwaysHidden.contains($0) })
    }

    /// Reads sections off an observed left to right order after `dragged` was moved by hand.
    /// The divider is the border, and the arrow may stand anywhere among the shown icons.
    /// While it is the leftmost of them, an icon dropped just left of it is meant to be hidden.
    func adopting(observed: [String], dragged: String?) -> Layout {
        guard let divider = observed.firstIndex(of: ControlItem.divider.key),
              let arrow = observed.firstIndex(of: ControlItem.chevron.key) else { return self }
        let always = observed.firstIndex(of: ControlItem.alwaysDivider.key) ?? -1
        let present = Set(observed)
        // A microphone indicator parked left of the arrow comes and goes; it must not change this rule.
        let arrowWasLeftmost = shown.first { present.contains($0) && ($0 == ControlItem.chevron.key || !Self.unhideable.contains($0)) }
            == ControlItem.chevron.key
        var next = Layout()
        for (index, key) in observed.enumerated() where key != ControlItem.divider.key && key != ControlItem.alwaysDivider.key {
            if index < divider {
                if index < always { next.alwaysHidden.append(key) } else { next.hidden.append(key) }
            } else if key == dragged, index < arrow, arrowWasLeftmost {
                next.hidden.append(key)
            } else {
                next.shown.append(key)
            }
        }
        // Icons that are not running right now keep their place after their old left neighbour.
        for section in Section.allCases {
            var anchor: String?
            for key in self[section] {
                if !present.contains(key) {
                    let index = anchor.flatMap { next[section].firstIndex(of: $0) }.map { $0 + 1 } ?? 0
                    next[section].insert(key, at: index)
                }
                anchor = next[section].contains(key) ? key : anchor
            }
        }
        return next
    }

    /// Smallest set of moves that turns `observed` into this layout's order.
    /// Each move places `key` directly left of `next` (nil means the far right).
    func moves(from observed: [String]) -> [(key: String, next: String?)] {
        let present = Set(observed)
        let desired = sequence.filter(present.contains)
        let rank = Dictionary(uniqueKeysWithValues: desired.enumerated().map { ($1, $0) })
        let ranks = observed.compactMap { rank[$0] }
        let kept = Set(Self.longestIncreasing(ranks))
        return desired.indices.reversed().filter { !kept.contains($0) }.map {
            (desired[$0], $0 + 1 < desired.count ? desired[$0 + 1] : nil)
        }
    }

    private static func longestIncreasing(_ values: [Int]) -> [Int] {
        guard !values.isEmpty else { return [] }
        var length = [Int](repeating: 1, count: values.count)
        var previous = [Int](repeating: -1, count: values.count)
        for i in values.indices {
            for j in 0..<i where values[j] < values[i] && length[j] + 1 > length[i] {
                length[i] = length[j] + 1
                previous[i] = j
            }
        }
        var index = length.indices.max { length[$0] < length[$1] }!
        var result: [Int] = []
        while index >= 0 { result.append(values[index]); index = previous[index] }
        return result.reversed()
    }
}

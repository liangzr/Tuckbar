import Foundation

enum BarStyle: String, CaseIterable {
    case menuBar, glass
    var title: String { self == .menuBar ? "Match Menu Bar" : "Liquid Glass" }
}

@MainActor
enum Preferences {
    private static let defaults = UserDefaults.standard

    static var layout: Layout? {
        get { defaults.data(forKey: "layout").flatMap { try? JSONDecoder().decode(Layout.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "layout") }
    }
    static var barStyle: BarStyle {
        get { defaults.string(forKey: "barStyle").flatMap(BarStyle.init) ?? .menuBar }
        set { defaults.set(newValue.rawValue, forKey: "barStyle") }
    }
}

import Foundation

/// One line of the screen's text: what it is, its label, and where.
struct ScreenItem {
    let type: String, label: String; var value = ""; let x: Double, y: Double, width: Double, height: Double

    static func all(in screen: String) -> [ScreenItem] {
        screen.split(separator: "\n").compactMap { line in
            guard let m = line.firstMatch(of: #/^\s*(\w+),.*\{\{(-?[\d.]+), (-?[\d.]+)\}, \{([\d.]+), ([\d.]+)\}\}/#),
                  let x = Double(m.2), let y = Double(m.3), let w = Double(m.4), let h = Double(m.5) else { return nil }
            return ScreenItem(type: String(m.1), label: line.firstMatch(of: #/label: '(.*?)'(?:,|$)/#).map { String($0.1) } ?? "",
                              value: line.firstMatch(of: #/value: '(.*?)'(?:, id: '|, \{\{)/#).map { String($0.1) } ?? "", x: x, y: y, width: w, height: h)
        }
    }

    func contains(_ px: Double, _ py: Double) -> Bool { px >= x && px <= x + width && py >= y && py <= y + height }

    var isField: Bool { type.hasSuffix("TextField") || type == "TextView" || type == "SearchField" }
    var isContainer: Bool { ["Application", "Window", "Other", "ScrollView", "CollectionView", "Table", "Cell", "WebView", "Toolbar", "NavigationBar"].contains(type) }

    /// What the things at this point are called.
    static func labels(at px: Double, _ py: Double, in screen: String) -> [String] {
        all(in: screen).filter { $0.contains(px, py) && !$0.isContainer && !$0.label.isEmpty }.map(\.label)
    }

    /// The text field at this point, unless something else, such as a button, is there too.
    /// A field with no name gets the labels beside it, so a card or code field is still recognised.
    static func field(at px: Double, _ py: Double, in screen: String) -> ScreenItem? {
        let items = all(in: screen), here = items.filter { $0.contains(px, py) && !$0.isContainer }
        guard let f = here.first(where: \.isField), here.allSatisfy({ $0.isField || $0.type == "StaticText" }) else { return nil }
        let near = items.filter { !$0.isContainer && $0.y + $0.height > f.y - 40 && $0.y < f.y + f.height + 40 }.map(\.label)
        return ScreenItem(type: f.type, label: f.label.isEmpty ? near.joined(separator: " ") : f.label, x: f.x, y: f.y, width: f.width, height: f.height)
    }
}

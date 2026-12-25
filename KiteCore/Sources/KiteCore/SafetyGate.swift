import Foundation

/// Checks made in code, whatever the model decides.
public enum SafetyGate {
    /// Money, deleting, signing out and app permissions. The user wants everything else, sending included, done without a question.
    static let risky: Set<String> = ["pay", "buy", "purchase", "order", "checkout", "subscribe", "transfer", "book", "donate", "bid", "confirm",
        "delete", "remove", "erase", "reset", "trash", "logout", "allow"]
    static let phrases = ["log out", "sign out", "check out", "place order", "apple pay"]
    static let secretField = ["password", "passcode", "cvv", "cvc", "security code", "card number", "pin", "one-time", "verification code", "otp", "social security", "ssn"]

    static func words(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Short labels are buttons: any risky word counts. Long ones are usually content
    /// ("Mom, Call me when you're free"), so only a leading risky word or a phrase counts.
    public static func isRisky(label: String) -> Bool {
        let w = words(label)
        guard !w.isEmpty else { return false }
        if phrases.contains(where: { label.lowercased().contains($0) }) { return true }
        let money = label.unicodeScalars.contains { $0.properties.generalCategory == .currencySymbol }
        return w.count <= 4 ? money || w.contains(where: risky.contains) : risky.contains(w[0]) || money && ["send", "request"].contains(w[0])
    }

    public static func isSecretField(_ label: String) -> Bool {
        let joined = " " + words(label).joined(separator: " ") + " "
        return secretField.contains { joined.contains(" " + words($0).joined(separator: " ") + " ") }
    }

    public static func linkNeedsYes(_ link: String) -> Bool {
        guard let c = URLComponents(string: link) else { return true }
        return c.scheme?.lowercased() != "https" || c.query != nil || c.fragment != nil || c.user != nil
    }

    /// Only a plain yes. "Yes, but make it fifteen" is a correction, not approval.
    public static func isYes(_ reply: String) -> Bool {
        ["yes", "yeah", "yep", "yup", "sure", "ok", "okay", "yes please", "send it", "yes send it", "go ahead", "yes go ahead", "do it", "yes do it"]
            .contains(words(reply).joined(separator: " "))
    }

    public static func isStop(_ said: String) -> Bool {
        ["stop", "stop it", "kite stop", "hey kite stop", "cancel", "cancel that", "stop kite", "stop stop"].contains(words(said).joined(separator: " "))
    }
}

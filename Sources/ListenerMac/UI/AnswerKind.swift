import ListenerCore
import SwiftUI

extension Speaker {
    /// The accent for the user, whose part of a call it always marks.
    var tint: Color {
        switch self {
        case .me: Theme.accentText
        case .them: Theme.secondaryText
        }
    }

    var spokenName: String {
        switch self {
        case .me: "You"
        case .them: "Them"
        }
    }
}

extension AnswerTier {
    var title: String {
        switch self {
        case .quick: "Quick"
        case .deep: "Deep"
        case .recap: "Recap"
        }
    }

    /// What the card holds, for help text and VoiceOver, e.g. "quick answer".
    var noun: String {
        switch self {
        case .quick: "quick answer"
        case .deep: "deep answer"
        case .recap: "recap"
        }
    }

    var symbol: String {
        switch self {
        case .quick: "bolt.fill"
        case .deep: "sparkles"
        case .recap: "list.bullet"
        }
    }
}

/// The answers there is a button for: three from what was said, three from the screen.
enum AnswerKind: CaseIterable {
    case quick, deep, recap, plan, solution, screen

    init(_ card: AnswerCard) {
        self.init(tier: card.tier, screen: card.screen)
    }

    /// An answer saved before screen answers had kinds only says that it saw the screen.
    init(_ answer: AnswerRecord) {
        self.init(tier: answer.tier, screen: answer.screenAsk ?? (answer.sawScreen == true ? .question : nil))
    }

    private init(tier: AnswerTier, screen: ScreenAsk?) {
        self =
            switch (screen, tier) {
            case (.plan?, _): .plan
            case (.solution?, _): .solution
            case (.question?, _): .screen
            case (nil, .quick): .quick
            case (nil, .deep): .deep
            case (nil, .recap): .recap
            }
    }

    /// Pages kept for the next plan, in the window and the menu.
    static let keptPagesSymbol = "rectangle.stack"

    var screen: ScreenAsk? {
        switch self {
        case .plan: .plan
        case .solution: .solution
        case .screen: .question
        case .quick, .deep, .recap: nil
        }
    }

    var tier: AnswerTier {
        switch self {
        case .quick, .screen: .quick
        case .deep, .plan, .solution: .deep
        case .recap: .recap
        }
    }

    var hotkeyAction: HotkeyAction { screen?.hotkeyAction ?? tier.hotkeyAction }

    var title: String {
        switch self {
        case .plan: "Plan"
        case .solution: "Solution"
        case .screen: "Screen"
        case .quick, .deep, .recap: tier.title
        }
    }

    /// What the card holds, for help text and VoiceOver, e.g. "quick answer".
    var noun: String {
        switch self {
        case .plan: "plan"
        case .solution: "solution"
        case .screen: "screen answer"
        case .quick, .deep, .recap: tier.noun
        }
    }

    var symbol: String {
        switch self {
        case .plan: "list.number"
        case .solution: "chevron.left.forwardslash.chevron.right"
        case .screen: "display"
        case .quick, .deep, .recap: tier.symbol
        }
    }
}

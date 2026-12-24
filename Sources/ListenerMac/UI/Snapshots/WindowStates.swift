import Foundation
import ListenerCore

#if DEBUG
    /// What the floating window can show, made up from the sample call.
    enum WindowStates {
        static let answers: [(name: String, state: CallViewState)] = {
            func answering(_ change: (inout CallViewState) -> Void) -> CallViewState {
                var state = SampleCall.listening()
                change(&state)
                return state
            }
            return [
                ("thinking", answering { $0.sampleAnswer(1, .quick) }),
                ("quick", answering { $0.sampleAnswer(1, .quick, text: SampleAnswers.quick) }),
                (
                    "deep",
                    answering {
                        $0.sampleAnswer(1, .quick, text: SampleAnswers.quick)
                        $0.sampleAnswer(2, .deep, text: SampleAnswers.deep)
                    }
                ),
                (
                    "streaming",
                    answering { $0.sampleAnswer(1, .deep, text: "We saw it too. Volume at the", finished: false) }
                ),
                (
                    "plan",
                    answering {
                        $0.sampleAnswer(1, .deep, screen: .plan, text: SampleAnswers.plan)
                        $0.sampleAnswer(2, .deep, screen: .solution)
                    }
                ),
                (
                    "plan-solution-ready",
                    answering {
                        $0.sampleAnswer(1, .deep, screen: .plan, text: SampleAnswers.plan)
                        $0.sampleAnswer(2, .deep, screen: .solution, text: SampleAnswers.solution)
                    }
                ),
                ("solution", answering { $0.sampleAnswer(1, .deep, screen: .solution, text: SampleAnswers.solution) }),
                ("screen", answering { $0.sampleAnswer(1, .quick, screen: .question, text: SampleAnswers.screen) }),
                ("recap", answering { $0.sampleAnswer(1, .recap, text: SampleAnswers.recap) }),
                (
                    "failed",
                    answering { $0.sampleAnswer(1, .quick, failed: "Claude is overloaded. Try again in a moment.") }
                ),
                ("pages", answering { $0.apply(.pagesKept(2), now: Date()) }),
                (
                    "notices",
                    answering {
                        $0.sampleAnswer(1, .quick, text: SampleAnswers.quick)
                        $0.addNotice(.warning, "Nothing has been heard from your microphone for 30 seconds.")
                        $0.addNotice(.info, "The microphone changed to AirPods Pro.")
                        $0.addNotice(
                            .error, "The call could not be saved.", action: .revealInFinder(path: "/"))
                    }
                ),
            ]
        }()

        static func answer(_ name: String) -> CallViewState {
            answers.first { $0.name == name }?.state ?? CallViewState()
        }

        static func saved(writingSummary: Bool) -> CallViewState {
            var state = SampleCall.listening()
            let now = Date()
            state.apply(.cost(CostSummary(modelCost: 0.21)), now: now)
            state.apply(.stopped(directory: "/tmp/call"), now: now)
            state.apply(.summaryStarted, now: now)
            if !writingSummary {
                state.apply(.summaryFinished(markdownFile: "/tmp/call/summary.md"), now: now)
            }
            return state
        }
    }
#endif

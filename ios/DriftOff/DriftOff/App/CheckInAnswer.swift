import Foundation

/// Reads the reply to "Hey, are you driving and feeling sleepy?".
/// Any "leave me alone" signal wins, so a passenger on a train is never nagged.
enum CheckInAnswer: Equatable {
    case yes      // start the drive
    case no       // go quiet, don't ask again for a while
    case unclear  // nothing heard or nothing recognisable

    private static let noPhrases = ["no", "nope", "nah", "not driving", "not sleepy", "not tired", "train", "bus",
                                    "passenger", "shut up", "stop", "go away", "leave me alone", "quiet", "be quiet",
                                    "i'm fine", "im fine", "i am fine", "not now", "cancel"]
    private static let yesPhrases = ["yes", "yeah", "yep", "yup", "sure", "a bit", "a little", "kind of", "kinda",
                                     "tired", "sleepy", "exhausted", "i am", "i'm driving", "im driving", "driving"]

    static func classify(_ text: String) -> CheckInAnswer {
        let words = " " + text.lowercased().map { $0.isLetter || $0 == "'" ? $0 : " " }
            .reduce(into: "") { $0.append($1) }
            .split(separator: " ").joined(separator: " ") + " "
        func has(_ phrase: String) -> Bool { words.contains(" \(phrase) ") }
        if noPhrases.contains(where: has) { return .no }
        if yesPhrases.contains(where: has) { return .yes }
        return .unclear
    }
}

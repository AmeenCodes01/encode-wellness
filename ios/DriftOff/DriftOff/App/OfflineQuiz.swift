import Foundation

/// Built-in co-driver lines for when there's no network. Voice-only, short answers, no wrong-answer pressure.
enum OfflineQuiz {
    private static let lines = [
        "Name three animals that live in the sea. Go!",
        "Would you rather have a holiday at the beach or in the mountains?",
        "What's the best song to sing in the car?",
        "Name three things that are yellow.",
        "Quick one: how many legs does a spider have?",
        "Would you rather be able to fly or be invisible?",
        "Name a fruit for every letter: A, B, C. Go!",
        "What's your favourite food, and why?",
        "Name three football clubs. Quick!",
        "Which is bigger, the Moon or the Sun?",
        "Would you rather never have to sleep, or never have to eat?",
        "What's the capital of France?",
        "Name three things you'd take to a desert island.",
        "What's the last film you really enjoyed?",
        "Quick maths: what's five plus seven?",
        "Name three countries in Europe.",
        "Would you rather talk to animals or speak every language?",
        "What's a place you'd love to visit one day?",
        "Name three colours in a rainbow.",
        "What did you have for breakfast today?",
    ]
    private static var index = Int.random(in: 0..<lines.count)

    static func next() -> String {
        index = (index + 1) % lines.count
        return lines[index]
    }

    static func react(answered: Bool) -> String {
        answered ? ["Nice!", "Love it.", "Good one.", "Ha, great."].randomElement()! : "Still with me?"
    }
}

import Foundation

/// `end-call` in a voice call (`VoiceCall` keeps one `CallFarewell`): the call ends once the
/// goodbye has been heard, and the user talking over it keeps the call going.
@main
enum CallFarewellTests {
    static func main() {
        // Asked while the goodbye is still being said: the call waits for it to be heard, and no
        // later text of the turn is spoken.
        var call = CallFarewell()
        precondition(!call.asked)
        precondition(!call.ask(speaking: true))
        precondition(call.asked)

        // The user talks over it: the call goes on, and the next answer is spoken again.
        call.cancel()
        precondition(!call.asked)

        // Asked with nothing left to hear: the call ends at once.
        var quiet = CallFarewell()
        precondition(quiet.ask(speaking: false))
        precondition(quiet.asked)

        print("hang up after the goodbye, talking over it, nothing left to hear passed")
    }
}

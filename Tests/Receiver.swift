import Foundation

// Run only when Mic Relay isn't holding the receiver. Does not open any audio stream.
@main enum ReceiverTest {
    static func main() {
        let audio = Audio()
        guard let rx = audio.receiver else { fatalError("DJI input is missing") }
        print("DJI is default input:", rx == audio.current)
        let button = Button()
        button.start()
        defer { button.stop() }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.45))
        print(button.state)
        precondition(button.state == "Button connected")
    }
}

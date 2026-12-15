import EcpayGate
import OneGate

/// What `gate` runs, from the repository's root.
@main struct Gate {
  static func main() {
    // It takes no holdTheGateLock: a run of the timer that holds one is ended by SIGTERM once another run waits for it,
    // and a stage run ended so can leave the invoice it had issued standing at ECPay.
    gateMain(on: [.linux, .macOS], test: TestCommand { _ in [ecpay] })
  }
}

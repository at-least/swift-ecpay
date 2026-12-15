import EcpayGate
import OneGate

/// What `gate` runs, from the repository's root.
@main struct Gate {
  static func main() {
    // It takes no holdTheGateLock: a run of the timer that holds one is ended by SIGTERM once another run waits for it,
    // and a stage run ended so can leave the invoice it had issued standing at ECPay.
    // Linux alone, so that the background's runs of main ask ECPay's stage hosts once and not once from each machine;
    // AGENTS.md says what is run by hand on a Mac, and when.
    gateMain(on: [.linux], test: TestCommand { _ in [ecpay] })
  }
}

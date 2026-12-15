import OneGate
import Testing

@testable import EcpayGate

/// The lines swift test printed on Linux for a stage test whose request nothing answered, and for one whose expectation
/// failed.
private let unreached =
  "✘ Test stageRefusesDataEncryptedWithOtherKeysBeforeItReadsIt() recorded an issue at StageTests.swift:201:8: Caught error: ECPay's stage host was unreachable, so nothing about its behaviour was tested: https://einvoice-stage.ecpay.com.tw/B2CInvoice/GetIssue did not answer"
private let failed =
  "✘ Test stageRefusesDataEncryptedWithOtherKeysBeforeItReadsIt() recorded an issue at StageTests.swift:212:9: Expectation failed: status == 500"
private let failedRun =
  "✘ Test run with 8 tests in 1 suite failed after 0.1 seconds with 1 issue."

/// What the gate says of the run that printed these lines, nil when it takes it.
private func refusal(_ lines: [String]) -> String? {
  do {
    try refuseStageTestsOtherThan(
      8, end: .exited(1), output: (lines + [failedRun]).joined(separator: "\n"))
    return nil
  } catch {
    return "\(error)"
  }
}

private func lastLine(_ lines: [String]) -> String? {
  refusal(lines)?.split(separator: "\n").last.map(String.init)
}

@Suite struct StageTests {
  @Test func aStageThatCannotBeReachedIsSaidInALineOfItsOwn() {
    #expect(
      lastLine([unreached, unreached])
        == "ECPay's stage host was unreachable: the network or ECPay, not a behaviour of this package"
    )
  }

  @Test func aStageTestThatFailedIsNotSaidToBeUnreachable() {
    #expect(refusal([failed])?.contains("unreachable") == false)
    #expect(refusal([failed])?.contains("Expectation failed: status == 500") == true)
  }

  @Test func aTestThatFailedBesideAnUnreachableStageIsSaidToo() {
    #expect(
      lastLine([unreached, failed, unreached])?.contains("1 of the 3 issues recorded") == true)
  }

  @Test func aRunThatCrashedBesideAnUnreachableStageIsSaidToo() {
    #expect(unreachableLine(unreached)?.contains("crashed or was stopped") == true)
  }

  // a scan of the tests' source that failed once printed the file, which holds the text
  @Test func aTestThatPrintsTheTextIsNotAnUnreachableStage() {
    let printing = failed + " // ECPay's stage host was unreachable"
    #expect(unreachableLine(printing) == nil)
  }

  @Test func aRunThatPassedIsTaken() throws {
    try refuseStageTestsOtherThan(
      8, end: .exited(0), output: "✔ Test run with 8 tests in 1 suite passed after 6.4 seconds.")
  }

  @Test func aRunOfFewerTestsIsRefused() {
    let refused = #expect(throws: Refused.self) {
      try refuseStageTestsOtherThan(
        8, end: .exited(0), output: "✔ Test run with 0 tests in 0 suites passed after 0.1 seconds.")
    }
    #expect(refused.map(String.init(describing:))?.contains("EcpayStageTests 8") == true)
  }

  @Test func aStageSupportWithoutTheTextIsRefused() throws {
    try refuseAStageSupportWithoutTheText(
      #""ECPay's stage host was unreachable, so nothing about its behaviour was tested""#)
    let refused = #expect(throws: Refused.self) {
      try refuseAStageSupportWithoutTheText(#""ECPay's stage host did not answer""#)
    }
    #expect(refused.map(String.init(describing:))?.contains("StageUnreachable") == true)
  }
}

@Suite struct TestCountsTests {
  @Test func eachTargetComesWithItsCount() throws {
    let counts = try testCounts(["EcpayTests": 99, "EcpayStageTests": 8])
    #expect(counts.unit == 99)
    #expect(counts.stage == 8)
  }

  @Test(arguments: [
    ["EcpayTests": 99], ["EcpayTests": 99, "EcpayStageTests": 8, "MoreTests": 1],
  ])
  func aTargetTheGateDoesNotRunAndOneThatIsGoneAreRefused(_ counts: [String: Int]) {
    let refused = #expect(throws: Refused.self) { try testCounts(counts) }
    #expect(refused.map(String.init(describing:))?.contains("have it run each target") == true)
  }
}

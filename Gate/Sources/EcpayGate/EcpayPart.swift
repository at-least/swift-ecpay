import Foundation
public import OneGate

public let ecpay = Part("ecpay") { (steps) throws(PartStopped) in
  try steps.check("build") {
    try passing(
      ["swift", "build", "--build-tests"], stoppingAfter: 15 * 60,
      fix: "the package does not build: mend the errors above")
  }
  let counts = try steps.check("test-list") { try testCounts(swiftTests(package: ".")) }
  try steps.check("stage-unreachable-text") {
    try refuseAStageSupportWithoutTheText(String(contentsOfFile: stageSupport, encoding: .utf8))
  }

  // A check, which ends the gate where it fails, and no step: the unit tests hold that the stage tests name no host of
  // production's, the proxy rule and the HTTPS rule, and where one of those is broken nothing may be sent to ECPay.
  try steps.check("unit") {
    let (end, output) = try attempt(testsOf(unitTests), stoppingAfter: 10 * 60)
    try refuseSwiftTestsOtherThan([unitTests: counts.unit], end: end, output: output)
    steps.say("unit: \(counts.unit) tests ran")
  }
  // Only a run that asked ECPay's stage hosts says so: one that skips the step says that it was skipped.
  try steps.step(
    "stage", reads: ["Package.swift", "Package.resolved", "Sources", "Tests/EcpayStageTests"]
  ) {
    let (end, output) = try attempt(testsOf(stageTests), stoppingAfter: 10 * 60)
    try refuseStageTestsOtherThan(counts.stage, end: end, output: output)
    steps.say("stage: \(counts.stage) tests ran, and ECPay's stage hosts answered them")
  }
}

private let unitTests = "EcpayTests"
private let stageTests = "EcpayStageTests"

private func testsOf(_ target: String) -> [String] {
  ["swift", "test", "--skip-build", "--filter", "^\(target)\\."]
}

/// How many tests of each target are to run, refusing a target the gate does not run and one that is gone.
func testCounts(_ counts: [String: Int]) throws -> (unit: Int, stage: Int) {
  guard counts.count == 2, let unit = counts[unitTests], let stage = counts[stageTests] else {
    throw Refused(
      "the test targets are \(counts.keys.sorted().joined(separator: ", ")), and the gate runs \(stageTests) and "
        + "\(unitTests): have it run each target, in Gate/Sources/EcpayGate/EcpayPart.swift")
  }
  return (unit, stage)
}

private let stageSupport = "Tests/EcpayStageTests/StageSupport.swift"

/// What a `StageUnreachable` says of itself, in `stageSupport`.
private let unreachable = "ECPay's stage host was unreachable"

/// The gate tells an unreachable stage by that text, so a change of it there would make each one a failed test.
func refuseAStageSupportWithoutTheText(_ source: String) throws {
  guard source.contains("\"\(unreachable)") else {
    throw Refused(
      "no string of \(stageSupport) starts with \"\(unreachable)\", by which the gate tells a stage it could not reach from "
        + "a stage test that failed: write StageUnreachable's description so, or its new text in `unreachable` in "
        + "Gate/Sources/EcpayGate/EcpayPart.swift")
  }
}

/// Refuses a run of the stage tests that did not pass, the last line saying when ECPay's hosts could not be reached.
func refuseStageTestsOtherThan(_ count: Int, end: End, output: String) throws {
  do {
    try refuseSwiftTestsOtherThan([stageTests: count], end: end, output: output)
  } catch {
    guard let line = unreachableLine(output) else { throw error }
    throw Refused("\(error)\n\(line)")
  }
}

/// The line for a run in which a test threw `StageUnreachable`, nil for any other: a test that only prints the text is
/// a failure like another. The network is blamed alone only where the run came to its end and recorded nothing else.
func unreachableLine(_ output: String) -> String? {
  let lines = output.split(separator: "\n")
  let issues = lines.filter { $0.contains(" recorded an issue ") }
  let others = issues.filter { !$0.contains(": Caught error: \(unreachable)") }
  if others.count == issues.count { return nil }
  if !others.isEmpty {
    return
      "\(unreachable) for some tests, by the network or ECPay, and others failed of themselves, which is for this package "
      + "to mend: \(others.count) of the \(issues.count) issues recorded"
  }
  guard lines.contains(where: { $0.contains(" Test run with ") }) else {
    return
      "\(unreachable) for some tests, by the network or ECPay, and the run then crashed or was stopped before its tests "
      + "ended, which is for this package to mend"
  }
  return "\(unreachable): the network or ECPay, not a behaviour of this package"
}

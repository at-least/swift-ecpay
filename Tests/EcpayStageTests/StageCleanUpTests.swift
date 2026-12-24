import Testing

@testable import Ecpay

/// What becomes of an invoice after a failure, from values alone: nothing here sends a request.
@Suite struct StageCleanUpTests {
  private let bodyFailure = EcpayError.validation("what the test failed with")
  private let voidFailure = EcpayError.api(code: 5_070_999, message: "what the void failed with")
  private let first = StageInvoice(no: "AB12345678", issuedAt: "2026-12-24 07:30:00")

  @Test func aCleanUpThatSucceedsLeavesTheResultAsItWas() async throws {
    #expect(try await afterCleanUp(.success(7), relateNumber: "SE1", invoice: first) {} == 7)
    await #expect(throws: bodyFailure) {
      try await afterCleanUp(
        Result<Int, any Error>.failure(bodyFailure), relateNumber: "SE1", invoice: first
      ) {}
    }
  }

  @Test func aCleanUpThatFailsAfterAFailureTellsBothAndTheInvoiceToVoidByHand() async {
    let error = await #expect(throws: StageInvoiceMayStand.self) {
      try await afterCleanUp(
        Result<Int, any Error>.failure(bodyFailure), relateNumber: "SE1", invoice: first
      ) { throw voidFailure }
    }
    #expect(
      error?.description == """
        the invoice with RelateNumber SE1 may stand at ECPay's stage and is to be voided by hand: void invoice \
        AB12345678 of 2026-12-24 with invalid. The clean-up failed: ecpay: RtnCode=5070999, \
        RtnMsg="what the void failed with"
        Before the clean-up the test had thrown: ecpay: what the test failed with
        """)
  }

  @Test func aCleanUpThatFailsAloneSaysThatNothingWasThrownBeforeIt() async {
    let error = await #expect(throws: StageInvoiceMayStand.self) {
      try await afterCleanUp(.success(7), relateNumber: "SE1", invoice: first) { throw voidFailure }
    }
    #expect(
      error?.description == """
        the invoice with RelateNumber SE1 may stand at ECPay's stage and is to be voided by hand: void invoice \
        AB12345678 of 2026-12-24 with invalid. The clean-up failed: ecpay: RtnCode=5070999, \
        RtnMsg="what the void failed with"
        Nothing was thrown before the clean-up; an expectation that failed is reported on its own.
        """)
  }

  /// What `issuedOrVoided` throws, nil for nothing, and the numbers of the invoices it voided, where `Issue` throws
  /// `failure` and the look-up answers `found`, or throws where that is nil.
  private func outcome(
    of failure: EcpayError, besides known: StageInvoice? = nil, found: GetIssueInvoiceOutput?,
    voidThrows: EcpayError? = nil
  ) async -> (error: (any Error)?, voided: [String]) {
    var voided: [String] = []
    do {
      _ = try await issuedOrVoided(relateNumber: "SE1", besides: known) {
        () async throws(EcpayError) in
        throw failure
      } lookUp: {
        guard let found else { throw StageUnreachable(reason: "the look-up's") }
        return found
      } void: { invoice in
        if let voidThrows { throw voidThrows }
        voided.append(invoice.no)
      }
      return (error: nil, voided: voided)
    } catch {
      return (error: error, voided: voided)
    }
  }

  private let nothingFound = GetIssueInvoiceOutput(rtnCode: 2, rtnMsg: "查無發票資料，請重新確認")
  private let foundFirst = GetIssueInvoiceOutput(
    rtnCode: 1, iisNumber: "AB12345678", iisCreateDate: "2026-12-24 07:30:00")
  private let foundSecond = GetIssueInvoiceOutput(
    rtnCode: 1, iisNumber: "AB12345679", iisCreateDate: "2026-12-24 07:31:00")

  /// Failures of `Issue` after which ECPay may have issued: no answer, one that broke off, a gateway's, one that says nothing.
  private static let maybeIssued: [EcpayError] = [
    .transportUnreachable("no answer"), .bodyReadFailed("it broke off"),
    .httpStatus(service: .invoice, status: 502, body: "Bad Gateway"),
    .httpStatusBodyReadFailed(service: .invoice, status: 504, reason: "it broke off"),
    .responseTooLarge(declaredLength: nil), .notAnEnvelope(body: "<html>"), .invalidPKCS7Padding,
    // an answer that has no RtnCode
    .api(code: 0, message: ""),
  ]

  @Test(arguments: maybeIssued)
  func anIssueThatFailedAndIsNotFoundMayStandWhateverItFailedWith(_ failure: EcpayError) async {
    let end = await outcome(of: failure, found: nothingFound)
    let error = end.error as? StageInvoiceMayStand
    #expect(error?.cleanUp is StageInvoiceNotFoundYet, "\(String(describing: end.error))")
    #expect(error?.relateNumber == "SE1")
    #expect(
      error?.description.contains(
        #"look it up with getIssue(.relateNumber("SE1")) and void what that finds with invalid."#)
        == true)
  }

  @Test(arguments: maybeIssued)
  func anIssueThatFailedAndIsFoundIsVoidedAndItsOwnErrorGoesOn(_ failure: EcpayError) async {
    let end = await outcome(of: failure, found: foundFirst)
    #expect(end.voided == ["AB12345678"])
    if case .transportUnreachable = failure {
      #expect(end.error is StageUnreachable)
    } else {
      #expect(end.error as? EcpayError == failure)
    }
  }

  @Test func aRefusalOfECPaysOwnIsAnAnswerAndNothingIsLookedUpOrVoided() async throws {
    let answer = try await issuedOrVoided(relateNumber: "SE1", besides: nil) {
      () async throws(EcpayError) in
      throw .api(code: 2_001_011, message: "refused")
    } lookUp: {
      Issue.record("a refused invoice was looked up")
      return nothingFound
    } void: { invoice in
      Issue.record("invoice \(invoice.no) was voided after a refusal")
    }
    guard case .refused(2_001_011, "refused") = answer else {
      Issue.record("ECPay's refusal with RtnCode 2001011 was read as \(answer)")
      return
    }
  }

  @Test func aLookUpThatFindsOnlyTheInvoiceKnownBeforeDoesNotTakeItForTheOneIssued() async {
    let end = await outcome(
      of: .transportUnreachable("no answer"), besides: first, found: foundFirst)
    #expect(end.voided == [])
    let error = end.error as? StageInvoiceMayStand
    #expect(error?.cleanUp is StageInvoiceNotFoundYet, "\(String(describing: end.error))")
    #expect(
      error?.description.contains(
        "void what that finds with invalid, unless it is invoice AB12345678, which its own test voids."
      ) == true)
  }

  @Test func aLookUpThatFindsAnotherInvoiceThanTheOneKnownBeforeVoidsIt() async {
    let end = await outcome(
      of: .transportUnreachable("no answer"), besides: first, found: foundSecond)
    #expect(end.voided == ["AB12345679"])
    #expect(end.error is StageUnreachable)
  }

  @Test func anInvoiceThatIsFoundAndCannotBeVoidedIsNamed() async {
    let end = await outcome(
      of: .bodyReadFailed("it broke off"), found: foundSecond, voidThrows: voidFailure)
    #expect(
      (end.error as? StageInvoiceMayStand)?.description == """
        the invoice with RelateNumber SE1 may stand at ECPay's stage and is to be voided by hand: void invoice \
        AB12345679 of 2026-12-24 with invalid. The clean-up failed: ecpay: RtnCode=5070999, \
        RtnMsg="what the void failed with"
        Before the clean-up the test had thrown: it broke off
        """)
  }

  @Test func anInvoiceWhoseAnswerLeavesItsNumberOutIsToBeLookedUpByHand() async {
    let end = await outcome(
      of: .bodyReadFailed("it broke off"), found: GetIssueInvoiceOutput(rtnCode: 1),
      voidThrows: voidFailure)
    #expect(
      (end.error as? StageInvoiceMayStand)?.description.contains(
        #"look it up with getIssue(.relateNumber("SE1")) and void what that finds with invalid."#)
        == true, "\(String(describing: end.error))")
  }

  @Test func aLookUpThatFailsOrIsRefusedTellsWhyBesideWhatIssueFailedWith() async {
    let unreachable = await outcome(of: .bodyReadFailed("it broke off"), found: nil)
    let first = unreachable.error as? StageInvoiceMayStand
    #expect(first?.cleanUp is StageUnreachable)
    #expect(first?.failure as? EcpayError == .bodyReadFailed("it broke off"))
    let refused = await outcome(
      of: .bodyReadFailed("it broke off"), found: GetIssueInvoiceOutput(rtnCode: 9, rtnMsg: "why"))
    let second = refused.error as? StageInvoiceMayStand
    #expect(second?.cleanUp as? EcpayError == .api(code: 9, message: "why"))
  }
}

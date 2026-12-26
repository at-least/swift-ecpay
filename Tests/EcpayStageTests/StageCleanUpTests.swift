import Testing

@testable import Ecpay

/// What becomes of an invoice after a failure, from values alone: nothing here sends a request.
@Suite struct StageCleanUpTests {
  private let bodyFailure = EcpayInputError("what the test failed with")
  private let voidFailure = EcpayError.api(
    call: .invalid, code: 5_070_999, message: "what the void failed with")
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
        AB12345678 of 2026-12-24 with voidInvoice. The clean-up failed: ecpay Invalid: ECPay refused it with RtnCode \
        5070999 and says "what the void failed with": look to what that names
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
        AB12345678 of 2026-12-24 with voidInvoice. The clean-up failed: ecpay Invalid: ECPay refused it with RtnCode \
        5070999 and says "what the void failed with": look to what that names
        Nothing was thrown before the clean-up; an expectation that failed is reported on its own.
        """)
  }

  @Test func anInvoiceWithNoDayIsNotVoidedAndIsNamedToBeVoidedByHand() async {
    #expect(throws: Never.self) { try first.toVoid() }
    let undated = StageInvoice(no: "AB12345678", issuedAt: "")
    let error = await #expect(throws: StageInvoiceMayStand.self) {
      try await afterCleanUp(.success(7), relateNumber: "SE1", invoice: undated) {
        _ = try undated.toVoid()
      }
    }
    #expect(
      error?.description == """
        the invoice with RelateNumber SE1 may stand at ECPay's stage and is to be voided by hand: void invoice \
        AB12345678 of "" with voidInvoice. The clean-up failed: stage says that invoice "AB12345678" was issued at "", \
        where a number and a day, yyyy-MM-dd or yyyy/MM/dd, were wanted: look the invoice up for its day
        Nothing was thrown before the clean-up; an expectation that failed is reported on its own.
        """)
  }

  /// What `issuedOrVoided` throws, nil for nothing, and the number and the day by which it voided each invoice, where `Issue`
  /// throws `failure` and the look-up answers `found`, or throws `lookUpThrows` where that is nil. An invoice that has no day
  /// to be voided by throws here, as it does where it is voided on stage.
  private func outcome(
    of failure: EcpayError, besides known: StageInvoice? = nil, found: EcpayLookUpInvoiceOutput?,
    lookUpThrows: any Error = StageUnreachable(reason: "the look-up's"),
    voidThrows: EcpayError? = nil
  ) async -> (error: (any Error)?, voided: [EcpayInvoiceNumberAndDay]) {
    var voided: [EcpayInvoiceNumberAndDay] = []
    do {
      _ = try await issuedOrVoided(relateNumber: "SE1", besides: known) {
        () async throws(EcpayError) in
        throw failure
      } lookUp: {
        guard let found else { throw lookUpThrows }
        return found
      } void: { invoice in
        if let voidThrows { throw voidThrows }
        voided.append(try invoice.toVoid())
      }
      return (error: nil, voided: voided)
    } catch {
      return (error: error, voided: voided)
    }
  }

  /// What `GetIssue` answers with `json` as its `Data`.
  private static func answer(_ json: String) throws -> EcpayLookUpInvoiceOutput {
    try decodeLookUpInvoiceOutput(
      parseJSON(json.utf8), askedFor: .relateNumber("SE1"))
  }

  private let nothingFound: EcpayLookUpInvoiceOutput
  private let foundFirst: EcpayLookUpInvoiceOutput
  private let foundSecond: EcpayLookUpInvoiceOutput

  init() throws {
    nothingFound = try Self.answer(#"{"RtnCode":2,"RtnMsg":"查無發票資料，請重新確認"}"#)
    foundFirst = try Self.answer(
      #"{"RtnCode":1,"IIS_Relate_Number":"SE1","IIS_Number":"AB12345678","IIS_Create_Date":"2026-12-24 07:30:00","IIS_Issue_Status":"1","IIS_Invalid_Status":"0"}"#
    )
    foundSecond = try Self.answer(
      #"{"RtnCode":1,"IIS_Relate_Number":"SE1","IIS_Number":"AB12345679","IIS_Create_Date":"2026-12-24 07:31:00","IIS_Issue_Status":"1","IIS_Invalid_Status":"0"}"#
    )
  }

  /// Failures of `Issue` after which ECPay may have issued: no answer, one that broke off, a gateway's, one that says
  /// nothing.
  private static let maybeIssued: [EcpayError] = [
    .noAnswer(call: .issue, "no answer"), .bodyReadFailed(call: .issue, "it broke off"),
    .httpStatus(call: .issue, status: 502, body: .text("Bad Gateway")),
    .httpStatus(call: .issue, status: 500, body: .text("")),
    .httpStatus(call: .issue, status: 504, body: .unread(reason: "it broke off")),
    .responseTooLarge(call: .issue, declaredLength: nil),
    .notAnEnvelope(call: .issue, body: "<html>"),
    .transCode(call: .issue, code: 999, message: "m"),
    .dataUnreadable(call: .issue, EcpayUnreadableData(stepForServerLog: .padding)),
    .unexpectedReply(call: .issue, reason: "RtnCode is missing", invoice: nil),
    .unexpectedReply(
      call: .issue,
      reason: "InvoiceNo is missing, where a string with the invoice's number was wanted",
      invoice: .theOneTheCallWasAboutWithNoNumber(invoiceDate: nil, standing: nil)),
    .cancelled(call: .issue, requestHandedOver: true),
  ]

  @Test(arguments: maybeIssued)
  func anIssueThatFailedAndIsNotFoundMayStandWhateverItFailedWith(_ failure: EcpayError) async {
    let end = await outcome(of: failure, found: nothingFound)
    let error = end.error as? StageInvoiceMayStand
    #expect(error?.cleanUp is StageInvoiceNotFoundYet, "\(String(describing: end.error))")
    #expect(error?.relateNumber == "SE1")
    #expect(
      error?.description.contains(
        #"look it up with lookUpInvoice(.relateNumber("SE1")) and void what that finds with voidInvoice."#
      )
        == true)
  }

  @Test(arguments: maybeIssued)
  func anIssueThatFailedAndIsFoundIsVoidedAndItsOwnErrorGoesOn(_ failure: EcpayError) async {
    let end = await outcome(of: failure, found: foundFirst)
    #expect(
      end.voided == [EcpayInvoiceNumberAndDay(uncheckedNumber: "AB12345678", day: "2026-12-24")])
    if case .noAnswer = failure {
      #expect(end.error is StageUnreachable)
    } else {
      #expect(end.error as? EcpayError == failure)
    }
  }

  /// What `issuedOrVoided` throws where `Issue` throws `failure`, which cannot have issued an invoice: a look-up would find
  /// one here, and voiding it ends the test.
  private func errorWithNoLookUp(after failure: EcpayError) async throws -> EcpayError? {
    let end = await outcome(of: failure, found: foundFirst)
    try #require(end.voided == [], "an invoice was looked up and voided after \(failure)")
    return end.error as? EcpayError
  }

  @Test func anIssueThatWasNeverSentGoesOnAsItIsAndNothingIsLookedUp() async throws {
    for unsent in [
      EcpayError.validation(call: .issue, "SalesAmount"), .cryptoFailure(call: .issue, "r"),
      .cancelled(call: .issue, requestHandedOver: false),
    ] {
      #expect(try await errorWithNoLookUp(after: unsent) == unsent)
    }
  }

  @Test func aRequestThatDidNotGoOutIsNotLookedUp() async throws {
    let end = await outcome(of: .notSent(call: .issue, "refused"), found: foundFirst)
    #expect(end.voided == [])
    #expect(end.error is StageUnreachable)
  }

  @Test func aRefusalByTransCodeGoesOnAsItIsAndNothingIsLookedUp() async throws {
    for code in [104, 110] as [Int64] {
      let refused = EcpayError.transCode(call: .issue, code: code, message: "m")
      #expect(try await errorWithNoLookUp(after: refused) == refused)
    }
  }

  @Test func aRefusalOfECPaysOwnIsAnAnswerAndNothingIsLookedUpOrVoided() async throws {
    let answer = try await issuedOrVoided(relateNumber: "SE1", besides: nil) {
      () async throws(EcpayError) in
      throw .api(call: .issue, code: 2_001_011, message: "refused")
    } lookUp: {
      Issue.record(
        "issuedOrVoided, whose Issue was refused with RtnCode 2001011, looked the invoice up, where it was to look nothing up"
      )
      return nothingFound
    } void: { invoice in
      Issue.record(
        "issuedOrVoided, whose Issue was refused with RtnCode 2001011, voided invoice \(invoice.no), where it was to void nothing"
      )
    }
    guard case .refused(.issue, 2_001_011, "refused") = answer else {
      Issue.record(
        "issuedOrVoided, whose Issue was refused with RtnCode 2001011, gave \(answer), where .refused with that call, code and the message \"refused\" was wanted"
      )
      return
    }
  }

  @Test func aLookUpThatFindsOnlyTheInvoiceKnownBeforeDoesNotTakeItForTheOneIssued() async {
    let end = await outcome(
      of: .noAnswer(call: .issue, "no answer"), besides: first, found: foundFirst)
    #expect(end.voided == [])
    let error = end.error as? StageInvoiceMayStand
    #expect(error?.cleanUp is StageInvoiceNotFoundYet, "\(String(describing: end.error))")
    #expect(
      error?.description.contains(
        "void what that finds with voidInvoice, unless it is invoice AB12345678, which its own test voids."
      ) == true)
  }

  @Test func aLookUpThatFindsAnotherInvoiceThanTheOneKnownBeforeVoidsIt() async {
    let end = await outcome(
      of: .noAnswer(call: .issue, "no answer"), besides: first, found: foundSecond)
    #expect(
      end.voided == [EcpayInvoiceNumberAndDay(uncheckedNumber: "AB12345679", day: "2026-12-24")])
    #expect(end.error is StageUnreachable)
  }

  @Test func anInvoiceThatIsFoundAndCannotBeVoidedIsNamed() async {
    let end = await outcome(
      of: .bodyReadFailed(call: .issue, "it broke off"), found: foundSecond, voidThrows: voidFailure
    )
    #expect(
      (end.error as? StageInvoiceMayStand)?.description == """
        the invoice with RelateNumber SE1 may stand at ECPay's stage and is to be voided by hand: void invoice \
        AB12345679 of 2026-12-24 with voidInvoice. The clean-up failed: ecpay Invalid: ECPay refused it with RtnCode \
        5070999 and says "what the void failed with": look to what that names
        Before the clean-up the test had thrown: ecpay Issue: the answer broke off: it broke off. ECPay may have issued the invoice: \
        look it up with lookUpInvoice(.relateNumber(_:)) before you send again
        """)
  }

  @Test func anInvoiceWhoseAnswerLeavesItsNumberOutIsToBeLookedUpByHand() async throws {
    let noNumber = try #require(throws: EcpayError.self) {
      try Self.answer(
        #"{"RtnCode":1,"IIS_Relate_Number":"SE1","IIS_Issue_Status":"1","IIS_Invalid_Status":"0"}"#)
    }
    let end = await outcome(
      of: .bodyReadFailed(call: .issue, "it broke off"), found: nil, lookUpThrows: noNumber)
    #expect(end.voided == [])
    #expect(
      (end.error as? StageInvoiceMayStand)?.description.contains(
        #"look it up with lookUpInvoice(.relateNumber("SE1")) and void what that finds with voidInvoice."#
      )
        == true, "\(String(describing: end.error))")
  }

  /// What a look-up throws whose answer names invoice AB12345679 and has no IIS_Invalid_Status.
  private func unreadableLookUp(date: String?) -> EcpayError {
    .unexpectedReply(
      call: .getIssue, reason: "IIS_Invalid_Status is missing",
      invoice: .theOneTheCallWasAbout(
        EcpayPartlyReadInvoice(invoiceNo: "AB12345679", invoiceDate: date, standing: nil)))
  }

  @Test func anInvoiceOfALookUpThatCannotBeReadWholeIsVoidedByItsNumberAndDate() async {
    let end = await outcome(
      of: .bodyReadFailed(call: .issue, "it broke off"), besides: first, found: nil,
      lookUpThrows: unreadableLookUp(date: "2026-12-24 07:31:00"))
    #expect(
      end.voided == [EcpayInvoiceNumberAndDay(uncheckedNumber: "AB12345679", day: "2026-12-24")])
    #expect(end.error as? EcpayError == .bodyReadFailed(call: .issue, "it broke off"))
  }

  @Test func anInvoiceOfALookUpThatCannotBeReadWholeIsNamedWhereItCannotBeVoided() async {
    let end = await outcome(
      of: .bodyReadFailed(call: .issue, "it broke off"), found: nil,
      lookUpThrows: unreadableLookUp(date: "2026-12-24 07:31:00"), voidThrows: voidFailure)
    #expect(
      (end.error as? StageInvoiceMayStand)?.description.contains(
        "void invoice AB12345679 of 2026-12-24 with voidInvoice.") == true,
      "\(String(describing: end.error))")
  }

  @Test func aLookUpThatCannotBeReadWholeVoidsNothingWithNoDateOrForTheInvoiceKnownBefore() async {
    let known = StageInvoice(no: "AB12345679", issuedAt: "2026-12-24 07:31:00")
    let notKnownToBeIt = EcpayError.unexpectedReply(
      call: .getIssue, reason: "RtnCode is missing",
      invoice: .notKnownToBeTheOneTheCallWasAbout(invoiceNo: "AB12345679"))
    for (besides, lookUpThrows) in [
      (nil, unreadableLookUp(date: nil)), (nil, notKnownToBeIt),
      (known, unreadableLookUp(date: "2026-12-24 07:31:00")),
    ] as [(StageInvoice?, EcpayError)] {
      let end = await outcome(
        of: .bodyReadFailed(call: .issue, "it broke off"), besides: besides, found: nil,
        lookUpThrows: lookUpThrows)
      #expect(end.voided == [])
      let error = end.error as? StageInvoiceMayStand
      #expect(error?.cleanUp as? EcpayError == lookUpThrows)
      #expect(error?.description.contains(#"names invoice "AB12345679""#) == true)
    }
  }

  @Test func aLookUpThatFailsTellsWhyBesideWhatIssueFailedWith() async throws {
    let end = await outcome(of: .bodyReadFailed(call: .issue, "it broke off"), found: nil)
    let error = end.error as? StageInvoiceMayStand
    #expect(error?.cleanUp is StageUnreachable)
    #expect(error?.failure as? EcpayError == .bodyReadFailed(call: .issue, "it broke off"))
  }
}

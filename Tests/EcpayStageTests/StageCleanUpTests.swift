import Testing

@testable import Ecpay

/// How a clean-up's failure is told, from values alone: nothing here sends a request.
@Suite struct StageCleanUpTests {
  private let bodyFailure = EcpayError.validation("what the test failed with")
  private let voidFailure = EcpayError.api(code: 5_070_999, message: "what the void failed with")

  @Test func aCleanUpThatSucceedsLeavesTheResultAsItWas() async throws {
    #expect(try await afterCleanUp(.success(7), relateNumber: "SE1", invoice: nil) {} == 7)
    await #expect(throws: bodyFailure) {
      try await afterCleanUp(
        Result<Int, any Error>.failure(bodyFailure), relateNumber: "SE1", invoice: nil
      ) {}
    }
  }

  @Test func aCleanUpThatFailsAfterAFailureTellsBothAndTheInvoiceToVoidByHand() async {
    let error = await #expect(throws: StageInvoiceMayStand.self) {
      try await afterCleanUp(
        Result<Int, any Error>.failure(bodyFailure), relateNumber: "SE1", invoice: nil
      ) {
        throw voidFailure
      }
    }
    #expect(error?.failure as? EcpayError == bodyFailure)
    #expect(error?.cleanUp as? EcpayError == voidFailure)
    #expect(
      error?.description == """
        the invoice with RelateNumber SE1 may stand at ECPay's stage and is to be voided by hand: look it up with \
        getIssue(.relateNumber("SE1")) and void what that finds with invalid. The clean-up failed: ecpay: \
        RtnCode=5070999, RtnMsg="what the void failed with"
        Before the clean-up the test had thrown: ecpay: what the test failed with
        """)
  }

  @Test func aCleanUpThatFailsAloneTellsTheInvoiceToVoidByHandByItsNumberWhereItIsKnown() async {
    let invoice = StageInvoice(no: "AB12345678", issuedAt: "2026-12-24 07:30:00")
    let error = await #expect(throws: StageInvoiceMayStand.self) {
      try await afterCleanUp(.success(7), relateNumber: "SE1", invoice: invoice) {
        throw voidFailure
      }
    }
    #expect(error?.failure == nil)
    #expect(
      error?.description == """
        the invoice with RelateNumber SE1 may stand at ECPay's stage and is to be voided by hand: void invoice \
        AB12345678 of 2026-12-24 with invalid. The clean-up failed: ecpay: RtnCode=5070999, \
        RtnMsg="what the void failed with"
        Nothing was thrown before the clean-up; an expectation that failed is reported on its own.
        """)
  }
}

import Foundation
import Testing

@testable import Ecpay

/// What a request needs of each system: its TLS library is to trust the certificate ECPay's host shows by that system's
/// own roots. These tests issue nothing, so one-gate.json runs them on a Mac too.
@Suite(.serialized) struct StageCertificateTests {
  @Test(arguments: [0, 1])
  func stageSignsItsQueryTradeInfoReplyAsThisPackageDoesAndAnUnknownTradeIs10200047(
    _ merchant: Int
  ) async throws {
    let client = try stagePaymentClients.get()[merchant]
    let tradeNo = uniqueNumber("SQ")
    let reply = try await stage { () async throws(EcpayError) in
      try await client.queryTradeInfo(merchantTradeNo: tradeNo, now: Date())
    }
    #expect(reply.tradeStatus == "10200047")
    #expect(reply.merchantTradeNo == tradeNo)
    #expect(reply.merchantID == client.merchantID)
    #expect(reply.tradeNo.isEmpty)
  }
}

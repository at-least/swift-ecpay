import Foundation
import Testing

@testable import Ecpay

private let invoiceKeyBytes = Array(stageInvoiceKey.utf8)
private let invoiceIVBytes = Array(stageInvoiceIV.utf8)

@Suite struct InvoiceAPITests {
  // ecpay-rs tests/conformance.rs: test_invoice_request_envelope; tests/invoice_apis.rs:
  // commands_return_the_decoded_output_on_success, envelope_carries_the_platform_id.
  @Test func issueAndInvalidSendTheEncryptedPayloadInECPaysEnvelope() async throws {
    let responder: @Sendable (Received) -> FakeAnswer = { request in
      do {
        if request.path == "/Issue" {
          return FakeAnswer(
            body: try encryptedEnvelope(
              .object([
                .init("RtnCode", .int(1)), .init("RtnMsg", .string("開立發票成功")),
                .init("InvoiceNo", .string("AB12345678")),
                .init("InvoiceDate", .string("2024-01-02 15:04:05")),
                .init("RandomNumber", .string("1234")),
              ])))
        }
        if request.path == "/Invalid" {
          return FakeAnswer(
            body: try encryptedEnvelope(
              .object([
                .init("RtnCode", .int(1)), .init("RtnMsg", .string("作廢成功")),
                .init("InvoiceNo", .string("AB12345678")),
              ])))
        }
        return FakeAnswer(status: 404)
      } catch {
        return FakeAnswer(status: 500, body: "the fake could not encrypt: \(error)")
      }
    }
    try await withFakeECPay(responding: responder) { fake in
      let client = try invoiceClient(fake.origin)
      let issued = try await client.issue(shapedIssueInput(), now: fixedNow)
      #expect(
        issued
          == IssueInvoiceOutput(
            rtnCode: 1, rtnMsg: "開立發票成功", invoiceNo: "AB12345678",
            invoiceDate: "2024-01-02 15:04:05", randomNumber: "1234"))
      let invalidInput = InvalidInvoiceInput(
        invoiceNo: "AB12345678", invoiceDate: "2024-01-02", reason: "註銷訂單")
      let voided = try await client.invalid(invalidInput, now: fixedNow)
      #expect(voided == InvalidInvoiceOutput(rtnCode: 1, rtnMsg: "作廢成功", invoiceNo: "AB12345678"))

      let requests = fake.received
      #expect(requests.map(\.path) == ["/Issue", "/Invalid"])
      let payloads = [
        try shapedIssueInput().wireJSON(merchantID: stageMerchantID),
        invalidInput.wireJSON(merchantID: stageMerchantID),
      ]
      for (request, payload) in zip(requests, payloads) {
        #expect(request.method == "POST")
        #expect(request.header("content-type") == "application/json; charset=utf-8")
        #expect(request.header("connection") == "close")
        let data = try ecpayEncryptJSONText(
          text(payload), key: invoiceKeyBytes, iv: invoiceIVBytes)
        #expect(
          request.text
            == #"{"PlatformID":"","MerchantID":"2000132","RqHeader":{"Timestamp":1788753600,"Revision":"3.0.0"},"Data":"\#(data)"}"#
        )
      }
    }
  }

  // ecpay-rs tests/conformance.rs: test_get_issue_output_field_names; tests/ecpay.rs:
  // test_response_decode_number_platform_id, test_response_decode_null_fields_are_zero_values,
  // test_unmarshal_strips_nulls_inside_array_elements, test_get_issue_output_unmarshal_inconsistent_types.
  @Test func getIssueReadsECPaysFieldNamesNullsRepeatedNamesAndLooseValues() async throws {
    let reply =
      #"{"RtnCode":2,"IIS_Number":"first","RtnCode":1,"RtnMsg":"ok","IIS_Number":"AB12345678","IIS_Create_Date":"2024-01-02 15:04:05","IIS_Relate_Number":"o1","IIS_Mer_ID":"2000132","IIS_Remain_Allowance_Amt":100,"Items":[{"ItemSeq":1,"ItemName":"x","ItemCount":2,"ItemPrice":50,"ItemAmount":100,"ItemRemark":null,"ItemWord":null}],"QRCode_Left":"L","QRCode_Right":"R","PosBarCode":"P","IIS_Award_Flag":0,"IIS_Sales_Amount":"500","IIS_Category":null}"#
    let cipher = try ecpayAESEncrypt(
      plaintext: Array(phpURLEncode(reply).utf8), key: invoiceKeyBytes, iv: invoiceIVBytes)
    let envelope =
      #"{"PlatformID":null,"MerchantID":2000132,"RqHeader":null,"TransCode":1,"TransMsg":null,"Data":"\#(cipher)"}"#
    try await withFakeECPay(answering: FakeAnswer(body: envelope)) { fake in
      let out = try await invoiceClient(fake.origin).getIssue(relateNumber: "o1", now: fixedNow)
      #expect(out.rtnCode == 1)
      #expect(out.rtnMsg == "ok")
      #expect(out.iisNumber == "AB12345678")
      #expect(out.iisCreateDate == "2024-01-02 15:04:05")
      #expect(out.iisRelateNumber == "o1")
      #expect(out.qrCodeLeft == "L")
      #expect(out.qrCodeRight == "R")
      #expect(out.posBarCode == "P")
      #expect(
        out.items == [
          EcpayInvoiceItem(
            itemSeq: 1, itemName: "x", itemCount: 2, itemWord: "", itemPrice: 50, itemAmount: 100,
            itemRemark: "")
        ])
      #expect(out.iisMerID?.json == #""2000132""#)
      #expect(out.iisMerID?.text == "2000132")
      #expect(out.iisRemainAllowanceAmt?.json == "100")
      #expect(out.iisRemainAllowanceAmt?.text == "100")
      #expect(out.iisAwardFlag?.text == "0")
      #expect(out.iisSalesAmount?.json == #""500""#)
      #expect(out.iisCategory == nil)
      #expect(out.iisIssueStatus == nil)

      let request = try #require(fake.received.first)
      #expect(request.path == "/GetIssue")
      let data = try ecpayEncryptJSONText(
        #"{"MerchantID":"2000132","RelateNumber":"o1"}"#, key: invoiceKeyBytes, iv: invoiceIVBytes)
      #expect(
        request.text
          == #"{"PlatformID":"","MerchantID":"2000132","RqHeader":{"Timestamp":1788753600,"Revision":"3.0.0"},"Data":"\#(data)"}"#
      )
    }

    for envelope in [
      #"{"PlatformID":0,"MerchantID":2000132,"RqHeader":{"Timestamp":1},"TransCode":1,"TransMsg":"OK","Data":"\#(cipher)"}"#,
      #"{"PlatformID":"3002607","MerchantID":"2000132","RqHeader":{"Timestamp":1},"TransCode":1,"TransMsg":"OK","Data":"\#(cipher)"}"#,
    ] {
      #expect(
        try decodeEnvelope(body: envelope, key: invoiceKeyBytes, iv: invoiceIVBytes).member(
          "RtnMsg") == .string("ok"))
    }
  }

  @Test func getIssueReadsNamesByTheirExactCaseAndRefusesAValueOfTheWrongKind() async throws {
    func getIssue(_ payload: JSONValue) async throws -> GetIssueInvoiceOutput {
      try await withFakeECPay(answering: FakeAnswer(body: try encryptedEnvelope(payload))) { fake in
        try await invoiceClient(fake.origin).getIssue(relateNumber: "o1", now: fixedNow)
      }
    }
    let lowercase = try await getIssue(
      .object([.init("rtncode", .int(1)), .init("iis_number", .string("X"))]))
    #expect(lowercase.rtnCode == 0)
    #expect(lowercase.iisNumber == "")

    let nulls = try await getIssue(
      .object([.init("RtnCode", .int(1)), .init("IIS_Number", .null), .init("Items", .null)]))
    #expect(nulls.rtnCode == 1)
    #expect(nulls.iisNumber == "")
    #expect(nulls.items == nil)

    let refusals: [(JSONValue, String)] = [
      (.object([.init("RtnCode", .string("1"))]), "RtnCode must be an integer or null"),
      (
        .object([.init("RtnCode", .number(JSONNumber(unchecked: "1.5")))]),
        "RtnCode must be an integer"
      ),
      (.object([.init("RtnMsg", .int(1))]), "RtnMsg must be a string or null"),
      (.object([.init("Items", .string("x"))]), "Items must be an array or null"),
      (.object([.init("Items", .array([.int(1)]))]), "expected JSON object for InvoiceItem"),
      (
        .object([.init("Items", .array([.object([.init("ItemPrice", .string("5"))])]))]),
        "ItemPrice must be a number or null"
      ),
      (.array([]), "expected JSON object for GetIssueOutput"),
    ]
    for (payload, reason) in refusals {
      await #expect(throws: EcpayError.invalidJSON(reason)) {
        try await getIssue(payload)
      }
    }
  }

  // ecpay-rs tests/invoice_apis.rs: commands_raise_api_errors_and_hit_their_action_names,
  // queries_return_rtn_code_verbatim_and_hit_their_action_names,
  // issue_surfaces_api_and_transcode_failures_as_errors.
  @Test func issueAndInvalidThrowARtnCodeOtherThan1AndGetIssueReturnsIt() async throws {
    let rejected = try encryptedEnvelope(
      .object([.init("RtnCode", .int(2)), .init("RtnMsg", .string("mock rejection"))]))
    try await withFakeECPay(answering: FakeAnswer(body: rejected)) { fake in
      let client = try invoiceClient(fake.origin)
      await #expect(throws: EcpayError.api(code: 2, message: "mock rejection")) {
        try await client.issue(IssueInvoiceInput(), now: fixedNow)
      }
      await #expect(throws: EcpayError.api(code: 2, message: "mock rejection")) {
        try await client.invalid(InvalidInvoiceInput(), now: fixedNow)
      }
      let queried = try await client.getIssue(relateNumber: "o1", now: fixedNow)
      #expect(queried.rtnCode == 2)
      #expect(queried.rtnMsg == "mock rejection")
      #expect(fake.received.map(\.path) == ["/Issue", "/Invalid", "/GetIssue"])
    }
  }

  // ecpay-rs tests/conformance.rs: test_call_invoice_api_trans_code_gate; tests/invoice_apis.rs:
  // issue_surfaces_api_and_transcode_failures_as_errors, undecodable_data_is_an_error; tests/transport_edge.rs:
  // invoice_2xx_non_envelope_bodies_are_reported_with_the_body.
  @Test func anEnvelopeIsRefusedBeforeItsDataIsTrusted() async throws {
    let refusals: [(String, EcpayError)] = [
      (
        #"{"MerchantID":"2000132","TransCode":0,"TransMsg":"查無資料"}"#,
        .transCode(code: 0, message: "查無資料")
      ),
      (
        #"{"TransCode":128,"TransMsg":"System exception","Data":"x"}"#,
        .transCode(code: 128, message: "System exception")
      ),
      (#"{"TransCode":0}"#, .transCode(code: 0, message: "")),
      (#"{}"#, .notAnEnvelope(body: #"{}"#)),
      (#"{"RtnCode":1,"Data":"x"}"#, .notAnEnvelope(body: #"{"RtnCode":1,"Data":"x"}"#)),
      ("<html>Server Error</html>", .notAnEnvelope(body: "<html>Server Error</html>")),
      (#"{"TransCode":"1"}"#, .notAnEnvelope(body: #"{"TransCode":"1"}"#)),
      (#"{"TransCode":1.0}"#, .notAnEnvelope(body: #"{"TransCode":1.0}"#)),
      (#"{"TransCode":1,"Data":5}"#, .notAnEnvelope(body: #"{"TransCode":1,"Data":5}"#)),
      (#"{"TransCode":1,"TransMsg":5}"#, .notAnEnvelope(body: #"{"TransCode":1,"TransMsg":5}"#)),
      (
        #"{"TransCode":1,"RqHeader":{"Timestamp":"1"}}"#,
        .notAnEnvelope(body: #"{"TransCode":1,"RqHeader":{"Timestamp":"1"}}"#)
      ),
      (#"{"TransCode":1,"RqHeader":[]}"#, .notAnEnvelope(body: #"{"TransCode":1,"RqHeader":[]}"#)),
      (#"[]"#, .notAnEnvelope(body: #"[]"#)),
      (#"{"TransCode":1}"#, .invalidCiphertextLength(0)),
      (#"{"TransCode":1,"Data":""}"#, .invalidCiphertextLength(0)),
      (#"{"TransCode":1,"Data":"not!base64!!"}"#, .invalidBase64("illegal character at byte 2")),
    ]
    for (body, want) in refusals {
      try await withFakeECPay(answering: FakeAnswer(body: body)) { fake in
        let client = try invoiceClient(fake.origin)
        await #expect(throws: want, "\(body)") {
          try await client.getIssue(relateNumber: "o1", now: fixedNow)
        }
      }
    }
    #expect(
      EcpayError.transCode(code: 0, message: "查無資料").description
        == "ecpay TransCode error: code=0 msg=查無資料")
    #expect(
      EcpayError.notAnEnvelope(body: "<html>Server Error</html>").description
        == #"ecpay: body is not an AES-JSON envelope: "<html>Server Error</html>""#)

    let notJSON = try ecpayAESEncrypt(
      plaintext: Array("not-json".utf8), key: invoiceKeyBytes, iv: invoiceIVBytes)
    #expect(throws: EcpayError.invalidJSON("malformed")) {
      try decodeEnvelope(
        body: #"{"TransCode":1,"Data":"\#(notJSON)"}"#, key: invoiceKeyBytes, iv: invoiceIVBytes)
    }
  }

  // ecpay-rs tests/invoice_apis.rs: invoice_issue_family_rejects_a_negative_sales_amount; tests/float_wire.rs:
  // exponent_notation_is_rejected_so_the_wire_form_is_version_stable.
  @Test func issueRefusesANegativeAmountAndANumberItCannotWriteBeforeSending() async throws {
    try await withFakeECPay(answering: FakeAnswer(status: 500)) { fake in
      let client = try invoiceClient(fake.origin)
      await #expect(throws: EcpayError.validation("SalesAmount cannot be negative.")) {
        try await client.issue(IssueInvoiceInput(salesAmount: -1), now: fixedNow)
      }
      await #expect(
        throws: EcpayError.invalidWireFloat(
          "float money value 1e-07 renders in exponent notation (e-7), which this package refuses to put on the wire unverified; use a value within the field's documented range"
        )
      ) {
        try await client.issue(
          IssueInvoiceInput(items: [EcpayInvoiceItem(itemPrice: 1e-7)]), now: fixedNow)
      }
      await #expect(
        throws: EcpayError.invalidWireFloat(
          "float money value 1e+16 renders in exponent notation (e16), which this package refuses to put on the wire unverified; use a value within the field's documented range"
        )
      ) {
        try await client.issue(
          IssueInvoiceInput(items: [EcpayInvoiceItem(itemPrice: 1e16)]), now: fixedNow)
      }
      #expect(fake.received.isEmpty)
    }
  }
}

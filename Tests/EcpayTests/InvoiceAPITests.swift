import Foundation
import Testing

@testable import Ecpay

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
      let issued = try await client.issueInvoice(shapedIssueInput(), now: fixedNow)
      #expect(
        issued
          == EcpayIssueInvoiceOutput(
            rtnCode: 1, rtnMsg: "開立發票成功", invoiceNo: "AB12345678",
            invoiceDate: "2024-01-02 15:04:05", randomNumber: "1234"))
      // the day of the answer's InvoiceDate, 2024-01-02 15:04:05, is what goes to ECPay
      let voided = try await client.voidInvoice(
        #require(issued.numberAndDay), reason: "註銷訂單", now: fixedNow)
      #expect(voided == EcpayVoidInvoiceOutput(rtnCode: 1, rtnMsg: "作廢成功", invoiceNo: "AB12345678"))

      let requests = fake.received
      #expect(requests.map(\.path) == ["/Issue", "/Invalid"])
      for (request, data) in zip(requests, [shapedIssueCiphertext, invalidCiphertext]) {
        #expect(request.method == "POST")
        #expect(request.header("content-type") == "application/json; charset=utf-8")
        #expect(request.header("connection") == "close")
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
  @Test func lookUpInvoiceReadsECPaysFieldNamesNullsRepeatedNamesAndLooseValues() async throws {
    let reply =
      #"{"RtnCode":2,"IIS_Number":"first","RtnCode":1,"RtnMsg":"ok","IIS_Number":"AB12345678","IIS_Create_Date":"2024-01-02 15:04:05","IIS_Relate_Number":"o1","IIS_Issue_Status":"1","IIS_Invalid_Status":"0","IIS_Mer_ID":"2000132","IIS_Remain_Allowance_Amt":100,"Items":[{"ItemSeq":1,"ItemName":"x","ItemCount":2,"ItemPrice":50,"ItemAmount":100,"ItemRemark":null,"ItemWord":null}],"QRCode_Left":"L","QRCode_Right":"R","PosBarCode":"P","IIS_Award_Flag":0,"IIS_Sales_Amount":"500","IIS_Category":null}"#
    let cipher = try ecpayAESEncrypt(
      plaintext: Array(phpURLEncode(reply).utf8), keys: stageInvoiceKeys())
    let envelope =
      #"{"PlatformID":null,"MerchantID":2000132,"RpHeader":null,"TransCode":1,"TransMsg":null,"Data":"\#(cipher)"}"#
    try await withFakeECPay(answering: FakeAnswer(body: envelope)) { fake in
      let out = try foundInvoice(
        in: await invoiceClient(fake.origin).lookUpInvoice(.relateNumber("o1"), now: fixedNow))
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
      #expect(out.iisUploadStatus == nil)

      let request = try #require(fake.received.first)
      #expect(request.path == "/GetIssue")
      #expect(
        request.text
          == #"{"PlatformID":"","MerchantID":"2000132","RqHeader":{"Timestamp":1788753600,"Revision":"3.0.0"},"Data":"\#(lookUpInvoiceCiphertext)"}"#
      )
    }

    for envelope in [
      #"{"PlatformID":0,"MerchantID":2000132,"RpHeader":{"Timestamp":1},"TransCode":1,"TransMsg":"OK","Data":"\#(cipher)"}"#,
      #"{"PlatformID":"3002607","MerchantID":"2000132","RpHeader":{"Timestamp":1},"TransCode":1,"TransMsg":"OK","Data":"\#(cipher)"}"#,
    ] {
      #expect(
        try decodeEnvelope(body: envelope, of: .getIssue, keys: stageInvoiceKeys()).member(
          "RtnMsg") == .string("ok"))
    }
  }

  @Test func lookUpInvoiceReturnsEachMemberECPaysDocumentNamesUnderItsOwnName() throws {
    // The names, and which of them are numbers, are those of "Data參數說明" in ECPay's document of GetIssue
    // (https://developers.ecpay.com.tw/7923/, read 2026-12-24), in its order; the values are made up, and no two
    // members have the same one, so that a member read under another's name is seen. The document's own example calls the
    // remark IIS_Comment, where its table and stage say InvoiceRemark.
    let reply = #"""
      {"RtnCode":1,"RtnMsg":"查詢成功","IIS_Mer_ID":"2000132","ChannelPartner":"3","IIS_Number":"UV11100012",
      "IIS_Relate_Number":"20181028000000020","IIS_Customer_ID":"customer-7","IIS_Identifier":"0000000000",
      "IIS_Customer_Name":"綠界科技股份有限公司","IIS_Customer_Addr":"106台北市南港區發票街1號1樓",
      "IIS_Customer_Phone":"0912345678","IIS_Customer_Email":"buyer@example.com","IIS_Clearance_Mark":"2",
      "IIS_Type":"07","IIS_Category":"B2C","IIS_Tax_Type":"9","ZeroTaxRateReason":"71","SpecialTaxType":8,
      "IIS_Tax_Rate":0.050,"IIS_Tax_Amount":5,"IIS_Sales_Amount":100,"IIS_Check_Number":"P","IIS_Carrier_Type":"4",
      "IIS_Carrier_Num":"/1234567","IIS_Love_Code":"168001","IIS_IP":"192.0.2.1",
      "IIS_Create_Date":"2019-09-17 17:17:31","IIS_Issue_Status":"1","IIS_Invalid_Status":"0",
      "IIS_Upload_Status":"uploaded","IIS_Upload_Date":"2019-09-18 01:02:03","IIS_Turnkey_Status":"C",
      "IIS_Remain_Allowance_Amt":95,"IIS_Print_Flag":"6","IIS_Award_Flag":"X","IIS_Award_Type":"12",
      "Items":[{"ItemSeq":4,"ItemName":"item01","ItemCount":2,"ItemWord":"件","ItemPrice":50.5,"ItemTaxType":"3",
      "ItemAmount":101,"ItemRemark":"item01_desc"}],
      "IIS_Random_Number":"6866","InvoiceRemark":"發票備註","PosBarCode":"10810UV111000126866",
      "QRCode_Left":"left","QRCode_Right":"right"}
      """#
    let parsed = try parseJSON(reply.utf8)
    guard case .object(let members) = parsed else {
      Issue.record(
        "parseJSON read the reply that this test gives as \(text(parsed)), where an object was wanted"
      )
      return
    }
    let shared = Dictionary(grouping: members) { String(decoding: $0.value.bytes(), as: UTF8.self) }
      .filter { $0.value.count > 1 }.mapValues { $0.map(\.name) }
    #expect(shared == [:], "members that share a value: give each its own")
    let out = try decodeLookUpInvoiceOutput(
      parseJSON(reply.utf8), askedFor: .relateNumber("20181028000000020"))
    func string(_ content: String) -> EcpayLooseValue { EcpayLooseValue(value: .string(content)) }
    func number(_ literal: String) -> EcpayLooseValue {
      EcpayLooseValue(value: .number(JSONNumber(unchecked: literal)))
    }
    #expect(
      out
        == .invoice(
          EcpayFoundInvoice(
            standing: .stands, rtnMsg: "查詢成功", iisMerID: string("2000132"),
            channelPartner: "3",
            iisNumber: "UV11100012", iisRelateNumber: "20181028000000020",
            iisCustomerID: "customer-7", iisIdentifier: "0000000000",
            iisCustomerName: "綠界科技股份有限公司", iisCustomerAddr: "106台北市南港區發票街1號1樓",
            iisCustomerPhone: "0912345678", iisCustomerEmail: "buyer@example.com",
            iisClearanceMark: "2", iisType: "07", iisCategory: string("B2C"), iisTaxType: "9",
            zeroTaxRateReason: "71", specialTaxType: number("8"), iisTaxRate: number("0.050"),
            iisTaxAmount: number("5"), iisSalesAmount: number("100"), iisCheckNumber: "P",
            iisCarrierType: "4", iisCarrierNum: "/1234567", iisLoveCode: "168001",
            iisIP: "192.0.2.1", iisCreateDate: "2019-09-17 17:17:31",
            iisIssueStatus: string("1"), iisInvalidStatus: string("0"),
            iisUploadStatus: string("uploaded"), iisUploadDate: "2019-09-18 01:02:03",
            iisTurnkeyStatus: "C", iisRemainAllowanceAmt: number("95"), iisPrintFlag: "6",
            iisAwardFlag: string("X"), iisAwardType: string("12"),
            items: [
              EcpayInvoiceItem(
                itemSeq: 4, itemName: "item01", itemCount: 2, itemWord: "件", itemPrice: 50.5,
                itemTaxType: .free, itemAmount: 101, itemRemark: "item01_desc")
            ],
            iisRandomNumber: "6866", invoiceRemark: "發票備註",
            posBarCode: "10810UV111000126866", qrCodeLeft: "left", qrCodeRight: "right")))
  }

  @Test func lookUpInvoiceReadsNamesByTheirExactCaseAndRefusesAValueOfTheWrongKind() async throws {
    func lookUpInvoice(_ payload: JSONValue) async throws -> EcpayLookUpInvoiceOutput {
      try await withFakeECPay(answering: FakeAnswer(body: try encryptedEnvelope(payload))) { fake in
        try await invoiceClient(fake.origin).lookUpInvoice(.relateNumber("o1"), now: fixedNow)
      }
    }
    let lowercase = try await lookUpInvoice(
      .object([.init("RtnCode", .int(2)), .init("rtnmsg", .string("X"))]))
    #expect(lowercase == .noInvoice(message: ""))

    let nulls = try foundInvoice(
      in: await lookUpInvoice(
        .object([
          .init("RtnCode", .int(1)), .init("IIS_Relate_Number", .string("o1")),
          .init("IIS_Number", .string("AB12345678")), .init("Items", .null),
          .init("IIS_Customer_Name", .null),
          .init("IIS_Issue_Status", .int(1)), .init("IIS_Invalid_Status", .int(0)),
        ])))
    #expect(nulls.iisCustomerName == "")
    #expect(nulls.items == nil)

    let found = EcpayInvoiceNamedInReply.theOneTheCallWasAbout(
      EcpayPartlyReadInvoice(invoiceNo: "AB12345678", invoiceDate: nil, standing: .stands))
    let refusals: [(json: String, reason: String, invoice: EcpayInvoiceNamedInReply?)] = [
      (#"{"rtncode":1}"#, "RtnCode is missing, where a whole number was wanted", nil),
      (#"{"RtnCode":null}"#, "RtnCode is null, where a whole number was wanted", nil),
      (#"{"RtnCode":"1"}"#, "RtnCode is a string, where a whole number was wanted", nil),
      (
        #"{"RtnCode":1.5}"#,
        "RtnCode is a number written with a fraction or an exponent, where a whole number was wanted",
        nil
      ),
      (
        #"{"RtnCode":1,"IIS_Relate_Number":"o1","IIS_Number":"AB12345678","IIS_Issue_Status":"1","IIS_Invalid_Status":"0","Items":"x"}"#,
        "Items is a string, where an array or null was wanted", found
      ),
      (
        #"{"RtnCode":1,"IIS_Relate_Number":"o1","IIS_Number":"AB12345678","IIS_Issue_Status":"1","IIS_Invalid_Status":"0","Items":[1]}"#,
        "item 1 of Items is a number, where an object was wanted", found
      ),
      (
        #"{"RtnCode":1,"IIS_Relate_Number":"o1","IIS_Number":"AB12345678","IIS_Issue_Status":"1","IIS_Invalid_Status":"0","Items":[{},{"ItemPrice":"5"}]}"#,
        "ItemPrice of item 2 of Items is a string, where a finite number or null was wanted",
        found
      ),
      (
        #"{"RtnCode":1,"IIS_Relate_Number":"o1","IIS_Issue_Status":"1","IIS_Invalid_Status":"0","IIS_Number":5}"#,
        "IIS_Number is a number, where a string with the invoice's number was wanted",
        .theOneTheCallWasAboutWithNoNumber(invoiceDate: nil, standing: .stands)
      ),
      ("[]", "it is an array, where an object was wanted", nil),
    ]
    for (json, reason, invoice) in refusals {
      await #expect(
        throws: EcpayError.unexpectedReply(call: .getIssue, reason: reason, invoice: invoice)
      ) {
        try await lookUpInvoice(parseJSON(json.utf8))
      }
    }
  }

  // ecpay-rs tests/invoice_apis.rs: commands_raise_api_errors_and_hit_their_action_names,
  // queries_return_rtn_code_verbatim_and_hit_their_action_names,
  // issue_surfaces_api_and_transcode_failures_as_errors.
  @Test func issueAndInvalidThrowARtnCodeOtherThan1AndGetIssueReturns2AsNoInvoice() async throws {
    let rejected = try encryptedEnvelope(
      .object([.init("RtnCode", .int(2)), .init("RtnMsg", .string("mock rejection"))]))
    try await withFakeECPay(answering: FakeAnswer(body: rejected)) { fake in
      let client = try invoiceClient(fake.origin)
      await #expect(throws: EcpayError.api(call: .issue, code: 2, message: "mock rejection")) {
        try await client.issueInvoice(blankIssueInput(), now: fixedNow)
      }
      await #expect(throws: EcpayError.api(call: .invalid, code: 2, message: "mock rejection")) {
        try await client.voidInvoice(numberAndDay(), reason: "r", now: fixedNow)
      }
      let queried = try await client.lookUpInvoice(.relateNumber("o1"), now: fixedNow)
      #expect(queried == .noInvoice(message: "mock rejection"))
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
        .transCode(call: .getIssue, code: 0, message: "查無資料")
      ),
      (
        #"{"TransCode":128,"TransMsg":"System exception","Data":"x"}"#,
        .transCode(call: .getIssue, code: 128, message: "System exception")
      ),
      (#"{"TransCode":0}"#, .transCode(call: .getIssue, code: 0, message: "")),
      (
        #"{"TransCode":104,"TransMsg":"m","Data":5}"#,
        .transCode(call: .getIssue, code: 104, message: "m")
      ),
      (#"{}"#, .notAnEnvelope(call: .getIssue, body: #"{}"#)),
      (
        #"{"RtnCode":1,"Data":"x"}"#,
        .notAnEnvelope(call: .getIssue, body: #"{"RtnCode":1,"Data":"x"}"#)
      ),
      (
        "<html>Server Error</html>",
        .notAnEnvelope(call: .getIssue, body: "<html>Server Error</html>")
      ),
      (#"{"TransCode":"1"}"#, .notAnEnvelope(call: .getIssue, body: #"{"TransCode":"1"}"#)),
      (#"{"TransCode":1.0}"#, .notAnEnvelope(call: .getIssue, body: #"{"TransCode":1.0}"#)),
      (
        #"{"TransCode":1,"Data":5}"#,
        .notAnEnvelope(call: .getIssue, body: #"{"TransCode":1,"Data":5}"#)
      ),
      (#"{"TransCode":0,"TransMsg":5}"#, .transCode(call: .getIssue, code: 0, message: "5")),
      (#"[]"#, .notAnEnvelope(call: .getIssue, body: #"[]"#)),
      (#"{"TransCode":1}"#, unreadable(.getIssue, .length)),
      (#"{"TransCode":1,"Data":""}"#, unreadable(.getIssue, .length)),
      (#"{"TransCode":1,"Data":"not!base64!!"}"#, unreadable(.getIssue, .base64)),
    ]
    for (body, want) in refusals {
      try await withFakeECPay(answering: FakeAnswer(body: body)) { fake in
        let client = try invoiceClient(fake.origin)
        await #expect(throws: want, "\(body)") {
          try await client.lookUpInvoice(.relateNumber("o1"), now: fixedNow)
        }
      }
    }
    let notJSON = try ecpayAESEncrypt(
      plaintext: Array("not-json".utf8), keys: stageInvoiceKeys())
    #expect(throws: unreadable(.getIssue, .json)) {
      try decodeEnvelope(
        body: #"{"TransCode":1,"Data":"\#(notJSON)"}"#, of: .getIssue, keys: stageInvoiceKeys())
    }
  }

  // ecpay-rs tests/invoice_apis.rs: invoice_issue_family_rejects_a_negative_sales_amount; tests/float_wire.rs:
  // exponent_notation_is_rejected_so_the_wire_form_is_version_stable.
  @Test func issueRefusesAnEmptyRelateNumberANegativeAmountAndANumberItCannotWriteBeforeSending()
    async throws
  {
    try await withFakeECPay(answering: FakeAnswer(status: 500)) { fake in
      let client = try invoiceClient(fake.origin)
      await #expect(
        throws: EcpayError.validation(
          call: .issue,
          "the RelateNumber is empty: give the shop's own number of the invoice, which differs from every other by more than letter case"
        )
      ) {
        try await client.issueInvoice(blankIssueInput { $0.relateNumber = "" }, now: fixedNow)
      }
      await #expect(
        throws: EcpayError.validation(
          call: .issue,
          "the SalesAmount is -1: give the invoice's total with tax, a whole number from 0")
      ) {
        try await client.issueInvoice(blankIssueInput { $0.salesAmount = -1 }, now: fixedNow)
      }
      // the digits of each number are those of ECPay's document of Issue
      let unwritable: [(item: EcpayInvoiceItem, reason: String)] = [
        (
          blankItem { $0.itemCount = 1e16 },
          "the ItemCount of item 2 is 1e+16: give 0, or a number from 0.00001 up to under 100000000 (ECPay takes 8 digits before the point and 7 after it at most)"
        ),
        (
          blankItem { $0.itemPrice = 1e-7 },
          "the ItemPrice of item 2 is 1e-07: give 0, or a number from 0.00001 up to under 10000000000 (ECPay takes 10 digits before the point and 7 after it at most)"
        ),
        (
          blankItem { $0.itemAmount = 1e16 },
          "the ItemAmount of item 2 is 1e+16: give 0, or a number from 0.00001 up to under 1000000000000 (ECPay takes 12 digits before the point and 7 after it at most)"
        ),
        (
          blankItem { $0.itemAmount = .infinity },
          "the ItemAmount of item 2 is inf: give a finite number"
        ),
      ]
      for (item, reason) in unwritable {
        await #expect(throws: EcpayError.validation(call: .issue, reason)) {
          try await client.issueInvoice(
            blankIssueInput { $0.items = [blankItem(), item] }, now: fixedNow)
        }
      }
      #expect(fake.received.isEmpty)
    }
  }
}

@Suite struct EcpayInvoiceNumberAndDayTests {
  @Test func theDayIsTheOneThatADayOrADayAndATimeBeginsWithInEitherOfECPaysFormats() {
    for (issuedAt, day) in [
      ("2024-01-02", "2024-01-02"), ("2024-01-02 15:04:05", "2024-01-02"),
      ("2024/01/02", "2024/01/02"), ("2024/01/02 15:04:05", "2024/01/02"),
      ("2024-01-02 ", "2024-01-02"),
    ] {
      let invoice = EcpayInvoiceNumberAndDay(number: "AB12345678", issuedAt: issuedAt)
      #expect(invoice == numberAndDay("AB12345678", day), "\(issuedAt)")
    }
  }

  @Test func noNumberOrNoDayThatStandsAloneIsNoInvoice() {
    #expect(EcpayInvoiceNumberAndDay(number: "", issuedAt: "2024-01-02") == nil)
    for issuedAt in [
      "", " ", "20240102", "20240102 15:04:05", "2024-1-2", "2024-1-2 15:04", "2024-01-0",
      "2024-01-021", "2024-01-02T15:04:05", "2024-01-02\u{301}", "2024-01-02\t15:04:05",
      " 2024-01-02", "2024-01/02", "2024.01.02", "2024 01 02", "02-01-2024", "aaaa-bb-cc",
      "２０２４-01-02",
    ] {
      #expect(
        EcpayInvoiceNumberAndDay(number: "AB12345678", issuedAt: issuedAt) == nil,
        "\(issuedAt.debugDescription)")
    }
  }

  @Test func whatECPayAnswersAboutAnInvoiceGivesItAsItIsVoidedAndLookedUp() {
    for (date, day) in [
      ("2024-01-02 15:04:05", "2024-01-02"), ("2024/01/02 15:04:05", "2024/01/02"), ("", nil),
      ("d", nil),
    ] as [(String, String?)] {
      let want = day.map { numberAndDay("AB12345678", $0) }
      let issued = blankIssueOutput {
        $0.invoiceNo = "AB12345678"
        $0.invoiceDate = date
      }
      #expect(issued.numberAndDay == want, "\(date)")
      let found = blankFoundInvoice {
        $0.iisNumber = "AB12345678"
        $0.iisCreateDate = date
      }
      #expect(found.numberAndDay == want, "\(date)")
      let read = EcpayPartlyReadInvoice(
        invoiceNo: "AB12345678", invoiceDate: date, standing: nil)
      #expect(read.numberAndDay == want, "\(date)")
    }
    let undated = EcpayPartlyReadInvoice(invoiceNo: "AB12345678", invoiceDate: nil, standing: nil)
    #expect(undated.numberAndDay == nil)
  }
}

@Suite struct InvoiceReplyTests {
  /// What each of the three calls throws when ECPay answers `body` with `status`, nil for one that takes it: an `Issue` of
  /// the RelateNumber o1, an `Invalid` of the invoice AB12345678 and a `GetIssue` of o1.
  private func errors(answering body: String, status: Int = 200) async throws -> [EcpayError?] {
    func error<Output>(of call: () async throws(EcpayError) -> Output) async -> EcpayError? {
      do {
        _ = try await call()
        return nil
      } catch {
        return error
      }
    }
    return try await withFakeECPay(answering: FakeAnswer(status: status, body: body)) { fake in
      let client = try invoiceClient(fake.origin)
      let issue = await error { () async throws(EcpayError) in
        try await client.issueInvoice(blankIssueInput(), now: fixedNow)
      }
      let invalid = await error { () async throws(EcpayError) in
        try await client.voidInvoice(numberAndDay(), reason: "r", now: fixedNow)
      }
      let lookUpInvoice = await error { () async throws(EcpayError) in
        try await client.lookUpInvoice(.relateNumber("o1"), now: fixedNow)
      }
      try #require(fake.received.map(\.path) == ["/Issue", "/Invalid", "/GetIssue"])
      return [issue, invalid, lookUpInvoice]
    }
  }

  // The three bodies are stage's own, as it sent them on 2026-12-12: an unknown RelateNumber, an Issue it refused,
  // and a Timestamp of 2020, which came with status 500.
  @Test func theEnvelopesStageSendsAreReadAsStageMeansThem() async throws {
    let unknown =
      #"{"PlatformID":0,"MerchantID":2000132,"RpHeader":{"Timestamp":1797017475,"RqID":"64ef45a3-4899-4d5c-875a-bf034024921e","Revision":"3.0.0"},"TransCode":1,"TransMsg":"Success","Data":"6xafbXXjyQnBuHWKr5nDl2rWOOa0lucvsiBoUCjIe47TY2551wGzW3WmdZAryQXn/IWz8Ctrnd3zBvkZRNgl3tQynGPuZkYu52+NYo7fQxumv0bVTyCvRrFwh1U0GBOpc9XKN5g9N264gxa64+huV1A6nv8l3cc5VGnvesXQAE2tQRAVAYmtIsxZg28XpRmmdh5SmcsWZlb6dIL/hs06PQ=="}"#
    let refused =
      #"{"PlatformID":0,"MerchantID":2000132,"RpHeader":{"Timestamp":1797017474,"RqID":"6555e8c8-9a25-4d8a-aecb-4c4e586f4eb7","Revision":"3.0.0"},"TransCode":1,"TransMsg":"Success","Data":"6xafbXXjyQnBuHWKr5nDl8hen9Xvlr67ASC3qQld+/miXANEP5tLyQEHYPUX5FaWgvcuN6Oc23t177dEeS9zrXbevR1G7ZDe6eyKrbuyY6ylqUlRpxOk/AcTcQgxEEkw/uALCTznQtfmp+Ey8dnlqLjOAS7xkSVXxEIs0E6XAlNY7HblA0hq3i7dbNBHmCTGOtpLYmsZw/8uDkResJEqima+Fle4lCH/FSDbF5nrA/BWkL942rFACzPv8LAOlAPWZ83PT2r+w67cMjQUCGYcazYXokqENB8hGL5wLGt6Hrs="}"#
    let stale =
      #"{"PlatformID":0,"MerchantID":2000132,"RpHeader":{"Timestamp":1797017475,"RqID":null,"Revision":"3.0.0"},"TransCode":104,"TransMsg":"Timestamp is over 10 minutes than it just produced.","Data":null}"#
    // ECPay writes its own escapes in lowercase (`%7b%22RtnCode%22%3a2%2c..`): OpenSSL shows it.
    #expect(
      try ecpayAESDecrypt(
        ciphertext:
          "6xafbXXjyQnBuHWKr5nDl2rWOOa0lucvsiBoUCjIe47TY2551wGzW3WmdZAryQXn/IWz8Ctrnd3zBvkZRNgl3tQynGPuZkYu52+NYo7fQxumv0bVTyCvRrFwh1U0GBOpc9XKN5g9N264gxa64+huV1A6nv8l3cc5VGnvesXQAE2tQRAVAYmtIsxZg28XpRmmdh5SmcsWZlb6dIL/hs06PQ==",
        keys: stageInvoiceKeys())
        == "%7b%22RtnCode%22%3a2%2c%22RtnMsg%22%3a%22%e6%9f%a5%e7%84%a1%e7%99%bc%e7%a5%a8%e8%b3%87%e6%96%99%ef%bc%8c%e8%ab%8b%e9%87%8d%e6%96%b0%e7%a2%ba%e8%aa%8d%22%7d"
    )
    try await withFakeECPay(answering: FakeAnswer(body: unknown)) { fake in
      let out = try await invoiceClient(fake.origin).lookUpInvoice(
        .relateNumber("o1"), now: fixedNow)
      #expect(out == .noInvoice(message: "查無發票資料，請重新確認"))
    }
    try await withFakeECPay(answering: FakeAnswer(body: refused)) { fake in
      let client = try invoiceClient(fake.origin)
      await #expect(throws: EcpayError.api(call: .issue, code: 2_001_096, message: "載具類別格式錯誤")) {
        try await client.issueInvoice(blankIssueInput(), now: fixedNow)
      }
    }
    for status in [500, 200] {
      #expect(
        try await errors(answering: stale, status: status)
          == [EcpayCall.issue, .invalid, .getIssue].map {
            .transCode(
              call: $0, code: 104, message: "Timestamp is over 10 minutes than it just produced.")
          }, "status \(status)")
    }
  }

  @Test func aTransCodeIsARefusalWithStatus200OnlyWhereECPayIsKnownToHaveDoneNothing() async throws
  {
    let outcomes: [(code: Int64, outcome: EcpayRequestOutcome)] = [
      (104, .refused), (110, .refused), (-1, .unknown), (0, .unknown), (2, .unknown),
      (103, .unknown), (105, .unknown), (128, .unknown), (999, .unknown),
    ]
    for (code, outcome) in outcomes {
      let answered = try await errors(
        answering: #"{"TransCode":\#(code),"TransMsg":"m","Data":null}"#, status: 200)
      #expect(
        answered
          == [EcpayCall.issue, .invalid, .getIssue].map {
            .transCode(call: $0, code: code, message: "m")
          })
      #expect(answered.map { $0?.requestOutcome } == [outcome, outcome, outcome], "\(code)")
    }
  }

  @Test func anAnswerWithAStatusOtherThan2xxIsARefusalOnlyWithATransCodeThatIsKnownToBeOne()
    async throws
  {
    let calls: [EcpayCall] = [.issue, .invalid, .getIssue]
    for (status, code) in [(500, 104), (500, 110), (400, 110)] as [(Int, Int64)] {
      let refused = try await errors(
        answering: #"{"TransCode":\#(code),"TransMsg":"m","Data":null}"#, status: status)
      #expect(refused == calls.map { .transCode(call: $0, code: code, message: "m") })
      #expect(refused.map { $0?.requestOutcome } == [.refused, .refused, .refused])
    }
    for body in [
      #"{"TransCode":999,"TransMsg":"m","Data":null}"#, #"{"TransCode":1,"TransMsg":"m"}"#,
      #"{"TransCode":"104"}"#, "TransCode 104", "",
    ] {
      let unknown = try await errors(answering: body, status: 500)
      #expect(
        unknown == calls.map { .httpStatus(call: $0, status: 500, body: .text(body)) }, "\(body)")
      #expect(unknown.map { $0?.requestOutcome } == [.unknown, .unknown, .unknown], "\(body)")
    }
  }

  @Test func whatNobodyReadsOfAnEnvelopeDoesNotThrowItsAnswerAway() async throws {
    let data = try stageInvoiceKeys().encryptData(
      json: #"{"RtnCode":1,"InvoiceNo":"AB12345678"}"#)
    for unread in [
      #""RpHeader":{"Timestamp":"1525169058"}"#, #""RpHeader":{"Timestamp":1.5}"#,
      #""RpHeader":{"Timestamp":null,"RqID":null}"#, #""RpHeader":[]"#, #""RpHeader":null"#,
      #""RpHeader":"x""#, #""RqHeader":[]"#, #""TransMsg":5"#, #""TransMsg":{"a":null}"#,
      #""PlatformID":{},"MerchantID":[]"#,
    ] {
      let body = #"{\#(unread),"TransCode":1,"Data":"\#(data)"}"#
      try await withFakeECPay(answering: FakeAnswer(body: body)) { fake in
        let issued = try await invoiceClient(fake.origin).issueInvoice(
          blankIssueInput(), now: fixedNow)
        #expect(issued.invoiceNo == "AB12345678", "\(unread)")
      }
    }
  }

  // ecpay-rs tests/invoice_apis.rs: undecodable_data_is_an_error, issue_surfaces_api_and_transcode_failures_as_errors.
  @Test func everyCallRefusesDataItCannotReadAndAnEnvelopeThatIsNotOne() async throws {
    // `{"MerchantID":"3002607","RespondType":"JSON"}` under 3002607's payment keys (ECPay's published vector):
    // not what the invoice keys decrypt.
    let otherKeys =
      "udqjXgM+7Q6lCrrculcvzUFnN5zv0ibax1glKFxrORoO0sl6pcoib/QDYPKCAP57ME4+3Yo84XmyabVFnxriMTuy9JK/RXS7DtEOvF+PUoU="
    let notJSON = try ecpayAESEncrypt(
      plaintext: Array("not-json".utf8), keys: stageInvoiceKeys())
    let cases: [(body: String, want: (EcpayCall) -> EcpayError)] = [
      (#"{"TransCode":1,"TransMsg":"OK","Data":"\#(otherKeys)"}"#, { unreadable($0, .padding) }),
      (
        #"{"TransCode":1,"TransMsg":"OK","Data":"\#(notJSON)"}"#, { unreadable($0, .json) }
      ),
      (
        #"{"TransCode":110,"TransMsg":"The parameter [Data] decrypt fail.","Data":null}"#,
        { .transCode(call: $0, code: 110, message: "The parameter [Data] decrypt fail.") }
      ),
      (#"{"TransCode":1,"TransMsg":"OK","Data":null}"#, { unreadable($0, .length) }),
      (
        #"{"MerchantID":null,"TransCode":0,"TransMsg":null,"Data":null}"#,
        { .transCode(call: $0, code: 0, message: "") }
      ),
      (
        #"{"MerchantID":"2000132","TransCode":null,"Data":"x"}"#,
        { .notAnEnvelope(call: $0, body: #"{"MerchantID":"2000132","TransCode":null,"Data":"x"}"#) }
      ),
    ]
    for (body, want) in cases {
      #expect(
        try await errors(answering: body) == [EcpayCall.issue, .invalid, .getIssue].map(want),
        "\(body)")
    }
  }

  // ecpay-rs tests/ecpay.rs: test_response_decode_null_fields_are_zero_values.
  @Test func aNullFieldOfAnIssueOrInvalidReplyIsReadAsEmptyAndAMessageOfAnyKindAsText() async throws
  {
    let nulls = try encryptedEnvelope(
      json:
        #"{"RtnCode":1,"RtnMsg":null,"InvoiceNo":"AB12345678","InvoiceDate":null,"RandomNumber":null}"#
    )
    try await withFakeECPay(answering: FakeAnswer(body: nulls)) { fake in
      let issued = try await invoiceClient(fake.origin).issueInvoice(
        blankIssueInput(), now: fixedNow)
      #expect(
        issued
          == blankIssueOutput {
            $0.rtnCode = 1
            $0.invoiceNo = "AB12345678"
          })
    }
    let unnamed = try encryptedEnvelope(json: #"{"RtnCode":1,"RtnMsg":{"a":1},"InvoiceNo":null}"#)
    try await withFakeECPay(answering: FakeAnswer(body: unnamed)) { fake in
      let voided = try await invoiceClient(fake.origin).voidInvoice(
        numberAndDay(), reason: "r", now: fixedNow)
      #expect(
        voided
          == blankVoidOutput {
            $0.rtnCode = 1
            $0.rtnMsg = #"{"a":1}"#
          })
    }
    #expect(
      try await errors(
        answering: encryptedEnvelope(json: #"{"RtnCode":7,"RtnMsg":5,"InvoiceNo":5}"#)
      )
      .prefix(2) == [
        .api(call: .issue, code: 7, message: "5"), .api(call: .invalid, code: 7, message: "5"),
      ])
  }

  @Test func anAnswerWithNoRtnCodeIsAnErrorOfEachCallAndNeverTheCode0() async throws {
    let missing = "RtnCode is missing, where a whole number was wanted"
    // an empty number names no invoice, as no number does
    for json in [#"{"RtnMsg":"m"}"#, #"{"InvoiceNo":"","IIS_Number":""}"#] {
      #expect(
        try await errors(answering: encryptedEnvelope(json: json))
          == [EcpayCall.issue, .invalid, .getIssue].map {
            .unexpectedReply(call: $0, reason: missing, invoice: nil)
          }, "\(json)")
    }
    #expect(
      try await errors(answering: encryptedEnvelope(json: #"{"RtnCode":null,"RtnMsg":"m"}"#))
        == [EcpayCall.issue, .invalid, .getIssue].map {
          .unexpectedReply(
            call: $0, reason: "RtnCode is null, where a whole number was wanted", invoice: nil)
        })
  }

  @Test func anInvoiceIsNotKnownToBeTheOneOfTheCallWhereTheRtnCodeCannotBeRead() async throws {
    // each answer names the invoice of the call by all that the call named it by, and lacks the RtnCode alone
    for (member, found) in [
      ("", "missing"), (#""RtnCode":null,"#, "null"), (#""RtnCode":"1","#, "a string"),
      (#""RtnCode":1.5,"#, "a number written with a fraction or an exponent"),
    ] {
      let ended = try await errors(
        answering: encryptedEnvelope(
          json:
            #"{\#(member)"InvoiceNo":"AB12345678","IIS_Relate_Number":"o1","IIS_Number":"AB12345678"}"#
        ))
      #expect(
        ended
          == [EcpayCall.issue, .invalid, .getIssue].map {
            .unexpectedReply(
              call: $0, reason: "RtnCode is \(found), where a whole number was wanted",
              invoice: .notKnownToBeTheOneTheCallWasAbout(invoiceNo: "AB12345678"))
          })
      #expect(ended.map { $0?.requestOutcome } == [.unknown, .unknown, .unknown])
    }
  }

  @Test func anErrorSaysOfANumberWhatIsWrongWithItWhereItWasWanted() async throws {
    let isWrittenOtherwise = "is a number written with a fraction or an exponent"
    let isOutsideInt64 = "is a whole number outside the range of Int64"
    for (number, found) in [
      ("1.5", isWrittenOtherwise), ("1.0", isWrittenOtherwise), ("1e3", isWrittenOtherwise),
      ("1E3", isWrittenOtherwise), ("9223372036854775808", isOutsideInt64),
      ("-9223372036854775809", isOutsideInt64),
    ] {
      #expect(
        try await errors(answering: encryptedEnvelope(json: #"{"RtnCode":\#(number)}"#))
          == [EcpayCall.issue, .invalid, .getIssue].map {
            .unexpectedReply(
              call: $0, reason: "RtnCode \(found), where a whole number was wanted", invoice: nil)
          }, "\(number)")
    }

    let standing = EcpayInvoiceNamedInReply.theOneTheCallWasAbout(
      EcpayPartlyReadInvoice(invoiceNo: "AB12345678", invoiceDate: nil, standing: .stands))
    for (member, reason) in [
      (
        #""Items":[{"ItemSeq":1.5}]"#,
        "ItemSeq of item 1 of Items \(isWrittenOtherwise), where a whole number or null was wanted"
      ),
      (
        #""Items":[{"ItemSeq":9223372036854775808}]"#,
        "ItemSeq of item 1 of Items \(isOutsideInt64), where a whole number or null was wanted"
      ),
      (
        #""Items":[{"ItemPrice":1e999}]"#,
        "ItemPrice of item 1 of Items is a number outside the range of Double, where a finite number or null was wanted"
      ),
      (
        #""Items":[{"ItemPrice":-1e999}]"#,
        "ItemPrice of item 1 of Items is a number outside the range of Double, where a finite number or null was wanted"
      ),
      // where no number was wanted, it is wrong as a number, however it is written
      (
        #""Items":[{"ItemName":1.5}]"#,
        "ItemName of item 1 of Items is a number, where a string or null was wanted"
      ),
      (
        #""Items":9223372036854775808"#, "Items is a number, where an array or null was wanted"
      ),
    ] {
      let json =
        #"{"RtnCode":1,"IIS_Relate_Number":"o1","IIS_Number":"AB12345678","IIS_Issue_Status":"1","IIS_Invalid_Status":"0",\#(member)}"#
      #expect(
        throws: EcpayError.unexpectedReply(call: .getIssue, reason: reason, invoice: standing),
        "\(member)"
      ) {
        try decodeLookUpInvoiceOutput(parseJSON(json.utf8), askedFor: .relateNumber("o1"))
      }
    }
  }

  @Test func aLookUpsErrorSaysWhetherItsInvoiceIsKnownToBeTheOneAskedAbout() throws {
    let byRelateNumber = EcpayLookUpInvoiceQuery.relateNumber("o1")
    let byNumber = EcpayLookUpInvoiceQuery.invoice(numberAndDay())
    let known = EcpayInvoiceNamedInReply.theOneTheCallWasAbout(
      EcpayPartlyReadInvoice(invoiceNo: "AB12345678", invoiceDate: nil, standing: .stands))
    let notKnown = EcpayInvoiceNamedInReply.notKnownToBeTheOneTheCallWasAbout(
      invoiceNo: "AB12345678")
    let relateNumberIsANumber =
      "IIS_Relate_Number is a number, where a string or null was wanted"
    let itemsIsAString = "Items is a string, where an array or null was wanted"
    let priceIsAString =
      "ItemPrice of item 1 of Items is a string, where a finite number or null was wanted"
    let cases:
      [(
        query: EcpayLookUpInvoiceQuery, json: String, reason: String,
        invoice: EcpayInvoiceNamedInReply
      )] = [

        // the RelateNumber says whose invoice it is where the call named it by that, and is a later member where it did not
        (
          byRelateNumber, #"{"RtnCode":1,"IIS_Relate_Number":5,"IIS_Number":"AB12345678"}"#,
          relateNumberIsANumber, notKnown
        ),
        (
          byNumber,
          #"{"RtnCode":1,"IIS_Relate_Number":5,"IIS_Number":"AB12345678","IIS_Issue_Status":"1","IIS_Invalid_Status":"0"}"#,
          relateNumberIsANumber, known
        ),
        (
          byRelateNumber,
          #"{"RtnCode":1,"IIS_Relate_Number":"O1","IIS_Number":"AB12345678","IIS_Issue_Status":"1","IIS_Invalid_Status":"0","Items":"x"}"#,
          itemsIsAString, known
        ),
        (
          byNumber,
          #"{"RtnCode":1,"IIS_Number":"AB12345678","IIS_Issue_Status":"1","IIS_Invalid_Status":"0","Items":"x"}"#,
          itemsIsAString, known
        ),
        (
          byNumber,
          #"{"RtnCode":1,"IIS_Number":"AB12345678","IIS_Issue_Status":"1","IIS_Invalid_Status":"0","Items":[{"ItemPrice":"5"}]}"#,
          priceIsAString, known
        ),
      ]
    for (query, json, reason, invoice) in cases {
      let want = EcpayError.unexpectedReply(call: .getIssue, reason: reason, invoice: invoice)
      #expect(want.requestOutcome == .unknown)
      #expect(throws: want, "\(query) \(json)") {
        try decodeLookUpInvoiceOutput(parseJSON(json.utf8), askedFor: query)
      }
    }
  }

  @Test func anIssuedInvoicesErrorHasItsDateWhereTheAnswerGaveItAsAString() async throws {
    let date = "2024-01-02 15:04:05"
    for (member, reason, invoiceDate) in [
      (
        #""InvoiceDate":5"#, "InvoiceDate is a number, where a string or null was wanted", nil
      ),
      (
        #""InvoiceDate":5,"RandomNumber":"6866""#,
        "InvoiceDate is a number, where a string or null was wanted", nil
      ),
      (
        #""RandomNumber":6866,"InvoiceDate":"\#(date)""#,
        "RandomNumber is a number, where a string or null was wanted", date
      ),
      (
        #""InvoiceDate":"\#(date)","RandomNumber":6866"#,
        "RandomNumber is a number, where a string or null was wanted", date
      ),
      (
        #""InvoiceDate":"","RandomNumber":6866"#,
        "RandomNumber is a number, where a string or null was wanted", nil
      ),
      (
        #""InvoiceDate":null,"RandomNumber":6866"#,
        "RandomNumber is a number, where a string or null was wanted", nil
      ),
      (
        #""RandomNumber":6866"#, "RandomNumber is a number, where a string or null was wanted", nil
      ),
      // these are members of an answer to GetIssue
      (
        #""RandomNumber":6866,"IIS_Create_Date":"\#(date)","IIS_Issue_Status":"1","IIS_Invalid_Status":"0""#,
        "RandomNumber is a number, where a string or null was wanted", nil
      ),
    ] as [(String, String, String?)] {
      let ended = try await errors(
        answering: encryptedEnvelope(json: #"{\#(member),"RtnCode":1,"InvoiceNo":"AB12345678"}"#))
      #expect(
        ended.first
          == .unexpectedReply(
            call: .issue, reason: reason,
            invoice: .theOneTheCallWasAbout(
              EcpayPartlyReadInvoice(
                invoiceNo: "AB12345678", invoiceDate: invoiceDate, standing: nil))), "\(member)")
      #expect(ended.first??.requestOutcome == .unknown)
    }
  }

  @Test func anInvoiceThatIsIssuedWithNoNumberIsAnErrorThatSaysSoAndWhatIsWrongWithTheNumber()
    async throws
  {
    for (number, found) in [
      ("", "missing"), (#","InvoiceNo":null"#, "null"), (#","InvoiceNo":"""#, "an empty string"),
      (#","InvoiceNo":5"#, "a number"), (#","InvoiceNo":true"#, "true or false"),
      (#","InvoiceNo":["AB12345678"]"#, "an array"), (#","InvoiceNo":{}"#, "an object"),
    ] {
      for (date, invoiceDate) in [
        ("", nil), (#","InvoiceDate":"2024-01-02 15:04:05""#, "2024-01-02 15:04:05"),
      ] as [(String, String?)] {
        let ended = try await errors(
          answering: encryptedEnvelope(json: #"{"RtnCode":1\#(number)\#(date)}"#))
        #expect(
          ended.first
            == .unexpectedReply(
              call: .issue,
              reason: "InvoiceNo is \(found), where a string with the invoice's number was wanted",
              invoice: .theOneTheCallWasAboutWithNoNumber(invoiceDate: invoiceDate, standing: nil)),
          "\(number)")
        #expect(ended.first??.requestOutcome == .unknown)
      }
    }
  }

  // `Invalid` was asked about an invoice whose number the call had, so that its answer may leave the number out.
  @Test func anAnswerToInvalidMayLeaveTheNumberOutAndNotGiveItAsAnotherKind() async throws {
    for number in ["", #","InvoiceNo":null"#, #","InvoiceNo":"""#] {
      let ended = try await errors(answering: encryptedEnvelope(json: #"{"RtnCode":1\#(number)}"#))
      try #require(ended.count == 3)
      #expect(ended[1] == nil, "\(number)")
    }
    let ended = try await errors(
      answering: encryptedEnvelope(json: #"{"RtnCode":1,"InvoiceNo":5}"#))
    try #require(ended.count == 3)
    #expect(
      ended[1]
        == .unexpectedReply(
          call: .invalid, reason: "InvoiceNo is a number, where a string or null was wanted",
          invoice: nil))
  }

  // ecpay-rs tests/ecpay.rs: test_get_issue_output_unmarshal_inconsistent_types.
  @Test func lookUpInvoiceReadsAValueECPaySendsAsANumberOrAsAString() async throws {
    func lookUpInvoice(_ json: String) async throws -> EcpayFoundInvoice {
      try await withFakeECPay(answering: FakeAnswer(body: try encryptedEnvelope(json: json))) {
        fake in
        try foundInvoice(
          in: await invoiceClient(fake.origin).lookUpInvoice(.relateNumber("o1"), now: fixedNow))
      }
    }
    let numbers = try await lookUpInvoice(
      #"{"RtnCode":1,"IIS_Relate_Number":"o1","IIS_Number":"AB12345678","IIS_Mer_ID":2000132,"IIS_Issue_Status":1,"IIS_Invalid_Status":0,"IIS_Upload_Status":1,"IIS_Category":0,"IIS_Tax_Rate":0.05,"Items":[{"ItemSeq":1,"ItemName":"a","ItemCount":1,"ItemWord":"個","ItemPrice":100.5,"ItemTaxType":"3","ItemAmount":100,"ItemRemark":null}]}"#
    )
    #expect(numbers.iisMerID?.json == "2000132")
    #expect(numbers.iisMerID?.text == "2000132")
    #expect(numbers.iisIssueStatus?.text == "1")
    #expect(numbers.iisInvalidStatus?.text == "0")
    #expect(numbers.iisUploadStatus?.json == "1")
    #expect(numbers.iisCategory?.text == "0")
    #expect(numbers.iisTaxRate?.json == "0.05")
    #expect(
      numbers.items == [
        EcpayInvoiceItem(
          itemSeq: 1, itemName: "a", itemCount: 1, itemWord: "個", itemPrice: 100.5,
          itemTaxType: .free, itemAmount: 100)
      ])
    let strings = try await lookUpInvoice(
      #"{"RtnCode":1,"IIS_Relate_Number":"o1","IIS_Number":"AB12345678","IIS_Mer_ID":"2000132","IIS_Issue_Status":"1","IIS_Invalid_Status":"0","IIS_Upload_Status":"1","IIS_Category":"B2C","Items":[{"ItemTaxType":"x9"}]}"#
    )
    #expect(strings.iisMerID?.json == #""2000132""#)
    #expect(strings.iisMerID?.text == "2000132")
    #expect(strings.iisIssueStatus?.text == "1")
    #expect(strings.iisInvalidStatus?.json == #""0""#)
    #expect(strings.iisUploadStatus?.text == "1")
    #expect(strings.iisCategory?.text == "B2C")
    #expect(strings.items?.first?.itemTaxType == EcpayItemTaxType(rawValue: "x9"))
  }

  @Test func aLookUpSaysWhetherItsInvoiceStandsByEachPairOfStatusesAsNumbersAndAsStrings() throws {
    // The meanings are those of ECPay's document of GetIssue (https://developers.ecpay.com.tw/7923/, read 2026-12-25),
    // and the same in the older gw_i100, V 2.2.1: IIS_Issue_Status "1：發票開立" and "0：發票註銷", IIS_Invalid_Status
    // "1：已作廢時" and "0：未作廢".
    let pairs: [(issue: String, invalid: String, standing: EcpayInvoiceStanding)] = [
      ("1", "0", .stands), ("1", "1", .voided), ("0", "0", .cancelled),
      ("0", "1", .cancelledAndVoided),
    ]
    for (issue, invalid, standing) in pairs {
      for (issue, invalid) in [
        (issue, invalid), ("\"\(issue)\"", "\"\(invalid)\""), (issue, "\"\(invalid)\""),
        ("\"\(issue)\"", invalid),
      ] {
        let json =
          #"{"RtnCode":1,"IIS_Relate_Number":"o1","IIS_Number":"AB12345678","IIS_Issue_Status":\#(issue),"IIS_Invalid_Status":\#(invalid)}"#
        let found = try foundInvoice(
          in: decodeLookUpInvoiceOutput(parseJSON(json.utf8), askedFor: .relateNumber("o1")))
        #expect(found.standing == standing, "\(json)")
      }
    }
  }

  @Test func aLookUpThatFindsAnInvoiceAndDoesNotSayWhetherItStandsIsAnError() async throws {
    let faults: [(value: String?, reason: String)] = [
      (nil, "is missing"), ("null", "is null"), ("true", "is true or false"),
      ("[1]", "is an array"), (#"{"a":1}"#, "is an object"),
      // as ECPay wrote it, up to three characters that are printable ASCII
      ("2", "is 2"), ("1.0", "is 1.0"), ("-1", "is -1"), ("123", "is 123"),
      (#""2""#, #"is "2""#), (#""""#, #"is """#), (#"" 1""#, #"is " 1""#), (#""01""#, #"is "01""#),
      (#""ab~""#, #"is "ab~""#), (#""\"\\""#, #"is "\"\\""#),
      // and anything else by its kind alone
      ("1.00", "is a number not written as 1 or 0"), ("1234", "is a number not written as 1 or 0"),
      (#""abcd""#, "is a string not written as 1 or 0"),
      (#""已""#, "is a string not written as 1 or 0"),
      (#""a\n""#, "is a string not written as 1 or 0"),
      (#""\u007f""#, "is a string not written as 1 or 0"),
    ]
    for (member, other) in [
      ("IIS_Issue_Status", #""IIS_Invalid_Status":"0""#),
      ("IIS_Invalid_Status", #""IIS_Issue_Status":"1""#),
    ] {
      for (value, reason) in faults {
        let status = value.map { #","\#(member)":\#($0)"# } ?? ""
        let json =
          #"{"RtnCode":1,"IIS_Relate_Number":"o1","IIS_Number":"AB12345678",\#(other)\#(status)}"#
        let ended = try await errors(answering: encryptedEnvelope(json: json)).last ?? nil
        guard case .unexpectedReply(.getIssue, let found, .theOneTheCallWasAbout?) = ended else {
          Issue.record(
            "lookUpInvoice, answered with \(json), threw \(String(describing: ended)), where .unexpectedReply of GetIssue with .theOneTheCallWasAbout was wanted"
          )
          continue
        }
        #expect(found == "\(member) \(reason), where 1 or 0 was wanted", "\(json)")
        #expect(ended?.requestOutcome == .unknown)
      }
    }
  }

  @Test func aValueThatMayBeABuyersIsNotInTheErrorOfALookUp() async throws {
    // made up, and nobody's
    for members in [
      #""IIS_Issue_Status":"made-up-buyer","IIS_Invalid_Status":"0""#,
      #""IIS_Issue_Status":"1","IIS_Invalid_Status":"made-up-buyer""#,
      #""IIS_Issue_Status":"1","IIS_Invalid_Status":"0","IIS_Print_Flag":["made-up-buyer"]"#,
      #""IIS_Issue_Status":"1","IIS_Invalid_Status":"0","Items":"made-up-buyer""#,
      #""IIS_Issue_Status":"1","IIS_Invalid_Status":"0","IIS_Print_Flag":734"#,
    ] {
      let ended =
        try await errors(
          answering: encryptedEnvelope(
            json: #"{"RtnCode":1,"IIS_Relate_Number":"o1","IIS_Number":"AB12345678",\#(members)}"#)
        ).last ?? nil
      guard case .unexpectedReply(.getIssue, let reason, _) = ended else {
        Issue.record(
          "lookUpInvoice, answered with an invoice that has \(members), threw \(String(describing: ended)), where .unexpectedReply of GetIssue was wanted"
        )
        continue
      }
      #expect(!reason.contains("made-up-buyer"), "\(reason)")
      #expect(!reason.contains("734"), "\(reason)")
    }
  }

  @Test func aLookUpsErrorHasTheDateAndTheStandingWhereverTheyStandInTheAnswer() throws {
    let faults: [(json: String, reason: String)] = [
      (#""Items":"x""#, "Items is a string, where an array or null was wanted"),
      (
        #""Items":[{"ItemPrice":"5"}]"#,
        "ItemPrice of item 1 of Items is a string, where a finite number or null was wanted"
      ),
      (
        #""ChannelPartner":1"#, "ChannelPartner is a number, where a string or null was wanted"
      ),
      (#""QRCode_Right":1"#, "QRCode_Right is a number, where a string or null was wanted"),
    ]
    let standings: [(json: String, standing: EcpayInvoiceStanding)] = [
      (#""IIS_Issue_Status":"1","IIS_Invalid_Status":0"#, .stands),
      (#""IIS_Issue_Status":1,"IIS_Invalid_Status":"1""#, .voided),
      (#""IIS_Issue_Status":"0","IIS_Invalid_Status":"0""#, .cancelled),
      (#""IIS_Issue_Status":0,"IIS_Invalid_Status":1"#, .cancelledAndVoided),
    ]
    let date = #""IIS_Create_Date":"2024-01-02 15:04:05""#
    let about = #""RtnCode":1,"IIS_Relate_Number":"o1","IIS_Number":"AB12345678""#
    for (fault, reason) in faults {
      for (statuses, standing) in standings {
        for json in [
          "{\(about),\(date),\(statuses),\(fault)}", "{\(fault),\(statuses),\(date),\(about)}",
        ] {
          #expect(
            throws: EcpayError.unexpectedReply(
              call: .getIssue, reason: reason,
              invoice: .theOneTheCallWasAbout(
                EcpayPartlyReadInvoice(
                  invoiceNo: "AB12345678", invoiceDate: "2024-01-02 15:04:05", standing: standing))),
            "\(json)"
          ) {
            try decodeLookUpInvoiceOutput(parseJSON(json.utf8), askedFor: .relateNumber("o1"))
          }
        }
      }
    }
  }

  @Test func aLookUpsErrorHasEachOfTheDateAndTheStandingThatCanBeReadWithoutTheOther() throws {
    let cases: [(json: String, reason: String, date: String?, standing: EcpayInvoiceStanding?)] = [
      (
        #""IIS_Create_Date":5,"IIS_Issue_Status":"1","IIS_Invalid_Status":"1""#,
        "IIS_Create_Date is a number, where a string or null was wanted", nil, .voided
      ),
      (
        #""IIS_Create_Date":"d","IIS_Issue_Status":"1""#,
        "IIS_Invalid_Status is missing, where 1 or 0 was wanted", "d", nil
      ),
      // that it was voided says neither whether it was cancelled
      (
        #""IIS_Create_Date":"d","IIS_Issue_Status":"2","IIS_Invalid_Status":"1""#,
        #"IIS_Issue_Status is "2", where 1 or 0 was wanted"#, "d", nil
      ),
    ]
    for (members, reason, date, standing) in cases {
      let json =
        #"{"RtnCode":1,"IIS_Relate_Number":"o1","IIS_Number":"AB12345678",\#(members)}"#
      #expect(
        throws: EcpayError.unexpectedReply(
          call: .getIssue, reason: reason,
          invoice: .theOneTheCallWasAbout(
            EcpayPartlyReadInvoice(invoiceNo: "AB12345678", invoiceDate: date, standing: standing))),
        "\(json)"
      ) {
        try decodeLookUpInvoiceOutput(parseJSON(json.utf8), askedFor: .relateNumber("o1"))
      }
    }
  }

  @Test(arguments: [
    EcpayLookUpInvoiceQuery.relateNumber("o1"), .invoice(numberAndDay()),
  ])
  func aLookUpThatFindsAnInvoiceAndDoesNotGiveItsNumberIsAnErrorThatSaysWhatIsKnownOfIt(
    _ query: EcpayLookUpInvoiceQuery
  ) throws {
    let numbers = [
      ("", "missing"), (#""IIS_Number":"","#, "an empty string"), (#""IIS_Number":null,"#, "null"),
      (#""IIS_Number":["AB12345678"],"#, "an array"),
    ]
    let known: [(json: String, date: String?, standing: EcpayInvoiceStanding?)] = [
      (
        #""IIS_Create_Date":"2024-01-02 15:04:05","IIS_Issue_Status":"1","IIS_Invalid_Status":"0""#,
        "2024-01-02 15:04:05", .stands
      ),
      (#""IIS_Issue_Status":"1","IIS_Invalid_Status":"1""#, nil, .voided),
      (#""IIS_Create_Date":"d","IIS_Issue_Status":"1""#, "d", nil),
      (#""RtnMsg":"m""#, nil, nil),
    ]
    for (number, found) in numbers {
      for (json, date, standing) in known {
        let answer = #"{\#(number)"RtnCode":1,"IIS_Relate_Number":"o1",\#(json)}"#
        #expect(
          throws: EcpayError.unexpectedReply(
            call: .getIssue,
            reason: "IIS_Number is \(found), where a string with the invoice's number was wanted",
            invoice: .theOneTheCallWasAboutWithNoNumber(invoiceDate: date, standing: standing)),
          "\(answer)"
        ) {
          try decodeLookUpInvoiceOutput(parseJSON(answer.utf8), askedFor: query)
        }
      }
    }
  }

  @Test func theLastOfTwoStatusesOfOneNameCountsInTheStandingAndInTheErrorAlike() throws {
    for (statuses, standing) in [
      (
        #""IIS_Invalid_Status":"0","IIS_Issue_Status":"1","IIS_Invalid_Status":"1""#, .voided
      ),
      (#""IIS_Issue_Status":"1","IIS_Invalid_Status":"0","IIS_Issue_Status":"0""#, .cancelled),
      (#""IIS_Issue_Status":"x","IIS_Invalid_Status":"0","IIS_Issue_Status":"1""#, .stands),
    ] as [(String, EcpayInvoiceStanding)] {
      let answer =
        #"{"RtnCode":1,"IIS_Relate_Number":"o1","IIS_Number":"AB12345678",\#(statuses)"#
      let found = try foundInvoice(
        in: decodeLookUpInvoiceOutput(
          parseJSON("\(answer)}".utf8), askedFor: .relateNumber("o1")))
      #expect(found.standing == standing, "\(statuses)")
      #expect(
        throws: EcpayError.unexpectedReply(
          call: .getIssue, reason: "Items is a string, where an array or null was wanted",
          invoice: .theOneTheCallWasAbout(
            EcpayPartlyReadInvoice(invoiceNo: "AB12345678", invoiceDate: nil, standing: standing))),
        "\(statuses)"
      ) {
        try decodeLookUpInvoiceOutput(
          parseJSON(#"\#(answer),"Items":"x"}"#.utf8), askedFor: .relateNumber("o1"))
      }
    }
  }

  @Test func aLookUpThatFindsNoInvoiceGivesECPaysMessageAloneWhateverStandsBesideIt() throws {
    for beside in [
      "", #","IIS_Issue_Status":"1","IIS_Invalid_Status":"0""#, #","IIS_Issue_Status":"x""#,
      #","IIS_Relate_Number":"o1","IIS_Number":"AB12345678","Items":"x""#,
      #","IIS_Number":5,"Items":[{"ItemPrice":"5"}]"#,
    ] {
      for query in [
        EcpayLookUpInvoiceQuery.relateNumber("o1"), .invoice(numberAndDay()),
      ] {
        let none = try decodeLookUpInvoiceOutput(
          parseJSON(#"{"RtnCode":2,"RtnMsg":"查無發票資料"\#(beside)}"#.utf8), askedFor: query)
        #expect(none == .noInvoice(message: "查無發票資料"), "\(beside)")
      }
    }
  }

  @Test func lookUpInvoiceByNumberSendsTheNumberAndTheDateAndNoRelateNumber() async throws {
    let found = try encryptedEnvelope(
      json:
        #"{"RtnCode":1,"IIS_Number":"AB12345678","IIS_Issue_Status":"1","IIS_Invalid_Status":"0"}"#)
    try await withFakeECPay(answering: FakeAnswer(body: found)) { fake in
      let client = try invoiceClient(fake.origin)
      let out = try foundInvoice(
        in: await client.lookUpInvoice(
          .invoice(numberAndDay()), now: fixedNow))
      #expect(out.iisNumber == "AB12345678")
      let sent = try #require(fake.received.first)
      guard case .string(let data)? = try parseJSON(decodeLossyUTF8(sent.body).utf8).member("Data")
      else {
        Issue.record(
          "lookUpInvoice sent \(sent.text), where a JSON object whose Data is a string was wanted")
        return
      }
      #expect(
        try stageInvoiceKeys().decryptData(data)
          == #"{"MerchantID":"2000132","InvoiceNo":"AB12345678","InvoiceDate":"2024-01-02"}"#)
    }
  }

  @Test func aLookUpAnsweredWithARtnCodeThatSaysNeitherFoundNorNoneIsAnError() async throws {
    // with an invoice's members beside it too: a program takes no invoice, and no lack of one, from it
    for json in [
      #"{"RtnCode":CODE,"RtnMsg":"why"}"#,
      #"{"RtnCode":CODE,"RtnMsg":"why","IIS_Relate_Number":"o1","IIS_Number":"AB12345678"}"#,
    ] {
      for code in [0, 3, 9, -1, 5_070_350] as [Int64] {
        let ended = try await errors(
          answering: encryptedEnvelope(
            json: json.replacingOccurrences(of: "CODE", with: String(code))))
        #expect(ended.last == .api(call: .getIssue, code: code, message: "why"))
      }
    }
  }

  @Test func aReplyWithAnotherInvoiceThanTheOneOfTheQueryIsRefused() throws {
    func asked(
      _ query: EcpayLookUpInvoiceQuery, answered json: String
    ) throws -> EcpayLookUpInvoiceOutput {
      try decodeLookUpInvoiceOutput(parseJSON(json.utf8), askedFor: query)
    }
    let reply =
      #"{"RtnCode":1,"IIS_Relate_Number":"Ord1","IIS_Number":"AB12345678","IIS_Issue_Status":"1","IIS_Invalid_Status":"0"}"#
    let byNumber = EcpayLookUpInvoiceQuery.invoice(numberAndDay())
    #expect(
      try foundInvoice(in: asked(.relateNumber("Ord1"), answered: reply)).iisNumber == "AB12345678")
    // by ECPay's document of Issue, 123abc456 and 123ABC456 are one RelateNumber
    #expect(
      try foundInvoice(in: asked(.relateNumber("oRD1"), answered: reply)).iisNumber == "AB12345678")
    #expect(try foundInvoice(in: asked(byNumber, answered: reply)).iisRelateNumber == "Ord1")
    #expect(
      throws: EcpayError.replyForAnotherInvoice(
        call: .getIssue, member: "RelateNumber", asked: "Ord2", answered: "Ord1")
    ) {
      try asked(.relateNumber("Ord2"), answered: reply)
    }
    #expect(
      throws: EcpayError.replyForAnotherInvoice(
        call: .getIssue, member: "InvoiceNo", asked: "AB12345679", answered: "AB12345678")
    ) {
      try asked(.invoice(numberAndDay("AB12345679")), answered: reply)
    }
    // another invoice's reply is refused for that, whatever else is wrong with it
    #expect(
      throws: EcpayError.replyForAnotherInvoice(
        call: .getIssue, member: "RelateNumber", asked: "Ord2", answered: "Ord1")
    ) {
      try asked(
        .relateNumber("Ord2"), answered: #"{"RtnCode":1,"IIS_Relate_Number":"Ord1","Items":5}"#)
    }
    for unnamed in [#"{"RtnCode":1}"#, #"{"RtnCode":1,"IIS_Relate_Number":"","IIS_Number":null}"#] {
      #expect(
        throws: EcpayError.replyForAnotherInvoice(
          call: .getIssue, member: "RelateNumber", asked: "Ord1", answered: nil)
      ) {
        try asked(.relateNumber("Ord1"), answered: unnamed)
      }
    }
    // no such invoice: there is nothing to name
    for query in [EcpayLookUpInvoiceQuery.relateNumber("Ord1"), byNumber] {
      #expect(try asked(query, answered: #"{"RtnCode":2}"#) == .noInvoice(message: ""))
    }
  }

  @Test func aReplyThatAnotherInvoiceThanTheOneAskedForIsVoidedIsRefused() async throws {
    func voided(_ no: String, answered json: String) async throws -> EcpayVoidInvoiceOutput {
      try await withFakeECPay(answering: FakeAnswer(body: try encryptedEnvelope(json: json))) {
        fake in
        try await invoiceClient(fake.origin).voidInvoice(
          numberAndDay(no), reason: "r", now: fixedNow)
      }
    }
    let reply = #"{"RtnCode":1,"InvoiceNo":"AB12345678"}"#
    #expect(try await voided("AB12345678", answered: reply).invoiceNo == "AB12345678")
    await #expect(
      throws: EcpayError.replyForAnotherInvoice(
        call: .invalid, member: "InvoiceNo", asked: "AB12345679", answered: "AB12345678")
    ) {
      try await voided("AB12345679", answered: reply)
    }
  }

  @Test func aLookUpOfNoRelateNumberAndAVoidingForNoReasonAreRefusedBeforeTheyAreSent() async throws
  {
    try await withFakeECPay(answering: FakeAnswer(status: 500)) { fake in
      let client = try invoiceClient(fake.origin)
      await #expect(
        throws: EcpayError.validation(
          call: .getIssue,
          "the RelateNumber is empty: give the one the invoice was issued with")
      ) {
        try await client.lookUpInvoice(.relateNumber(""), now: fixedNow)
      }
      await #expect(
        throws: EcpayError.validation(
          call: .invalid,
          "the Reason is empty: give why the invoice is voided, in 20 characters at most")
      ) {
        try await client.voidInvoice(numberAndDay(), reason: "", now: fixedNow)
      }
      #expect(fake.received.isEmpty)
      // one that is too long is ECPay's to refuse
      await #expect(throws: EcpayError.self) {
        try await client.voidInvoice(
          numberAndDay(), reason: "a reason of 21 chars.", now: fixedNow)
      }
      #expect(fake.received.map(\.path) == ["/Invalid"])
    }
  }

  // ecpay-rs tests/invoice_apis.rs: envelope_carries_the_platform_id.
  @Test func theEnvelopeNamesThePlatformTheClientWasGiven() async throws {
    let found = try encryptedEnvelope(
      json:
        #"{"RtnCode":1,"IIS_Relate_Number":"o1","IIS_Number":"AB12345678","IIS_Issue_Status":"1","IIS_Invalid_Status":"0"}"#
    )
    try await withFakeECPay(answering: FakeAnswer(body: found)) { fake in
      let client = try invoiceClient(fake.origin, platformID: "3002607")
      _ = try await client.lookUpInvoice(.relateNumber("o1"), now: fixedNow)
      #expect(
        fake.received.first?.text
          == #"{"PlatformID":"3002607","MerchantID":"2000132","RqHeader":{"Timestamp":1788753600,"Revision":"3.0.0"},"Data":"\#(lookUpInvoiceCiphertext)"}"#
      )
    }
  }

  @Test func aTildeAndASpaceInAReasonOrAnItemNameArriveAsTheyWereWritten() async throws {
    let done = try encryptedEnvelope(json: #"{"RtnCode":1,"InvoiceNo":"AB12345678"}"#)
    try await withFakeECPay(answering: FakeAnswer(body: done)) { fake in
      let client = try invoiceClient(fake.origin)
      let keys = try stageInvoiceKeys()
      _ = try await client.voidInvoice(
        numberAndDay(), reason: "a~b c+d", now: fixedNow)
      _ = try await client.issueInvoice(
        blankIssueInput { $0.items = [blankItem { $0.itemName = "x ~ y+z%20" }] }, now: fixedNow)
      var sent: [String] = []
      for request in fake.received {
        guard
          case .string(let data)? = try parseJSON(decodeLossyUTF8(request.body).utf8).member("Data")
        else {
          Issue.record(
            "the client sent \(request.text) to \(request.path), where a JSON object whose Data is a string was wanted"
          )
          return
        }
        // the form ECPay url-decodes after decrypting: `~` as %7E, a space as `+`, `+` as %2B
        sent.append(
          try ecpayAESDecrypt(ciphertext: data, keys: stageInvoiceKeys()))
        sent.append(try keys.decryptData(data))
      }
      #expect(sent.count == 4)
      #expect(sent[0].contains("%22Reason%22%3A%22a%7Eb+c%2Bd%22"))
      #expect(
        sent[1]
          == #"{"MerchantID":"2000132","InvoiceNo":"AB12345678","InvoiceDate":"2024-01-02","Reason":"a~b c+d"}"#
      )
      #expect(sent[2].contains("%22ItemName%22%3A%22x+%7E+y%2Bz%2520%22"))
      #expect(sent[3].contains(#""ItemName":"x ~ y+z%20""#))
    }
  }
}

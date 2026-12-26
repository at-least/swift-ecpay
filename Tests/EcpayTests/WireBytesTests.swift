import Testing

@testable import Ecpay

// The bytes of each request for one input that gives everything and one that gives the least the package's types take,
// and the signature of a checkout form. They are the ones version 0.1.3 writes, whose code this test was run against, and
// they stay: a change of the package changes how these tests call it and never what they expect.
//
// Each ciphertext is OpenSSL's AES-128-CBC over Python's quote_plus of the payload's JSON (with `~` as %7E) under the
// stage invoice keys, and each CheckMacValue Python's hashlib over the preimage ECPay documents under the stage payment
// keys: computed outside this package, the same way that reproduces ECPay's published values.

private let platform = "3002607"

/// `{"MerchantID":"2000132","RelateNumber":"order0001","ChannelPartner":"",…,"InvType":"07","vat":""}`: the members of
/// `leastIssueInput`, and every other one empty or 0.
private let leastIssueData =
  "XeEOdHpTRvxKEqs/JD9RSd16s7VtpyWVCN6AV44pKTV7XoPByaStato0iqOI39rIlwFTCiO5Bgf1Vdtu60y2qX9zvoMvA9OItL0Ls7HOBzG/8PX+2yk11YY9hd+we+9Ji1kJ4mwWDuVdxE8bXc+ZlOAkBHq0YVMLedpqRXUsxdOAZJ5mPgngVEQY41BgakSAWCRlPaWBozX+WobUnKmI4bAPZ+xSio9J9WrHE7xsGB9ig9rix2TCqGxnryLIK+ExcwH5PJOQ4omb00vMwhfftvsvTbUQgpKSVOt/BzNoe0vbvLRu2Mn2VDVeM0J/He8CoN/5WJAWsRkcQb/dDagFialZM+lSdXR0GX4iahRbMa5UzkryN/cuLMRZjaC92NcgymbgsZJ/3B9bBx9BEg8smtzf8jy5RFfswFg2XzCTOkvc9oYhRdW3+BG03wcg3vZuiWXGl6SCEL/AsDbsA6j32XIaOn4d9Iap4wFlTsbPT0ui/XVN1aAzgOmO3MMoCR0UGRHaYMgO93VGKzPNin/hSDA8oSWnb85OrBPC5V1YkcLpN1hIqW9pbeAeUEhAmWqpUSQpBujbEGQNjQvhnvQpJOaeYN2XOUMF8dt/EOEwvqh3SthgO4g7liISVg4OwlOqYjDEPVaFoBnJdVAwSP6JksUiAoXBiYHYnRaBLQdjLwKBq87HvhaSBALQ1itd2jzugBJGObQ6SsXuNT0ZV8zQZQg97NlGQIFuv16OOFe0Dy+TO6tz6OGQ9Zv9cRHlOxD6eHmEKUPaFxYGXDeJbLHSSEeaCo9f2ZjH+HTJSDkQ90F/3awlxEoZeyUcfFsbePnfSf9mFTbXS00gg7WS2HHrfPQuzXsYsH98RJ/KsTY3lC/qSRayAC/dXaYT927er2xn6vG72NAguzzgPPovKMonc3XaZlEpNl9o++5PyKFsLOUH+0hOV8Ps+77OvbQXG2AsW591sGgSIPGBljSAyL7D8vBGnLrnyswgQE1JKYmj0rLf+BVF3AUGQEARr8wxzr8xhZSOZkBFiS16kp8z8GaTghsqR8f7dG75b8lG9nhAR/w6YBya2beVjYWPW6YD9s19GTE3ZsXWnme1HImwxMOQAO7nlzpdmbaEbnLGqZSFw0CIpwf/ZLWCf7yMzJe801U7cT4ievg+Z2fAbFIak41nkBwgKTPTda59/qzYLj0I1HlF8rtLReLqtZxaYnBsEIPOsGjKA5c34zhS/Dht+ZtfJFwm2cbr2ta8N870+v/xDl14DK12XXIaIom/v9ZsP+kY81vAqRk8zrDrDNK6c9Lc6w=="

/// `{"MerchantID":"2000132","RelateNumber":"Order_0001","ChannelPartner":"1",…,"InvType":"07","vat":"0"}`: the members of
/// `fullIssueInput`.
private let fullIssueData =
  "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"

/// `{"MerchantID":"2000132","InvoiceNo":"AB12345678","InvoiceDate":"2024-01-02","Reason":"a~b c+d 作廢"}`
private let invalidData =
  "XeEOdHpTRvxKEqs/JD9RSd16s7VtpyWVCN6AV44pKTUBUbt3mZEoyD3XQjjBRhcwgIoBmposlBeqKqWsP9uJ8SHq3Ze/EtmP0RKAaGQrWIveqkGPSQ8/2wsv8DoeCZqmG/cM9iStPRGltlZqx93lgzP+B01rh5vnhXDyBSxPpzcPOKB9ddZXteQBFHX4tZcSurg4G9egycK/1q/vpYFN0gIZ/Ybt0ZTU7zyKNuC53As="

/// `{"MerchantID":"2000132","RelateNumber":"Order_0001"}`
private let lookUpInvoiceByRelateNumberData =
  "XeEOdHpTRvxKEqs/JD9RSd16s7VtpyWVCN6AV44pKTV7XoPByaStato0iqOI39rI4HHqEEuVIen42R3yBBJ7UtccA/oIQ7qH60LkPKfGhm4="

/// `{"MerchantID":"2000132","InvoiceNo":"AB12345678","InvoiceDate":"2024-01-02"}`
private let lookUpInvoiceByInvoiceData =
  "XeEOdHpTRvxKEqs/JD9RSd16s7VtpyWVCN6AV44pKTUBUbt3mZEoyD3XQjjBRhcwgIoBmposlBeqKqWsP9uJ8SHq3Ze/EtmP0RKAaGQrWIveqkGPSQ8/2wsv8DoeCZqmG/cM9iStPRGltlZqx93lgxo4b4S2kyhDc1sYNlCvoJY="

/// The least that the package's types let a program write. ECPay's document of `Issue` requires more, a CustomerEmail or a
/// CustomerPhone, and ECPay would refuse this one: it is here for the bytes of what is left at its default.
private func leastIssueInput() -> EcpayIssueInvoiceInput {
  EcpayIssueInvoiceInput(
    relateNumber: "order0001",
    recipient: .person(carrier: nil),
    tax: .dutiable,
    salesAmount: 100,
    items: [
      EcpayInvoiceItem(
        itemSeq: 1, itemName: "Phone case", itemCount: 1, itemWord: "pc", itemPrice: 100,
        itemAmount: 100)
    ])
}

private func fullIssueInput() -> EcpayIssueInvoiceInput {
  EcpayIssueInvoiceInput(
    relateNumber: "Order_0001",
    channelPartner: "1",
    customerID: "customer_7",
    productServiceID: "A0001",
    customerPhone: "0912345678",
    customerEmail: "user+tag@example.com",
    // a LoveCode with no donation and a CarrierNum2 of a mobile barcode, which ECPay's document takes of no invoice
    recipient: .other(
      EcpayRecipientMembers(
        customerIdentifier: "12345678",
        customerName: "綠界科技 A&B <Co>",
        customerAddr: "台北市南港區三重路19-2號 6樓",
        print: .yes,
        donation: .no,
        loveCode: "168001",
        carrierType: .mobileBarcode,
        carrierNum: "/ABC+.-1",
        carrierNum2: "made up")),
    // a SpecialTaxType of 8 beside the TaxType 9, for which ECPay's document has 0
    tax: .other(
      EcpayTaxMembers(
        taxType: .mixed, clearanceMark: .viaCustoms, zeroTaxRateReason: "71", specialTaxType: 8,
        invType: .general)),
    salesAmount: 176,
    taxAmount: 5,
    invoiceRemark: "a~b!*'()\r\nc%20\"d\"\\",
    items: [
      EcpayInvoiceItem(
        itemSeq: 1, itemName: "手機殼 ~!*'()", itemCount: 2, itemWord: "個", itemPrice: 50.5,
        itemTaxType: .dutiable, itemAmount: 101, itemRemark: "紅色"),
      EcpayInvoiceItem(
        itemSeq: 2, itemName: "出口品", itemCount: 1.5, itemWord: "kg", itemPrice: 50,
        itemTaxType: .zeroRate, itemAmount: 75, itemRemark: "r"),
    ],
    vat: .taxExcluded)
}

@Suite struct WireBytesTests {
  /// The path and the body of the one request `call` sends to a server that answers with status 500.
  private func sent(
    _ call: (_ origin: String) async throws -> Void
  ) async throws -> (path: String, body: String) {
    try await withFakeECPay(answering: FakeAnswer(status: 500)) { fake in
      _ = try await #require(throws: EcpayError.self) { try await call(fake.origin) }
      try #require(fake.received.count == 1)
      let request = fake.received[0]
      return (path: request.path, body: request.text)
    }
  }

  private func sentByInvoiceClient(
    platformID: String? = nil, _ call: (EcpayInvoiceClient) async throws -> Void
  ) async throws -> (path: String, body: String) {
    try await sent { origin in
      try await call(try invoiceClient(origin, platformID: platformID))
    }
  }

  private func envelope(platformID: String? = nil, data: String) -> String {
    #"{"PlatformID":"\#(platformID ?? "")","MerchantID":"2000132","RqHeader":{"Timestamp":1788753600,"Revision":"3.0.0"},"Data":"\#(data)"}"#
  }

  @Test func issueSendsTheBytesOf013ForTheLeastAndForAFullInput() async throws {
    let least = try await sentByInvoiceClient {
      _ = try await $0.issueInvoice(leastIssueInput(), now: fixedNow)
    }
    #expect(least.path == "/Issue")
    #expect(least.body == envelope(data: leastIssueData))
    let full = try await sentByInvoiceClient(platformID: platform) {
      _ = try await $0.issueInvoice(fullIssueInput(), now: fixedNow)
    }
    #expect(full.path == "/Issue")
    #expect(full.body == envelope(platformID: platform, data: fullIssueData))
  }

  // ECPay requires every member of this call, so that its least input and its full one differ by the platform alone.
  @Test func invalidSendsTheBytesOf013WithAndWithoutAPlatform() async throws {
    for platformID in [nil, platform] {
      let invalid = try await sentByInvoiceClient(platformID: platformID) {
        _ = try await $0.voidInvoice(numberAndDay(), reason: "a~b c+d 作廢", now: fixedNow)
      }
      #expect(invalid.path == "/Invalid")
      #expect(invalid.body == envelope(platformID: platformID, data: invalidData))
    }
  }

  @Test func lookUpInvoiceSendsTheBytesOf013InEachModeWithAndWithoutAPlatform() async throws {
    let queries: [(query: EcpayLookUpInvoiceQuery, data: String)] = [
      (.relateNumber("Order_0001"), lookUpInvoiceByRelateNumberData),
      (.invoice(numberAndDay()), lookUpInvoiceByInvoiceData),
    ]
    for (query, data) in queries {
      for platformID in [nil, platform] {
        let lookUpInvoice = try await sentByInvoiceClient(platformID: platformID) {
          _ = try await $0.lookUpInvoice(query, now: fixedNow)
        }
        #expect(lookUpInvoice.path == "/GetIssue")
        #expect(lookUpInvoice.body == envelope(platformID: platformID, data: data))
      }
    }
  }

  @Test func queryTradeInfoSendsTheBytesOf013WithAndWithoutAPlatform() async throws {
    let bodies: [(platformID: String?, body: String)] = [
      (
        platformID: nil,
        body:
          "CheckMacValue=A241402B826B01CC10926215B6117A0F453ADD9058680AE6C9070E1B513F5CEA&MerchantID=2000132&MerchantTradeNo=Order~0001&TimeStamp=1788753600"
      ),
      (
        platformID: platform,
        body:
          "CheckMacValue=CF92C1DCC9578C89A5571E632A051BDA31385E0F45E040D5E09ADB1D8D3BFD58&MerchantID=2000132&MerchantTradeNo=Order~0001&PlatformID=3002607&TimeStamp=1788753600"
      ),
    ]
    for (platformID, body) in bodies {
      let query = try await sent { origin in
        _ = try await paymentClient(origin, platformID: platformID)
          .queryTradeInfo(merchantTradeNo: "Order~0001", now: fixedNow)
      }
      #expect(query.path == "/QueryTradeInfo/V5")
      #expect(query.body == body)
    }
  }

  @Test func aCheckoutFormHasTheSignatureOf013ForTheLeastAndForAFullForm() throws {
    let client = try paymentClient("http://127.0.0.1:1")
    func signature(
      itemName: String = "Phone case", encryptType: String,
      _ others: [(name: String, value: String)] = []
    ) throws -> String {
      try client.checkMacValue(
        [
          (name: "MerchantID", value: "2000132"), (name: "MerchantTradeNo", value: "order0001"),
          (name: "MerchantTradeDate", value: "2026/09/07 12:00:00"),
          (name: "PaymentType", value: "aio"), (name: "TotalAmount", value: "100"),
          (name: "TradeDesc", value: "Order order0001"), (name: "ItemName", value: itemName),
          (name: "ReturnURL", value: "https://shop.example.com/ecpay/return"),
          (name: "ChoosePayment", value: "ALL"), (name: "EncryptType", value: encryptType),
        ] + others)
    }
    #expect(
      try signature(encryptType: "1")
        == "7D7CD231ACFC2F40D3632221D7DA32177B40AE55F28A22B8FAF8482B7566A721")
    let itemName = "手機殼 A*1 (紅)~_-.!#第二項 B&C=2 'd'"
    let others = [
      (name: "ClientBackURL", value: "https://shop.example.com/back?a=1&b=2"),
      (name: "NeedExtraPaidInfo", value: "Y"), (name: "IgnorePayment", value: "WebATM#ATM"),
      (name: "CustomField1", value: " x "), (name: "PlatformID", value: ""),
    ]
    #expect(
      try signature(itemName: itemName, encryptType: "1", others)
        == "D9CB3F3CD91BC35BCA3D6CE944195237C850D695CCD9538C09CCC3CCE1107D7F")
    #expect(
      try signature(itemName: itemName, encryptType: "0", others)
        == "2234A2A93286A86748A3937CB288D3B4")
  }
}

import Testing

@testable import Ecpay

private func named(_ pairs: [(String, String)]) -> [(name: String, value: String)] {
  pairs.map { (name: $0.0, value: $0.1) }
}

private func sampleClient() throws -> EcpayPaymentClient {
  try paymentClient(
    "http://127.0.0.1:1", merchantID: sampleMerchantID, keys: samplePaymentKeys())
}

/// `params` with the sample merchant's `MerchantID` in the place of the one they have, or beside them where they have
/// none: ECPay's Python SDK signs as its own merchant whatever its caller wrote, and a client signs no other's form.
private func asSampleMerchant(_ params: [(String, String)]) -> [(name: String, value: String)] {
  named(params.filter { $0.0 != "MerchantID" } + [("MerchantID", sampleMerchantID)])
}

/// What `verifiedCallback` throws for `fields`, nil where it verifies them.
private func refusal(
  of fields: [(name: String, value: String)], by client: EcpayPaymentClient
) -> EcpayError? {
  do {
    _ = try client.verifiedCallback(fields)
    return nil
  } catch {
    return error
  }
}

private let forged = EcpayError.callbackNotSigned(
  merchantID: sampleMerchantID, hasCheckMacValue: true)
private let unsigned = EcpayError.callbackNotSigned(
  merchantID: sampleMerchantID, hasCheckMacValue: false)

@Suite struct CheckMacValueTests {
  // ecpay-rs tests/ecpay.rs: test_hash_mac_sample, test_hash_mac_official_vectors; tests/official_skill_vectors.rs:
  // official_skill_vectors.
  @Test func checkMacValueMatchesECPaysPublishedVectors() {
    let vectors:
      [(name: String, params: [(String, String)], key: String, iv: String, want: String)] =
        [
          (
            "AIO sample 2000132",
            [
              ("TradeDesc", "促銷方案"), ("PaymentType", "aio"),
              ("MerchantTradeDate", "2013/03/12 15:30:23"),
              ("MerchantTradeNo", "ecpay20130312153023"), ("MerchantID", "2000132"),
              ("ReturnURL", "https://www.ecpay.com.tw/receive.php"),
              ("ItemName", "Apple iphone 7 手機殼"), ("TotalAmount", "1000"),
              ("ChoosePayment", "ALL"), ("EncryptType", "1"),
            ],
            stagePaymentKey, stagePaymentIV,
            "CFA9BDE377361FBDD8F160274930E815D1A8A2E3E80CE7D404C45FC9A0A1E407"
          ),
          (
            "basic AIO",
            [
              ("MerchantID", "3002607"), ("MerchantTradeNo", "Test1234567890"),
              ("MerchantTradeDate", "2025/01/01 12:00:00"), ("PaymentType", "aio"),
              ("TotalAmount", "100"), ("TradeDesc", "測試"), ("ItemName", "測試商品"),
              ("ReturnURL", "https://example.com/notify"), ("ChoosePayment", "ALL"),
              ("EncryptType", "1"),
            ],
            samplePaymentKey, samplePaymentIV,
            "291CBA324D31FB5A4BBBFDF2CFE5D32598524753AFD4959C3BF590C5B2F57FB2"
          ),
          (
            "apostrophe",
            [("MerchantID", "3002607"), ("ItemName", "Tom's Shop"), ("TotalAmount", "100")],
            samplePaymentKey, samplePaymentIV,
            "CF0A3D4901D99459D8641516EC57210700E8A5C9AB26B1D021301E9CB93EF78D"
          ),
          (
            "tilde",
            [("MerchantID", "3002607"), ("ItemName", "Test~Product"), ("TotalAmount", "200")],
            samplePaymentKey, samplePaymentIV,
            "CEEAE01D2F9A8E74D4AC0DCE7735B046D73F35A5EC99558A31A2EE03159DA1C9"
          ),
          (
            "space becomes plus",
            [("MerchantID", "3002607"), ("ItemName", "My Test Product"), ("TotalAmount", "300")],
            samplePaymentKey, samplePaymentIV,
            "7712A5E6EDC3B57086063C88568084C66CE882A21D40E74DE5ACA3B478C6F316"
          ),
          (
            "callback verification",
            [
              ("MerchantID", "3002607"), ("MerchantTradeNo", "Test1234567890"), ("RtnCode", "1"),
              ("RtnMsg", "Succeeded"), ("TradeNo", "2301011234567890"), ("TradeAmt", "100"),
              ("PaymentDate", "2025/01/01 12:05:00"), ("PaymentType", "Credit_CreditCard"),
              ("TradeDate", "2025/01/01 12:00:00"), ("SimulatePaid", "0"),
            ],
            samplePaymentKey, samplePaymentIV,
            "2AB536D86AFF8E1086744D59175040A32538C96B1C28C4135B551BD728E913B8"
          ),
        ]
    for vector in vectors {
      let got = checkMacValueFor(
        params: named(vector.params), hashKey: vector.key, hashIV: vector.iv)
      #expect(got == vector.want, "\(vector.name)")
    }
  }

  // ecpay-rs tests/official_skill_vectors.rs: official_skill_vectors, the MD5 vector (ECPay's logistics sample);
  // src/crypto.rs: check_mac_value_supports_md5.
  @Test func checkMacValueWithMD5MatchesTheLogisticsSample() {
    let got = checkMacValueFor(
      params: named([
        ("MerchantID", "2000132"), ("LogisticsType", "CVS"), ("LogisticsSubType", "UNIMART"),
        ("MerchantTradeDate", "2025/01/01 12:00:00"),
      ]),
      hashKey: stagePaymentKey, hashIV: stagePaymentIV, encryptType: .md5)
    #expect(got == "545E6146FD45BDA683C88454DB34CE8D")
  }

  // ecpay-rs tests/python_conformance.rs: check_values_match_the_official_sdk.
  @Test func checkMacValueMatchesThePythonSDKsCheckValues() throws {
    let client = try sampleClient()
    #expect(pythonSDKCheckValueVectors.count == 3)
    for vector in pythonSDKCheckValueVectors {
      if let dotNetEscaped = vector.dotNetEscaped {
        // The SDK hashes a literal `~`; ECPay's backend hashes `%7e`, and so does this package. The file's two
        // values are of two merchants: the SDK signed as its own, 3002607, and `dotNetEscaped` is over the
        // parameters as they are written, with 2000132.
        let asWritten = checkMacValueFor(
          params: named(vector.params), hashKey: samplePaymentKey, hashIV: samplePaymentIV)
        #expect(asWritten == dotNetEscaped, "\(vector.name)")
        // Python's hashlib over the documented preimage with MerchantID 3002607; with the `~` left as it is, the
        // same program gives the SDK's value.
        #expect(
          try client.checkMacValue(asSampleMerchant(vector.params))
            == "71C587FAF9BF4381D273AA081B62F0A9579787AE50804652FC3650B819501688", "\(vector.name)")
      } else {
        #expect(
          try client.checkMacValue(asSampleMerchant(vector.params)) == vector.expected,
          "\(vector.name)")
      }
    }
  }

  // ecpay-rs tests/python_conformance.rs: differential_corpus_matches_the_official_sdk. The keys sign it and no client, as
  // its random texts stand in a CustomField and a StoreID too, where a client refuses some of them.
  @Test func checkMacValueMatchesThePythonSDKOn150RandomParameterSetsAndDiffersOnATilde() throws {
    let keys = try samplePaymentKeys()
    var plain = 0
    var tilde = 0
    for vector in pythonSDKDifferentialVectors {
      let params = asSampleMerchant(vector.params)
      let got = keys.checkMacValue(params, encryptType: try parseEncryptType(from: params))
      if let dotNetEscaped = vector.dotNetEscaped {
        tilde += 1
        #expect(got == dotNetEscaped, "\(vector.name)")
        #expect(got != vector.expected, "\(vector.name)")
      } else {
        plain += 1
        #expect(got == vector.expected, "\(vector.name)")
      }
    }
    #expect(plain == 150)
    #expect(tilde == 6)
  }

  // ecpay-rs tests/python_conformance.rs: create_order_matches_the_official_sdk. ecpay-rs builds each order from
  // typed parameters; this package signs the parameters its caller built, so the vector is the SDK's parameters
  // and the CheckMacValue the SDK gave them.
  @Test func checkMacValueSignsEachOrderThePythonSDKBuiltAsTheSDKDid() throws {
    let client = try sampleClient()
    #expect(pythonSDKCreateOrderVectors.count == 18)
    for vector in pythonSDKCreateOrderVectors {
      #expect(
        try client.checkMacValue(asSampleMerchant(vector.params)) == vector.expected,
        "\(vector.name)")
    }
  }

  // ecpay-rs src/crypto.rs: sorted_pairs_orders_by_lowercased_key_with_tiebreak; tests/properties.rs:
  // cmv_is_deterministic_and_matches_the_documented_preimage.
  @Test func checkMacValueSortsNamesIgnoringCaseThenByTheirBytes() {
    let preimage = "hashkey%3dk%26_x%3d4%26a%3d1%26a%3d3%26b%3d2%26merchantid%3d5%26hashiv%3di"
    #expect(
      checkMacValuePreimage(
        params: named([("b", "2"), ("A", "1"), ("a", "3"), ("_x", "4"), ("MerchantID", "5")]),
        hashKey: "K", hashIV: "I") == preimage)
    // Python's hashlib.sha256 over the preimage
    let want = "E35F1019A883E706B0FAEDFF2BBB313288C08D23755886B870CB8C4219FF2030"
    let orders: [[(String, String)]] = [
      [("b", "2"), ("A", "1"), ("a", "3"), ("_x", "4"), ("MerchantID", "5")],
      [("a", "3"), ("MerchantID", "5"), ("A", "1"), ("b", "2"), ("_x", "4")],
    ]
    for params in orders {
      #expect(checkMacValueFor(params: named(params), hashKey: "K", hashIV: "I") == want)
    }
  }

  @Test func checkMacValueLeavesOutACheckMacValueFieldAndSignsARepeatedNamesLastValue() {
    let plain = checkMacValueFor(params: named([("a", "2")]), hashKey: "K", hashIV: "I")
    #expect(
      checkMacValueFor(
        params: named([("a", "1"), ("CheckMacValue", "stale"), ("a", "2")]), hashKey: "K",
        hashIV: "I") == plain)
  }

  @Test func checkMacValueSignsTwoSpellingsOfOneAccentAsTwoFields() {
    let composed = "\u{E9}"
    let decomposed = "e\u{301}"
    #expect(
      composed == decomposed, "Swift compares the two as equal, which is what this test is about")
    // Python's urllib.parse.quote_plus over the documented preimage, lowercased: "e" is before the first byte of "\u{E9}", C3.
    #expect(
      checkMacValuePreimage(
        params: named([(composed, "1"), (decomposed, "2"), (composed, "3")]), hashKey: "K",
        hashIV: "I") == "hashkey%3dk%26e%cc%81%3d2%26%c3%a9%3d3%26hashiv%3di")
    // Python's hashlib.sha256 over the preimage
    #expect(
      checkMacValueFor(
        params: named([(composed, "1"), (decomposed, "2"), (composed, "3")]), hashKey: "K",
        hashIV: "I") == "200546ADF3355A746C9128532C45BC74F9A11AA8EEC30701A418DEB5EBADB85C")
  }

  // ecpay-rs src/crypto.rs: encrypt_type_conversions_and_parse_defaults; tests/properties.rs:
  // unsupported_encrypt_types_are_rejected.
  @Test func aFormIsSignedWithTheHashItsEncryptTypeNamesAndOneThatIsNeither0Nor1IsRefused() throws {
    let client = try sampleClient()
    let form = named([("MerchantTradeNo", "x"), ("MerchantID", "3002607")])
    // Python's hashlib over the documented preimage, under 3002607's payment keys
    let signatures: [(encryptType: [(String, String)], want: String)] = [
      ([], "67F994CF4B19C4506A113B12F198DA62F77C78AD9B8C81FEBD021C53C0DCB12D"),
      ([("EncryptType", "1")], "14280F49AC0D12B6CC6F71B897851F494AFBEA90A48019A8C5622EE401E43809"),
      ([("EncryptType", "0")], "608FC2D7D4B1A062668507764A55088F"),
    ]
    for (encryptType, want) in signatures {
      #expect(try client.checkMacValue(form + named(encryptType)) == want, "\(encryptType)")
    }
    for other in ["", "2", "-1", "99", "sha256", "01", "+1", " 1", "1.0", "\u{FF11}"] {
      #expect(throws: EcpayError.unsupportedEncryptType(other)) {
        try client.checkMacValue(form + named([("EncryptType", other)]))
      }
      #expect(throws: EcpayError.unsupportedEncryptType(other)) {
        try client.checkMacValue(
          named([("EncryptType", other)]) + form + named([("EncryptType", "1")]))
      }
    }
  }

  @Test func aFormOfAnotherMerchantOrOfNoneIsNotSigned() throws {
    let client = try sampleClient()
    #expect(
      throws: EcpayError.validation(
        call: nil,
        "the form to sign has no MerchantID: add the client's own, 3002607, to its fields")
    ) {
      try client.checkMacValue(named([("MerchantTradeNo", "x"), ("merchantid", "3002607")]))
    }
    for other in ["2000132", "", "3002607 "] {
      let refused = EcpayError.validation(
        call: nil,
        "the MerchantID of the form to sign is \"\(other)\": make it the client's own, 3002607, or sign with a client of that merchant"
      )
      let form = named([("MerchantTradeNo", "x"), ("MerchantID", other)])
      #expect(throws: refused) { try client.checkMacValue(form) }
      // the client's own beside it does not make up for it: a browser would send both
      let own = named([("MerchantID", "3002607")])
      #expect(throws: refused) { try client.checkMacValue(form + own) }
      #expect(throws: refused) { try client.checkMacValue(own + form) }
    }
  }

  // ecpay-rs tests/ecpay.rs: test_hash_mac_sample; tests/official_skill_vectors.rs: official_skill_vectors (MD5).
  @Test func keysSignWhatTheyAreGivenWithTheHashNamed() throws {
    let keys = try stagePaymentKeys()
    #expect(
      keys.checkMacValue(
        named([
          ("TradeDesc", "促銷方案"), ("PaymentType", "aio"),
          ("MerchantTradeDate", "2013/03/12 15:30:23"),
          ("MerchantTradeNo", "ecpay20130312153023"), ("MerchantID", "2000132"),
          ("ReturnURL", "https://www.ecpay.com.tw/receive.php"),
          ("ItemName", "Apple iphone 7 手機殼"), ("TotalAmount", "1000"),
          ("ChoosePayment", "ALL"), ("EncryptType", "1"),
        ]), encryptType: .sha256)
        == "CFA9BDE377361FBDD8F160274930E815D1A8A2E3E80CE7D404C45FC9A0A1E407")
    #expect(
      keys.checkMacValue(
        named([
          ("MerchantID", "2000132"), ("LogisticsType", "CVS"), ("LogisticsSubType", "UNIMART"),
          ("MerchantTradeDate", "2025/01/01 12:00:00"),
        ]), encryptType: .md5) == "545E6146FD45BDA683C88454DB34CE8D")
  }

  // ecpay-rs tests/verify.rs: test_verify_check_mac_value_official_callback, test_verify_check_mac_value,
  // empty_key_client_rejects_empty_key_forged_mac; src/lib.rs:
  // verify_check_mac_value_is_sha256_only_ignoring_encrypt_type_field.
  @Test func aCallbackVerifiesOnlyWithECPaysOwnCheckMacValue() throws {
    let client = try sampleClient()
    let fields = named([
      ("MerchantID", "3002607"), ("MerchantTradeNo", "Test1234567890"), ("RtnCode", "1"),
      ("RtnMsg", "Succeeded"), ("TradeNo", "2301011234567890"), ("TradeAmt", "100"),
      ("PaymentDate", "2025/01/01 12:05:00"), ("PaymentType", "Credit_CreditCard"),
      ("TradeDate", "2025/01/01 12:00:00"), ("SimulatePaid", "0"),
    ])
    let mac = "2AB536D86AFF8E1086744D59175040A32538C96B1C28C4135B551BD728E913B8"
    func refusalOfFields(with extra: [(String, String)]) -> EcpayError? {
      refusal(of: fields + named(extra), by: client)
    }
    #expect(refusalOfFields(with: [("CheckMacValue", mac)]) == nil)
    #expect(refusalOfFields(with: [("CheckMacValue", mac.lowercased())]) == nil)
    // Uppercasing by Unicode's rules would turn the ligature U+FB00 into "FF" and accept this.
    #expect(
      refusalOfFields(with: [
        ("CheckMacValue", "2AB536D86A\u{FB00}8E1086744D59175040A32538C96B1C28C4135B551BD728E913B8")
      ]) == forged)
    #expect(refusalOfFields(with: [("CheckMacValue", mac), ("CustomField1", "x")]) == forged)
    #expect(refusalOfFields(with: []) == unsigned)
    #expect(refusalOfFields(with: [("CheckMacValue", "")]) == forged)
    #expect(refusalOfFields(with: [("checkmacvalue", mac)]) == unsigned)

    // A callback that says EncryptType=0 is still verified with SHA-256.
    let withZero = fields + named([("EncryptType", "0")])
    let md5 = checkMacValueFor(
      params: withZero, hashKey: samplePaymentKey, hashIV: samplePaymentIV, encryptType: .md5)
    #expect(md5.count == 32)
    #expect(refusal(of: withZero + named([("CheckMacValue", md5)]), by: client) == forged)
    let sha = checkMacValueFor(
      params: withZero, hashKey: samplePaymentKey, hashIV: samplePaymentIV)
    #expect(refusal(of: withZero + named([("CheckMacValue", sha)]), by: client) == nil)
  }

  // ecpay-rs tests/verify.rs: parse_form_decodes_a_raw_callback_body_for_verification.
  @Test func aCallbackBodyVerifiesOnceDecodedAndNeverWhileStillEncoded() throws {
    let client = try sampleClient()
    let fields = named([
      ("MerchantID", "3002607"), ("MerchantTradeNo", "Test1234567890"), ("RtnCode", "1"),
      ("TradeAmt", "100"), ("PaymentDate", "2025/01/01 12:05:00"), ("ItemName", "商品壹#商品貳"),
    ])
    let mac = checkMacValueFor(
      params: fields, hashKey: samplePaymentKey, hashIV: samplePaymentIV)
    let body =
      fields.map { "\($0.name)=\(dotNetURLEncode($0.value))" }.joined(separator: "&")
      + "&CheckMacValue=\(mac)"
    let parsed = try callbackFields(ofBody: body)
    #expect(lastParamValue("PaymentDate", in: parsed) == "2025/01/01 12:05:00")
    #expect(lastParamValue("ItemName", in: parsed) == "商品壹#商品貳")
    let verified = try client.verifiedCallback(parsed)
    #expect(verified.fields.map(\.name) == fields.map(\.name))
    #expect(verified.fields.map(\.value) == fields.map(\.value))
    #expect(verified.field("ItemName") == "商品壹#商品貳")
    #expect(verified.field("itemname") == nil)
    #expect(verified.field("CheckMacValue") == nil)
    let stillEncoded =
      fields.map { (name: $0.name, value: dotNetURLEncode($0.value)) }
      + named([("CheckMacValue", mac)])
    #expect(refusal(of: stillEncoded, by: client) == forged)
  }

  // The CheckMacValue is Python's hashlib.sha256 over the documented preimage, under 3002607's payment keys.
  @Test func aCallbackOfANameWithAPlusSentAs2BVerifiesByItsFieldsDecodedOnceAndNoMore() throws {
    let client = try sampleClient()
    let decodedOnce = try callbackFields(
      ofBody:
        "CustomField1=A%2BB%252BC+%2541&MerchantID=3002607&MerchantTradeNo=order0001&RtnCode=1&TradeAmt=100&CheckMacValue=4EF59FA8E309F95463BF17D5EF1255531797F1550D407E772B09866D49407957"
    )
    #expect(lastParamValue("CustomField1", in: decodedOnce) == "A+B%2BC %41")
    #expect(refusal(of: decodedOnce, by: client) == nil)
    for decodedTwice in ["A B+C A", "A+B+C A"] {
      let fields = decodedOnce.map {
        (name: $0.name, value: $0.name == "CustomField1" ? decodedTwice : $0.value)
      }
      #expect(refusal(of: fields, by: client) == forged, "\(decodedTwice)")
    }
  }
}

@Suite struct CallbackTests {
  @Test func aSignedCallbackWithASecondFieldOfOneNameIsRefusedAndTheErrorNamesTheField() throws {
    let client = try sampleClient()
    let signed = named([
      ("MerchantID", "3002607"), ("MerchantTradeNo", "Test1234567890"), ("RtnCode", "1"),
      ("RtnMsg", "Succeeded"), ("TradeNo", "2301011234567890"), ("TradeAmt", "100"),
      ("PaymentDate", "2025/01/01 12:05:00"), ("PaymentType", "Credit_CreditCard"),
      ("TradeDate", "2025/01/01 12:00:00"), ("SimulatePaid", "0"),
      // ECPay's published CheckMacValue of these fields
      ("CheckMacValue", "2AB536D86AFF8E1086744D59175040A32538C96B1C28C4135B551BD728E913B8"),
    ])
    #expect(refusal(of: signed, by: client) == nil)
    for name in ["MerchantTradeNo", "CheckMacValue"] {
      let second = named([(name, "another")])
      #expect(refusal(of: second + signed, by: client) == .callbackRepeatsField(name: name))
      #expect(refusal(of: signed + second, by: client) == .callbackRepeatsField(name: name))
      // the same value once more is refused too
      let again = signed.filter { $0.name == name }
      #expect(refusal(of: signed + again, by: client) == .callbackRepeatsField(name: name))
    }
  }

  // Each CheckMacValue of these tests of a cut is Python's hashlib.sha256 over the documented preimage, under the payment
  // keys of 2000132: one value for the fields ECPay signed and for the fields cut out of them.

  /// What a client of 2000132 throws for `fields` with `mac` beside them, nil where it verifies them.
  private func refusalOfStages(_ fields: [(String, String)], mac: String) throws -> EcpayError? {
    refusal(
      of: named(fields + [("CheckMacValue", mac)]), by: try paymentClient("http://127.0.0.1:1"))
  }

  @Test func anotherTradeAndAmountCutOutOfTheCustomFieldsOfASignedCallbackAreRefused() throws {
    let mac = "3B3348A16656D67DFD10166D098AF26578375334E89E6EBCA791C62CEA445BD4"
    let signed = [
      ("CustomField1", "x&MerchantID=2000132&MerchantTradeNo=B&N="),
      ("CustomField2", "&RtnCode=1&TradeAmt=9999&z="), ("CustomField3", ""), ("CustomField4", ""),
      ("MerchantID", "2000132"), ("MerchantTradeNo", "A1"), ("PaymentDate", "2025/01/01 12:05:00"),
      ("PaymentType", "Credit_CreditCard"), ("PaymentTypeChargeFee", "1"), ("RtnCode", "1"),
      ("RtnMsg", "Succeeded"), ("SimulatePaid", "0"), ("StoreID", ""), ("TradeAmt", "10"),
      ("TradeDate", "2025/01/01 12:00:00"), ("TradeNo", "2301011234567890"),
    ]
    let cut = [
      ("CustomField1", "x"), ("MerchantID", "2000132"), ("MerchantTradeNo", "B"),
      ("N", "&CustomField2="), ("RtnCode", "1"), ("TradeAmt", "9999"),
      (
        "z",
        "&CustomField3=&CustomField4=&MerchantID=2000132&MerchantTradeNo=A1&PaymentDate=2025/01/01 12:05:00&PaymentType=Credit_CreditCard&PaymentTypeChargeFee=1&RtnCode=1&RtnMsg=Succeeded&SimulatePaid=0&StoreID=&TradeAmt=10&TradeDate=2025/01/01 12:00:00&TradeNo=2301011234567890"
      ),
    ]
    #expect(
      try refusalOfStages(cut, mac: mac)
        == .callbackFieldAmbiguous(
          name: "N", reason: "its value has &CustomField2= in it, as the start of another field"))
    // the callback that ECPay did sign is refused as well: nothing in it tells the two apart
    #expect(
      try refusalOfStages(signed, mac: mac)
        == .callbackFieldAmbiguous(
          name: "CustomField1",
          reason: "its value has &MerchantID= in it, as the start of another field"))
  }

  @Test func aSimulatedPaymentWhoseSimulatePaidIsHiddenInAnotherFieldIsRefused() throws {
    let mac = "1C24BC588CB6036D3A0D9A7C09B32AEDA1091F271D874581BAA4899164764FCE"
    let trade = [
      ("MerchantID", "2000132"), ("MerchantTradeNo", "A1"), ("RtnCode", "1"), ("TradeAmt", "10"),
    ]
    #expect(
      try refusalOfStages(trade + [("RtnMsg", "ok"), ("SimulatePaid", "1")], mac: mac) == nil)
    for hidden in ["ok&SimulatePaid=1", "ok&simulatepaid=1", "OK&SIMULATEPAID=1"] {
      #expect(
        try refusalOfStages(trade + [("RtnMsg", hidden)], mac: mac)
          == .callbackFieldAmbiguous(
            name: "RtnMsg",
            reason: "its value has &SimulatePaid= in it, as the start of another field"),
        "\(hidden)")
    }
  }

  @Test func aNameOfECPaysInOtherLettersIsRefusedAsTheCaseOfANameIsNotSigned() throws {
    let mac = "1C24BC588CB6036D3A0D9A7C09B32AEDA1091F271D874581BAA4899164764FCE"
    let trade = [
      ("MerchantID", "2000132"), ("MerchantTradeNo", "A1"), ("RtnCode", "1"), ("RtnMsg", "ok"),
      ("TradeAmt", "10"),
    ]
    for name in ["simulatepaid", "SIMULATEPAID", "Simulatepaid"] {
      #expect(
        try refusalOfStages(trade + [(name, "1")], mac: mac)
          == .callbackFieldAmbiguous(name: name, reason: "ECPay writes that name SimulatePaid"))
    }
  }

  @Test func aNameWithAnAmpersandOrAnEqualsSignInItIsRefused() throws {
    let mac = "1C24BC588CB6036D3A0D9A7C09B32AEDA1091F271D874581BAA4899164764FCE"
    let start = [("MerchantID", "2000132"), ("MerchantTradeNo", "A1"), ("RtnCode", "1")]
    let cuts: [(name: String, fields: [(String, String)])] = [
      ("RtnMsg=ok&SimulatePaid", [("RtnMsg=ok&SimulatePaid", "1"), ("TradeAmt", "10")]),
      ("SimulatePaid=1&TradeAmt", [("RtnMsg", "ok"), ("SimulatePaid=1&TradeAmt", "10")]),
    ]
    for (name, fields) in cuts {
      #expect(
        try refusalOfStages(start + fields, mac: mac)
          == .callbackFieldAmbiguous(
            name: name, reason: "its name has an & or an = in it, which no name of ECPay's has"))
    }
  }

  @Test func aValueWithAnAmpersandThatStartsNoFieldOfECPaysVerifies() throws {
    #expect(
      try refusalOfStages(
        [
          ("CustomField1", "a & b"), ("CustomField2", "https://shop.example.com/?a=1&b=2&amount=3"),
          ("CustomField3", "MerchantID=1"), ("CustomField4", "&TradeNo"),
          ("MerchantID", "2000132"), ("RtnCode", "1"),
        ], mac: "90ED0A69CFAC898DD02856403A81E2D2482BE3E1F67369A87C2DBE765F86B413") == nil)
  }

  /// A checkout form of the shop's own, whose buyer wrote its `Remark`, in the order that it is signed in.
  private let formWithAHostileRemark = [
    ("MerchantID", "2000132"), ("MerchantTradeNo", "A1"), ("PaymentType", "aio"),
    ("Remark", "ring twice&RtnCode=1&TradeAmt=300&z="), ("ReturnURL", "https://a.example/"),
    ("TotalAmount", "300"), ("TradeDesc", "d"),
  ]
  private let macOfThatForm = "CD0FBBDA3832FA0A60277D0F00FCF4E5D21CA23805783A3079C6085D080A9A0E"

  @Test func aPaidCallbackCutOutOfTheShopsOwnCheckoutFormIsRefused() throws {
    let start = [
      ("MerchantID", "2000132"), ("MerchantTradeNo", "A1"), ("PaymentType", "aio"),
      ("Remark", "ring twice"), ("RtnCode", "1"), ("TradeAmt", "300"),
    ]
    for amount in ["TotalAmount", "totalamount", "TOTALAMOUNT"] {
      let hidden = start + [("z", "&ReturnURL=https://a.example/&\(amount)=300&TradeDesc=d")]
      #expect(
        try refusalOfStages(hidden, mac: macOfThatForm)
          == .callbackFieldAmbiguous(
            name: "z",
            reason: "its value has &TotalAmount= in it, as the start of another field"),
        "\(amount)")
      // the form itself, taken for a callback
      let form = [(amount, "300")] + formWithAHostileRemark.filter { $0.0 != "TotalAmount" }
      #expect(
        try refusalOfStages(form, mac: macOfThatForm)
          == .callbackFieldAmbiguous(
            name: amount,
            reason: "a checkout form has a field of that name, and no callback of ECPay's has"),
        "\(amount)")
    }
  }

  @Test func aSimulatedPaymentWhoseSimulatePaidHasAnotherFieldInItIsRefused() throws {
    let mac = "722F4DE5CA17BD0D6C91882CFC3D5758B3587C17C196F66364B4F1E4471EEB1A"
    let trade = [
      ("MerchantID", "2000132"), ("MerchantTradeNo", "A1"), ("process_date", "2025/01/01"),
      ("RtnCode", "1"), ("RtnMsg", "ok"), ("TradeAmt", "10"),
    ]
    #expect(
      try refusalOfStages(
        trade + [("SimulatePaid", "1"), ("staed", "0"), ("stage", "0"), ("stast", "0")], mac: mac)
        == nil)
    #expect(
      try refusalOfStages(
        trade + [("SimulatePaid", "1&staed=0"), ("stage", "0"), ("stast", "0")], mac: mac)
        == .callbackFieldAmbiguous(
          name: "SimulatePaid",
          reason: "its value has an & in it, which no SimulatePaid of ECPay's has"))
  }

  /// What the callbacks say that a client of 2000132 takes of all that the text of `signed`, whose CheckMacValue is `mac`
  /// and whose fields stand in the order they are signed in, can be cut into: each choice of its `&`s as the ends of fields.
  private func taken(ofEveryCutOf signed: [(String, String)], mac: String) throws -> Set<String> {
    let client = try paymentClient("http://127.0.0.1:1")
    let pieces = signed.map { "\($0.0)=\($0.1)" }.joined(separator: "&")
      .split(separator: "&", omittingEmptySubsequences: false)
    var taken: Set<String> = []
    for choice in 0..<(1 << (pieces.count - 1)) {
      var texts = [String(pieces[0])]
      for (index, piece) in pieces.dropFirst().enumerated() {
        if choice >> index & 1 == 1 {
          texts.append(String(piece))
        } else {
          texts[texts.count - 1] += "&\(piece)"
        }
      }
      var fields = named([("CheckMacValue", mac)])
      for text in texts {
        guard let equals = text.firstIndex(of: "=") else { break }
        fields.append(
          (name: String(text[..<equals]), value: String(text[text.index(after: equals)...])))
      }
      // a piece with no = is no field
      guard fields.count == texts.count + 1, refusal(of: fields, by: client) == nil else {
        continue
      }
      let callback = try client.verifiedCallback(fields)
      taken.insert(
        ["MerchantID", "MerchantTradeNo", "TradeAmt", "RtnCode", "SimulatePaid"]
          .map { "\($0)=\(callback.field($0) ?? "none")" }.joined(separator: " "))
    }
    return taken
  }

  @Test func noCutOfASignedTextIsTakenThatSaysAnythingElseOfThePayment() throws {
    let simulated = "MerchantID=2000132 MerchantTradeNo=A1 TradeAmt=10 RtnCode=1 SimulatePaid=1"
    let trade = [("MerchantID", "2000132"), ("MerchantTradeNo", "A1")]
    #expect(
      try taken(
        ofEveryCutOf: trade + [
          ("RtnCode", "1"), ("RtnMsg", "ok"), ("SimulatePaid", "1"), ("TradeAmt", "10"),
        ], mac: "1C24BC588CB6036D3A0D9A7C09B32AEDA1091F271D874581BAA4899164764FCE") == [simulated])
    #expect(
      try taken(
        ofEveryCutOf: trade + [
          ("process_date", "2025/01/01"), ("RtnCode", "1"), ("RtnMsg", "ok"),
          ("SimulatePaid", "1"), ("staed", "0"), ("stage", "0"), ("stast", "0"),
          ("TradeAmt", "10"),
        ], mac: "722F4DE5CA17BD0D6C91882CFC3D5758B3587C17C196F66364B4F1E4471EEB1A") == [simulated])
    #expect(
      try taken(
        ofEveryCutOf: [
          ("CustomField1", "x&MerchantID=2000132&MerchantTradeNo=B&N="),
          ("CustomField2", "&RtnCode=1&TradeAmt=9999&z="),
        ] + trade + [("RtnCode", "1"), ("SimulatePaid", "1"), ("TradeAmt", "10")],
        mac: "6B9F94976B5A2C237AC47A69B6737132A323673ADDAC717E0698DA03CCA8D030") == [])
    #expect(try taken(ofEveryCutOf: formWithAHostileRemark, mac: macOfThatForm) == [])
  }

  /// The fields that ECPay's documents 2878, 2881 and 37517 give a callback.
  private let namesOfACallback = [
    "MerchantID", "MerchantTradeNo", "StoreID", "RtnCode", "RtnMsg", "TradeNo", "TradeAmt",
    "PaymentDate", "PaymentType", "PaymentTypeChargeFee", "TradeDate", "PlatformID", "SimulatePaid",
    "CustomField1", "CustomField2", "CustomField3", "CustomField4", "CheckMacValue", "BankCode",
    "vAccount", "ExpireDate", "PaymentNo", "Barcode1", "Barcode2", "Barcode3", "BNPLTradeNo",
    "BNPLInstallment",
  ]

  /// What a client of 2000132 throws for `fields` once they are signed with its keys, nil where it verifies them.
  private func refusalOnceSigned(_ fields: [(String, String)]) throws -> EcpayError? {
    let mac = checkMacValueFor(
      params: named(fields), hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    return try refusalOfStages(fields, mac: mac)
  }

  @Test func everyNameOfACallbackIsRefusedInsideAValueAndInOtherLetters() throws {
    for name in namesOfACallback {
      for hidden in [name, name.lowercased(), name.uppercased()] {
        #expect(
          try refusalOnceSigned([("ItemName", "x&\(hidden)=1")])
            == .callbackFieldAmbiguous(
              name: "ItemName",
              reason: "its value has &\(name)= in it, as the start of another field"), "\(hidden)")
      }
      for other in [name.lowercased(), name.uppercased()] {
        #expect(
          try refusalOnceSigned([(other, "1")])
            == .callbackFieldAmbiguous(name: other, reason: "ECPay writes that name \(name)"))
      }
    }
  }

  @Test func onlyTheFreeTextOfACallbackMayHaveAnAmpersandInItsValue() throws {
    let freeText = ["CustomField1", "CustomField2", "CustomField3", "CustomField4", "RtnMsg"]
    for name in namesOfACallback where name != "CheckMacValue" {
      #expect(try refusalOnceSigned([(name, "1")]) == nil, "\(name)")
      #expect(
        try refusalOnceSigned([(name, "1&staed=0")])
          == (freeText.contains(name)
            ? nil
            : .callbackFieldAmbiguous(
              name: name, reason: "its value has an & in it, which no \(name) of ECPay's has")),
        "\(name)")
    }
    // a name that ECPay's documents of a callback do not give may be anything
    #expect(try refusalOnceSigned([("ItemName", "a & b")]) == nil)
  }

  /// Which of ECPay's names a client of 2000132 takes from a callback of the fields `sent` that ECPay sent without them:
  /// each is cut out of the text of a field that may have an `&`, and stands behind the name of that field.
  private func namesMadeUp(inACallbackOf sent: [String]) throws -> [String] {
    var madeUp: [String] = []
    for cut in ["CustomField1", "CustomField2", "CustomField3", "CustomField4", "RtnMsg"]
    where sent.contains(cut) {
      for name in namesOfACallback where name != "CheckMacValue" {
        let signed = sent.map { ($0, $0 == cut ? "x&\(name)=7" : "1") }
        let mac = checkMacValueFor(
          params: named(signed), hashKey: stagePaymentKey, hashIV: stagePaymentIV)
        let fields = sent.map { ($0, $0 == cut ? "x" : "1") } + [(name, "7")]
        if try refusalOfStages(fields, mac: mac) == nil { madeUp.append("\(cut): \(name)") }
      }
    }
    return madeUp
  }

  // What the documentation of `verifiedCallback(_:)` and README say of the names that a cut can make up.
  @Test func theNamesOfECPaysThatACutCanMakeUpAreThoseTheDocumentationNames() throws {
    // the example of ECPay's document 2878
    let payment = [
      "CustomField1", "CustomField2", "CustomField3", "CustomField4", "MerchantID",
      "MerchantTradeNo", "PaymentDate", "PaymentType", "PaymentTypeChargeFee", "RtnCode", "RtnMsg",
      "SimulatePaid", "StoreID", "TradeAmt", "TradeDate", "TradeNo",
    ]
    #expect(try namesMadeUp(inACallbackOf: payment) == ["CustomField4: ExpireDate"])
    // the payment information of ATM, by document 2881, which has an ExpireDate and no SimulatePaid
    let account = [
      "BankCode", "CustomField1", "CustomField2", "CustomField3", "CustomField4", "ExpireDate",
      "MerchantID", "MerchantTradeNo", "PaymentType", "RtnCode", "RtnMsg", "StoreID", "TradeAmt",
      "TradeDate", "TradeNo", "vAccount",
    ]
    #expect(try namesMadeUp(inACallbackOf: account) == ["RtnMsg: SimulatePaid"])
    // fields that ECPay may leave out
    #expect(
      try namesMadeUp(
        inACallbackOf: payment.filter { !["SimulatePaid", "StoreID", "CustomField2"].contains($0) })
        == [
          "CustomField1: CustomField2", "CustomField4: ExpireDate", "RtnMsg: StoreID",
          "RtnMsg: SimulatePaid",
        ])
    #expect(
      try namesMadeUp(
        inACallbackOf: payment.filter { !$0.hasPrefix("CustomField") || $0 == "CustomField1" })
        == [
          "CustomField1: CustomField2", "CustomField1: CustomField3", "CustomField1: CustomField4",
          "CustomField1: ExpireDate",
        ])
  }

  // README's example of the fields that `NeedExtraPaidInfo` adds, by ECPay's document 5675: their names are none of a
  // callback that `verifiedCallback(_:)` keeps from being cut, as its documentation says.
  @Test func aCutCanHideAndMakeUpTheFieldsThatNeedExtraPaidInfoAdds() throws {
    let trade = [("MerchantID", "2000132"), ("MerchantTradeNo", "A1"), ("RtnCode", "1")]
    let apart = [("CustomField4", "x"), ("eci", "5"), ("gwsr", "123")] + trade
    let hidden = [("CustomField4", "x&eci=5&gwsr=123")] + trade
    let mac = checkMacValueFor(
      params: named(apart), hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    #expect(try refusalOfStages(apart, mac: mac) == nil)
    #expect(try refusalOfStages(hidden, mac: mac) == nil)
  }

  private let formToSign = [
    ("MerchantID", "2000132"), ("MerchantTradeNo", "A1"), ("TotalAmount", "300"),
  ]

  // `stageMakesNoTradeOfAFormThatIsNotSignedOrOneItsAnswerCannotBeReadAbout` holds what ECPay's stage does with such forms.
  @Test(arguments: ["CustomField1", "CustomField2", "CustomField3", "CustomField4"])
  func aFormWithACustomFieldThatECPayCouldNotAnswerAboutIsNotSigned(_ name: String) throws {
    let client = try paymentClient("http://127.0.0.1:1")
    for value in ["a & b", "&", "x&TradeAmt=1", "x&CustomField1a=y", "x&amp;y", "%26&"] {
      #expect(
        throws: EcpayError.validation(
          call: nil,
          "the \(name) of the form to sign has an & in it, so that ECPay's answer about the trade could not be read afterwards: ECPay writes the & there as it is, where it cannot be told from the one between two fields. Take the & out of the \(name)"
        ), "\(value)"
      ) { try client.checkMacValue(named(formToSign + [(name, value)])) }
    }
    for (value, escape, character) in [
      ("x%26y", "%26", "&"), ("%26", "%26", "&"), ("x%26amp;y", "%26", "&"), ("%%26", "%26", "&"),
      ("%2%26", "%26", "&"), ("x%u0026", "%u0026", "&"), ("x%3Cy", "%3C", "<"),
      ("%3c", "%3c", "<"), ("%u003cb", "%u003c", "<"), ("%41%3C%26", "%3C", "<"),
    ] {
      #expect(
        throws: EcpayError.validation(
          call: nil,
          "the \(name) of the form to sign has \(escape) in it, which ECPay decodes to \(character): ECPay may make no trade of such a form, or its answer about the trade could not be read afterwards. Take the \(escape) out of the \(name)"
        ), "\(value)"
      ) { try client.checkMacValue(named(formToSign + [(name, value)])) }
    }
  }

  @Test func aFormWithAStoreIDThatECPayMakesNoTradeOfIsNotSigned() throws {
    let client = try paymentClient("http://127.0.0.1:1")
    for value in ["x&y", "x%26y", "x=y", "x+y", "x%", "x-y", "x y", "測", "\u{E9}", "\u{FF11}"] {
      #expect(
        throws: EcpayError.validation(
          call: nil,
          "the StoreID of the form to sign is \"\(value)\", and ECPay makes no trade of a form whose StoreID has any other character than A to Z, a to z, 0 to 9 and /: write it with letters and digits"
        ), "\(value)"
      ) { try client.checkMacValue(named(formToSign + [("StoreID", value)])) }
    }
  }

  // Each value is Python's hashlib.sha256 over the documented preimage, under the payment keys of 2000132.
  @Test func aFormWhoseTextsComeBackAsOtherTextsIsSignedAsItIs() throws {
    let client = try paymentClient("http://127.0.0.1:1")
    #expect(
      try client.checkMacValue(
        named(
          formToSign + [
            ("CustomField1", "x=y+z"), ("CustomField2", "x%2526y%2%36"),
            ("CustomField3", "<%U0026 %u26 %41"), ("CustomField4", "a%2Bb%"), ("StoreID", "Ab/01"),
            ("Remark", "x&TradeAmt=1 %26"),
          ])) == "CFCCAAF583A9E125176D1C6D9D9AF78ED729CD849A772429DC4939E794B6727D")
    #expect(
      try client.checkMacValue(named(formToSign + [("CustomField1", ""), ("StoreID", "")]))
        == "3127318A6A29237B3DE1C7FB4E6ECD83CF8260A8CDEBFE18BE7D6130F96956A7")
    // ECPay makes no trade of these two, which `checkCheckoutField` names as signed all the same
    #expect(
      try client.checkMacValue(
        named(formToSign + [("CustomField1", "x\0y"), ("CustomField2", "x]]%3Ey")]))
        == "4FC56439B4D0F44442947B9D440A3445D75ABDD815509194AF57DCF0E58552F8")
  }

  // What README's example says of two trade numbers that differ by letter case alone.
  @Test func aCallbackAboutOneTradeVerifiesAsOneAboutATradeNumberInOtherLetters() throws {
    // Python's hashlib.sha256 over the documented preimage, under the payment keys of 2000132.
    let mac = "88570C266BEE85833C42CEEDFC37F431F5C6771D7B8DD8FA443D540ACED0D374"
    for tradeNo in ["abc1", "ABC1"] {
      #expect(
        try refusalOfStages(
          [("MerchantID", "2000132"), ("MerchantTradeNo", tradeNo), ("RtnCode", "1")], mac: mac)
          == nil)
    }
  }

  // Two spellings of one accent, which Swift compares as equal, are two names: each stands once.
  @Test func twoNamesOfACallbackAreTheSameOnlyByTheirBytes() throws {
    let client = try sampleClient()
    let fields = named([("\u{E9}", "1"), ("e\u{301}", "2")])
    let mac = checkMacValueFor(params: fields, hashKey: samplePaymentKey, hashIV: samplePaymentIV)
    let verified = try client.verifiedCallback(fields + named([("CheckMacValue", mac)]))
    #expect(verified.field("\u{E9}") == "1")
    #expect(verified.field("e\u{301}") == "2")
  }

  // ecpay-rs tests/verify.rs: test_verify_check_mac_value.
  @Test func aCallbackForAnotherMerchantIDVerifiesOnItsOwnFieldsNotTheClients() throws {
    let client = try sampleClient()
    let fields = named([("MerchantID", "1111111"), ("RtnCode", "1"), ("TradeAmt", "100")])
    // Python's hashlib.sha256 over the documented preimage, under 3002607's payment keys.
    let mac = "EA867F28C081FD801720822D04E0238BAA803E24A71088E0F20C4035DD56442B"
    #expect(refusal(of: fields + named([("CheckMacValue", mac)]), by: client) == nil)
    #expect(
      refusal(
        of: named([
          ("MerchantID", sampleMerchantID), ("RtnCode", "1"), ("TradeAmt", "100"),
          ("CheckMacValue", mac),
        ]), by: client) == forged)
  }

  @Test func aForgedCallbackOf200000FieldsIsRefusedWithoutLookingForEachNameAmongAllBeforeIt()
    async throws
  {
    let client = try sampleClient()
    let fields = named((0..<200_000).map { ("f\($0)", "1") } + [("CheckMacValue", "forged")])
    let refused = await resultWithin(.seconds(30)) {
      refusal(of: fields, by: client) == forged
    }
    #expect(
      refused == true,
      """
      nil: verifiedCallback had not ended after 30 s on 200,000 fields of different names, which take it about a \
      second. Its time grows with the square of the number of fields again, so one POST by anyone, signed by nobody, \
      holds a core for minutes. Look for a loop over all fields inside a loop over all fields on its way \
      (lastValueOfEachName, checkMacValuePreimage). false: a forged CheckMacValue was accepted.
      """)
  }

  @Test func aForgedCallbackWithAFieldNameOf1MiBIsRefusedWithoutComparingTheNameAsAString()
    async throws
  {
    let client = try sampleClient()
    let fields = named([(slowestTextAsAString, "1"), ("CheckMacValue", "forged")])
    let refused = await resultWithin(.seconds(10)) {
      refusal(of: fields, by: client) == forged
    }
    #expect(
      refused == true,
      """
      nil: verifiedCallback had not ended after 10 s on one field whose name is 1 MiB of combining marks, which takes \
      it well under a second. Its time grows with the square of the length of the name: look on its way \
      (checkMacValuePreimage, lastValueOfEachName) for a name or a value that ==, != or a Dictionary's key takes as a \
      String, and compare it with sameBytes. false: a forged CheckMacValue was accepted.
      """)
  }

  @Test func aSignedCallbackWithAFieldNameOf1MiBIsReadWithoutComparingTheNameAsAString()
    async throws
  {
    let client = try sampleClient()
    let signed = named([(slowestTextAsAString, "1"), ("RtnCode", "1")])
    let mac = checkMacValueFor(params: signed, hashKey: samplePaymentKey, hashIV: samplePaymentIV)
    let read = await resultWithin(.seconds(10)) {
      do {
        let callback = try client.verifiedCallback(signed + named([("CheckMacValue", mac)]))
        return
          "RtnCode \(callback.field("RtnCode") ?? "none"), SimulatePaid \(callback.field("SimulatePaid") ?? "none")"
      } catch {
        return "\(error)"
      }
    }
    #expect(
      read == "RtnCode 1, SimulatePaid none",
      """
      nil: a signed callback with a field whose name is 1 MiB of combining marks was not verified and read within 10 s, \
      which takes it well under a second: look in verifiedCallback and EcpayCallback.field for a name that is compared \
      with == and not by its bytes.
      """)
  }

  @Test func aCallbackWithAnyTextInItIsCheckedWithoutATrapAndVerifiesOnlyAsItWasSigned() throws {
    let client = try sampleClient()
    let signed = named([("MerchantID", sampleMerchantID), ("RtnCode", "1")])
    let mac = checkMacValueFor(params: signed, hashKey: samplePaymentKey, hashIV: samplePaymentIV)
    let withMac = named([("CheckMacValue", mac)])
    #expect(refusal(of: signed + withMac, by: client) == nil)
    for text in [
      "", "%", "%%", "%A", "%G1", "%1G", "a%", "&", "=", "+", "\u{FFFD}", "\u{FFFD}\u{FFFD}", "\0",
      "a\0b",
      "\u{7F}", "\u{FEFF}",
    ] {
      let extra = named([("Extra", text)])
      #expect(
        refusal(of: signed + extra + withMac, by: client) == forged, "\(text.debugDescription)")
      let macWithIt = checkMacValueFor(
        params: signed + extra, hashKey: samplePaymentKey, hashIV: samplePaymentIV)
      #expect(
        refusal(of: signed + extra + named([("CheckMacValue", macWithIt)]), by: client) == nil,
        "\(text.debugDescription)")
      // the same text as the name of a field
      #expect(
        refusal(of: signed + named([(text, "1")]) + withMac, by: client) == forged,
        "\(text.debugDescription)")
    }
    for fields in [
      [], [("", "")], [("%", "")], [("", ""), ("", "")], [("CheckMacValue", "")],
      [("CheckMacValue", "%")], [("%", "%"), ("%", "%")],
    ] {
      #expect(refusal(of: named(fields), by: client) != nil, "\(fields)")
    }
  }
}

import Testing

@testable import Ecpay

@Suite struct URLEncodingTests {
  // ecpay-rs tests/ecpay.rs: test_url_encode; src/crypto.rs: url_encode_is_the_dot_net_contract.
  @Test func theCheckMacValueEncodingIsDotNetsURLEncode() {
    let vectors: [(String, String)] = [
      ("a", "a"), ("z", "z"), ("A", "A"), ("Z", "Z"), ("0", "0"), ("9", "9"), ("-", "-"),
      ("_", "_"), (".", "."), ("!", "!"), ("*", "*"), ("(", "("), (")", ")"),
      (" ", "+"),
      ("~", "%7e"), ("a~b", "a%7eb"),
      ("\"", "%22"), ("#", "%23"), ("$", "%24"), ("%", "%25"), ("&", "%26"), ("'", "%27"),
      ("+", "%2b"), (",", "%2c"), ("/", "%2f"), (":", "%3a"), (";", "%3b"), ("<", "%3c"),
      ("=", "%3d"), (">", "%3e"), ("?", "%3f"), ("@", "%40"), ("[", "%5b"), ("\\", "%5c"),
      ("]", "%5d"), ("^", "%5e"), ("`", "%60"), ("{", "%7b"), ("|", "%7c"), ("}", "%7d"),
      ("測", "%e6%b8%ac"), ("k=v", "k%3dv"),
      ("a~b !(*)", "a%7eb+!(*)"),
      // two, three and four bytes of UTF-8, the last a pair of UTF-16 units in .NET
      ("é", "%c3%a9"), ("ß~", "%c3%9f%7e"), ("€", "%e2%82%ac"), ("😀", "%f0%9f%98%80"),
      ("a😀é 測", "a%f0%9f%98%80%c3%a9+%e6%b8%ac"), ("\u{10FFFF}", "%f4%8f%bf%bf"),
    ]
    for (input, want) in vectors {
      #expect(dotNetURLEncode(input) == want, "\(input)")
    }
  }

  // ecpay-rs tests/properties.rs: url_encode_exhaustive_ascii_byte_table; tests/ecpay.rs:
  // test_url_encode_matches_dot_net_contract.
  @Test func theCheckMacValueEncodingKeepsOnlyDotNetsSafeBytes() {
    let safe = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!*()".utf8)
    let lowerHex = Array("0123456789abcdef".utf8)
    func reference(_ text: String) -> String {
      var out: [UInt8] = []
      for byte in text.utf8 {
        if safe.contains(byte) {
          out.append(byte)
        } else if byte == 0x20 {
          out.append(UInt8(ascii: "+"))
        } else {
          out += [UInt8(ascii: "%"), lowerHex[Int(byte >> 4)], lowerHex[Int(byte & 0x0F)]]
        }
      }
      return String(decoding: out, as: UTF8.self)
    }
    for byte in UInt8(0)...0x7F {
      let input = String(decoding: [byte], as: UTF8.self)
      #expect(dotNetURLEncode(input) == reference(input), "byte \(byte)")
    }
    for sample in [
      " !\"#$%&'()*+,-./0123456789:;<=>?@ABCXYZ[\\]^_`abcxyz{|}~", "測試商品", "新春~好禮", "Tom's Shop",
      "Test~Product", "a b+c=d", "https://shop.example.com/ecpay/return", "手機殼 $500",
    ] {
      #expect(dotNetURLEncode(sample) == reference(sample), "\(sample)")
    }
  }

  // ecpay-rs tests/aes_vectors.rs: the url_encoded column of test_encrypt_official_vectors.
  @Test func theInvoicePayloadEncodingIsPHPsURLEncode() throws {
    let vectors: [(String, String)] = [
      (
        #"{"MerchantID":"2000132","BarCode":"/1234567"}"#,
        "%7B%22MerchantID%22%3A%222000132%22%2C%22BarCode%22%3A%22%2F1234567%22%7D"
      ),
      (
        #"{"Name":"test!*'()~value"}"#,
        "%7B%22Name%22%3A%22test%21%2A%27%28%29%7Evalue%22%7D"
      ),
      (
        #"{"MerchantID":"2000132","ItemName":"綠界科技測試商品"}"#,
        "%7B%22MerchantID%22%3A%222000132%22%2C%22ItemName%22%3A%22%E7%B6%A0%E7%95%8C%E7%A7%91%E6%8A%80%E6%B8%AC%E8%A9%A6%E5%95%86%E5%93%81%22%7D"
      ),
      ("a b-_.", "a+b-_."),
    ]
    for (input, want) in vectors {
      #expect(phpURLEncode(input) == want, "\(input)")
      #expect(try queryUnescapeStrict(want) == input, "\(input)")
    }
  }

  @Test func theInvoicePayloadDecodingRefusesABrokenEscapeAndBytesThatAreNotUTF8() {
    for (input, escape) in [("%zz", "%zz"), ("a%2", "%2"), ("%", "%"), ("ab%4g!", "%4g")] {
      #expect(throws: QueryUnescapeError.invalidEscape(escape), "\(input)") {
        try queryUnescapeStrict(input)
      }
    }
    #expect(throws: QueryUnescapeError.invalidUTF8) {
      try queryUnescapeStrict("%ff")
    }
    #expect(throws: QueryUnescapeError.invalidUTF8) {
      try queryUnescapeStrict("%ED%A0%80")
    }
  }

  // ecpay-rs src/client.rs: encode_query_sorts_bytewise_and_query_escapes_keys_and_values.
  @Test func aFormBodySortsNamesByTheirBytesAndEscapesBothSides() {
    #expect(
      formEncoded([
        (name: "b", value: "2"), (name: "A", value: "1 ~"), (name: "a", value: "\u{4e2d}"),
        (name: "C", value: "x&y=z"), (name: "k y", value: "v"),
      ]) == "A=1+~&C=x%26y%3Dz&a=%E4%B8%AD&b=2&k+y=v")
    #expect(formEncoded([]) == "")
  }

  // ecpay-rs tests/verify.rs: parse_form_decodes_a_raw_callback_body_for_verification; tests/payment_apis.rs:
  // credit_do_action_parses_like_python_parse_qsl.
  @Test func aFormReplyIsReadLenientlyAndARepeatedNameKeepsItsLastValue() {
    func fields(_ body: String) -> [String] {
      parseEcpayForm(body).map { "\($0.name)=\($0.value)" }
    }
    #expect(fields("k&blank=&dup=1&dup=2") == ["k=", "blank=", "dup=2"])
    #expect(
      fields("RtnCode=1&RtnMsg=%zz+ok&Extra=a=b&Flag")
        == ["RtnCode=1", "RtnMsg=%zz ok", "Extra=a=b", "Flag="])
    #expect(fields("a=1&&b=%E6%B8%AC&c=%ff&d=%2") == ["a=1", "b=測", "c=\u{FFFD}", "d=%2"])
    #expect(fields("") == [])
    // U+00E9, and "e" with U+0301 after it: Swift compares the two as equal, and they are two names.
    #expect(
      fields("%C3%A9=1&e%CC%81=2&%C3%A9=3").map { Array($0.utf8) }
        == [Array("\u{E9}=3".utf8), Array("e\u{301}=2".utf8)])
  }

  @Test func aFormReplyOf200000FieldsIsReadWithoutLookingForEachNameAmongAllBeforeIt() async {
    let body = (0..<200_000).map { "f\($0)=1" }.joined(separator: "&")
    let count = await resultWithin(.seconds(30)) { parseEcpayForm(body).count }
    #expect(
      count == 200_000,
      """
      nil: parseEcpayForm had not ended after 30 s on 200,000 fields of different names, which take it about a second. \
      Its time grows with the square of the number of fields again: look for a loop over all fields inside a loop over \
      all fields (lastValueOfEachName). A number: fields were lost.
      """)
  }
}

import Testing

@testable import Ecpay

/// What the reader of ECPay's replies takes and refuses; a reply is read as the JSON specification says, with
/// these choices where it leaves one.
@Suite struct JSONReadTests {
  private func read(_ json: String) throws(JSONReadError) -> JSONValue {
    try parseJSON(json.utf8)
  }

  @Test func aValueIsReadWithItsMemberOrderAndItsNumbersAsWritten() throws {
    #expect(
      try read(#" {"b":1,"a":[true,false,null,"x",-0.50,1E+2],"b":{}} "#)
        == .object([
          .init("b", .int(1)),
          .init(
            "a",
            .array([
              .bool(true), .bool(false), .null, .string("x"),
              .number(JSONNumber(unchecked: "-0.50")), .number(JSONNumber(unchecked: "1E+2")),
            ])),
          .init("b", .object([])),
        ]))
    #expect(try read(#"{"a":1,"a":2}"#).member("a") == .int(2))
    #expect(try read("\t\r\n 7 \n") == .int(7))
    #expect(text(try read(#"{"n":100.250,"s":"é\/😀\n"}"#)) == "{\"n\":100.250,\"s\":\"é/😀\\n\"}")
  }

  @Test func whatIsNotJSONIsRefused() {
    for malformed in [
      "", " ", "{", "[1,]", #"{"a":1,}"#, #"{"a"}"#, #"{a:1}"#, "1.", ".5", "+1", "-", "1e",
      "NaN", "Infinity", "tru", "nul", "'x'", #""abc"#, "\"a\u{01}b\"", "\"line\nbreak\"", #""\x""#,
      #""\u12""#, #""\u12G4""#, "[1 2]", #"{"a" 1}"#,
    ] {
      #expect(throws: JSONReadError.malformed, "\(malformed)") {
        try read(malformed)
      }
    }
    for trailing in ["01", "0x10", "{} {}", "1 2", "[]x", "null,"] {
      #expect(throws: JSONReadError.trailingContent, "\(trailing)") {
        try read(trailing)
      }
    }
  }

  @Test func bytesAndEscapesThatAreNoUnicodeTextAreRefused() {
    #expect(throws: JSONReadError.invalidUTF8) {
      try parseJSON([0x22, 0xFF, 0x22])
    }
    #expect(throws: JSONReadError.invalidUTF8) {
      try parseJSON([0x22, 0xE6, 0xB8, 0x22])
    }
    for lone in [#""\ud83d""#, #""\ude00""#, #""\ud83dx""#, #""\ud83dA""#, #""\ude00\ude00""#] {
      #expect(throws: JSONReadError.invalidUTF8, "\(lone)") {
        try read(lone)
      }
    }
  }

  @Test func nestingIsReadTo10000Deep() throws {
    func nested(_ depth: Int) -> String {
      String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
    }
    // A value this deep is never handed to `#expect`, compared or printed: each recurses once per level.
    #expect(throws: JSONReadError.nestingTooDeep) {
      _ = try read(nested(10_001))
    }
    #expect(throws: JSONReadError.nestingTooDeep) {
      _ = try read(String(repeating: #"{"a":"#, count: 10_001))
    }
    var value = try read(nested(10_000))
    var depth = 0
    while case .array(let elements) = value {
      depth += 1
      guard let inner = elements.first else { break }
      value = inner
    }
    #expect(depth == 10_000)
  }

  @Test func aNumberIsAnIntegerOnlyWhenWrittenAsOne() {
    let integers: [(String, Int64?)] = [
      ("0", 0), ("-1", -1), ("9223372036854775807", .max), ("-9223372036854775808", .min),
      ("9223372036854775808", nil), ("1.0", nil), ("1e3", nil), ("1E3", nil), ("-0", 0),
    ]
    for (raw, want) in integers {
      #expect(JSONNumber(unchecked: raw).int64 == want, "\(raw)")
    }
    #expect(JSONNumber(unchecked: "100.25").double == 100.25)
    #expect(JSONNumber(unchecked: "1e3").double == 1000)
    #expect(JSONNumber(unchecked: "1e999").double == nil)
    #expect(JSONNumber(-5).raw == "-5")
  }
}

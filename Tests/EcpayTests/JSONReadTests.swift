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

  @Test(arguments: [
    (opened: "[", element: "0", closed: "]"), (opened: "{", element: #""a":0"#, closed: "}"),
  ])
  func aListOrObjectOf524288ElementsIsReadWithoutCopyingItForEachElement(
    opened: String, element: String, closed: String
  ) async throws {
    let count = 524_288
    let json = opened + Array(repeating: element, count: count).joined(separator: ",") + closed
    let ended = await resultWithin(.seconds(30)) {
      Result { () throws(JSONReadError) in try parseJSON(json.utf8) }
    }
    let result = try #require(
      ended,
      """
      parseJSON had not ended after 30 s on \(count) elements of \(opened)\(element),…\(closed), which take it about a \
      second. Its time grows with the square of the number of elements again: look in parseValue for a list or an \
      object that is held twice while an element is appended, so that each append copies it.
      """)
    let read: Int? =
      switch try result.get() {
      case .array(let elements): elements.count
      case .object(let members): members.count
      default: nil
      }
    #expect(
      read == count,
      """
      parseJSON read another number of elements than were written, or (nil) neither a list nor an object: look in \
      parseValue at what is appended to the open container.
      """)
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

  @Test func escapesThatAreNoUnicodeTextAreRefused() {
    // a lead surrogate escape with no trail surrogate after it: none, a literal, a unit that is no surrogate, or another lead
    for lone in [
      #""\ud83d""#, #""\ude00""#, #""\ud83dx""#, #""\ud83dA""#, #""\ude00\ude00""#,
      #""\ud83d\ud83d""#,
      #""\ud83d\u0041""#, #""\ud83d\u0020""#, #""\ude00\ud83d""#,
    ] {
      #expect(throws: JSONReadError.invalidUTF8, "\(lone)") {
        try read(lone)
      }
    }
  }

  @Test func eachEscapeIsReadAsTheCharacterItNamesAndAUescapeAsItsUnitOrItsSurrogatePair() throws {
    #expect(try read(#""\"\\\/\b\f\n\r\t""#) == .string("\"\\/" + "\u{08}\u{0C}\n\r\t"))
    #expect(try read(#""\u0041\u00e9\u4e2d\u0000""#) == .string("Aé中\u{0}"))
    // U+1F600 is written in UTF-16 as the lead surrogate D83D and the trail one DE00
    #expect(try read(#""\ud83d\ude00""#) == .string("😀"))
    #expect(try read(#""\ud83d\ude00\u0041""#) == .string("😀A"))
    #expect(text(try read(#""\ud83d\ude00""#)) == "\"😀\"")
  }

  // The value's writer, its comparison and its release recurse once per level.
  @Test func nestingIsReadTo128DeepAndSuchAValueIsComparedAndWrittenBack() throws {
    func nested(_ depth: Int) -> String {
      String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
    }
    let deepest = try read(nested(128))
    #expect(deepest == (try read(nested(128))))
    #expect(text(deepest) == nested(128))
    #expect(throws: JSONReadError.nestingTooDeep) {
      try read(nested(129))
    }
    #expect(throws: JSONReadError.nestingTooDeep) {
      try read(String(repeating: #"{"a":"#, count: 129))
    }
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

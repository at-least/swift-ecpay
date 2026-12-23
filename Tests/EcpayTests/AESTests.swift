import Crypto
import CryptoExtras
import Foundation
import Testing

@testable import Ecpay

// The key and the IV of the encryption sample ECPay publishes in its 信用卡 APP SDK 介接技術文件 (gw_p603, V 1.0.2, appendix 1,
// https://www.ecpay.com.tw/Content/files/gw_p603.pdf), whose text and ciphertext are the vector "plain sample" below. They
// are no merchant's.
private let sampleKey = Array("A123456789012345".utf8)
private let sampleIV = Array("B123456789012345".utf8)

/// One block under AES-CBC with no padding added, so a test chooses the padding bytes `ecpayAESDecrypt` meets.
private func rawBlock(_ block: [UInt8]) throws -> String {
  try AES._CBC.encrypt(
    block, using: SymmetricKey(data: sampleKey), iv: AES._CBC.IV(ivBytes: sampleIV),
    noPadding: true
  ).base64EncodedString()
}

@Suite struct AESTests {
  // ecpay-rs tests/aes_vectors.rs: test_encrypt_official_vectors, test_decrypt_official_vector,
  // test_encrypt_data_official_vectors, test_encrypt_data_url_encoding_form; tests/ecpay.rs: test_encrypt,
  // test_decrypt.
  @Test func theInvoicePayloadEncryptsToECPaysPublishedCiphertexts() throws {
    let vectors:
      [(name: String, json: String, key: String, iv: String, form: String, cipher: String)] =
        [
          (
            "insertion-order", #"{"MerchantID":"2000132","BarCode":"/1234567"}"#,
            stageInvoiceKey, stageInvoiceIV,
            "%7B%22MerchantID%22%3A%222000132%22%2C%22BarCode%22%3A%22%2F1234567%22%7D",
            "XeEOdHpTRvxKEqs/JD9RSd16s7VtpyWVCN6AV44pKTW3DVa6yI7vKmjBRp2eulDhXoru/qBqFDBH3fEqlkMn3bbJfJBfGAq+v+SvttutYnc="
          ),
          (
            "alphabetical-order", #"{"BarCode":"/1234567","MerchantID":"2000132"}"#,
            stageInvoiceKey, stageInvoiceIV,
            "%7B%22BarCode%22%3A%22%2F1234567%22%2C%22MerchantID%22%3A%222000132%22%7D",
            "r0JSyF9wVmywUav725b3rdJs3xp/ekrC/7PGb18zhKyXkPsamV9l4rPnBkaaraPcHtMSwrmSPP3wuS7b8g/aAKGs0iGiknpgpbdXKXvFrYM="
          ),
          (
            "special-chars", #"{"Name":"test!*'()~value"}"#,
            stageInvoiceKey, stageInvoiceIV,
            "%7B%22Name%22%3A%22test%21%2A%27%28%29%7Evalue%22%7D",
            "uvI4yrErM37XNQkXGAgRgBuDOiJoVs72Xn/rum9Ejl1DSna4HyLSoY7764PmhTR7JXb9jJWLSjCGcZEDeFiABg=="
          ),
          (
            "pkcs7-32-byte-boundary", #"{"N":"1234567890"}"#,
            stageInvoiceKey, stageInvoiceIV,
            "%7B%22N%22%3A%221234567890%22%7D",
            "gVwWJnIpl1m3ZDypcRAjiCctilYnQhHn4h8OzJP5IxQPov7HuysXX+jPONvrHS7Z"
          ),
          (
            "utf-8", #"{"MerchantID":"2000132","ItemName":"綠界科技測試商品"}"#,
            stageInvoiceKey, stageInvoiceIV,
            "%7B%22MerchantID%22%3A%222000132%22%2C%22ItemName%22%3A%22%E7%B6%A0%E7%95%8C%E7%A7%91%E6%8A%80%E6%B8%AC%E8%A9%A6%E5%95%86%E5%93%81%22%7D",
            "XeEOdHpTRvxKEqs/JD9RSd16s7VtpyWVCN6AV44pKTVKsXddZRgV+Cle9oeB2PqsEC2O0oDi4kObiCtdGznG9aAX69Kj0//VjGXhieBYZ3RuGW9v20xQyBevaBwtOvg1lYjlDw6jsgfToGMUvlGsIJ2DO6/tbXjNZumnRgj2GCSj7LLDRBU3KlkUWji16nO1"
          ),
          (
            "ecpg-payment-account", #"{"MerchantID":"3002607","RespondType":"JSON"}"#,
            samplePaymentKey, samplePaymentIV,
            "%7B%22MerchantID%22%3A%223002607%22%2C%22RespondType%22%3A%22JSON%22%7D",
            "udqjXgM+7Q6lCrrculcvzUFnN5zv0ibax1glKFxrORoO0sl6pcoib/QDYPKCAP57ME4+3Yo84XmyabVFnxriMTuy9JK/RXS7DtEOvF+PUoU="
          ),
          (
            "plain sample", #"{"Name":"Test","ID":"A123456789"}"#,
            "A123456789012345", "B123456789012345",
            "%7B%22Name%22%3A%22Test%22%2C%22ID%22%3A%22A123456789%22%7D",
            "7woM9RorZKAtXJRVccAb0qhHYm+5lnlhBzyfh5EZdNck7PacNsRHgv/Jvp//ajJidqcQcs0UmAgPQVjXQHeziw=="
          ),
        ]
    for vector in vectors {
      let key = Array(vector.key.utf8)
      let iv = Array(vector.iv.utf8)
      #expect(
        try ecpayAESEncrypt(plaintext: Array(vector.form.utf8), key: key, iv: iv) == vector.cipher,
        "\(vector.name)")
      #expect(
        try ecpayAESDecrypt(ciphertext: vector.cipher, key: key, iv: iv) == vector.form,
        "\(vector.name)")
      let keys = try EcpayKeys(key: vector.key, iv: vector.iv)
      #expect(try keys.encryptData(json: vector.json) == vector.cipher, "\(vector.name)")
      #expect(try keys.decryptData(vector.cipher) == vector.json, "\(vector.name)")
    }
  }

  // OpenSSL's `enc -aes-192-cbc` and `-aes-256-cbc` over Python's quote_plus with `~` as %7E.
  @Test func aKeyOf24Or32BytesEncryptsWithAES192OrAES256() throws {
    let iv = "B123456789012345"
    let vectors: [(key: String, json: String, cipher: String)] = [
      (
        "A12345678901234567890123", #"{"Name":"Test","ID":"A123456789"}"#,
        "b0Q9CrLWdvQGkOTiPYcorxTqOyuYGfk+FMwXyaRAg2QJL54SjpTDMGVo/yHi8FxkHrStatDz1ZZFO+g2D2wLMw=="
      ),
      (
        "A12345678901234567890123", #"{"Reason":"a~b c","ItemName":"測 試"}"#,
        "up+heHtGG/M3nlTlxoDvU/kbBWDMs+Utpx7ke1QVrRGCkY7qeLnygf72hDQT4mzouUBWoVAuizipNtI5QuMOt8cWG8pyC2dFCCNW3TsWRas="
      ),
      (
        "A12345678901234567890123", #"{"N":"1234567890"}"#,
        "UiJYJBLxtfVghOvnm5u540agClIn1EgK5mDvfrQixfvbXdE1w806hmfdm1B/+xwX"
      ),
      (
        "A1234567890123456789012345678901", #"{"Name":"Test","ID":"A123456789"}"#,
        "Bt8cjVU4ZeBDAAeVW/lYXpsemCFkR68UgrJQzDqhNjlIVpZtQEXnWZGew5V/MB8cbmplqdPzA7yDaiF3WRh9TQ=="
      ),
      (
        "A1234567890123456789012345678901", #"{"Reason":"a~b c","ItemName":"測 試"}"#,
        "XXfRnhYniZjKEu+rvTw/H+pdPnYpvgp/4h/3fXVI1H+72r4saQxKVQdtZMZvugCZK/nZIAxa2DBVc0tAZiIgMkoAY7ak6L7hWQThSk4ZfCI="
      ),
      (
        "A1234567890123456789012345678901", #"{"N":"1234567890"}"#,
        "xct0H51k+L0OhuHdTJ9oAcQJKiPBAkQhWS+EU+X3rlUT95W/A55OYKoJKWwGXpKj"
      ),
    ]
    for vector in vectors {
      let keys = try EcpayKeys(key: vector.key, iv: iv)
      #expect(try keys.encryptData(json: vector.json) == vector.cipher, "\(vector.json)")
      #expect(try keys.decryptData(vector.cipher) == vector.json, "\(vector.json)")
    }
  }

  // ecpay-rs tests/aes_vectors.rs: test_encrypt_data_no_html_escape.
  @Test func theInvoicePayloadKeepsAngleBracketsAndAmpersandsAsTheyAre() throws {
    let cipher = try ecpayEncryptJSONText(
      text(.object([.init("Company", .string("A&B <Co>"))])), key: sampleKey, iv: sampleIV)
    #expect(
      try ecpayAESDecrypt(ciphertext: cipher, key: sampleKey, iv: sampleIV)
        == "%7B%22Company%22%3A%22A%26B+%3CCo%3E%22%7D")
  }

  // ecpay-rs tests/crypto.rs: test_encrypt_decrypt_round_trip, test_encrypt_data_decrypt_data_round_trip.
  @Test func whatIsEncryptedDecryptsToItselfAtEveryPaddingLength() throws {
    for input in [
      "", "a", "012345678901234", "0123456789012345", "01234567890123456", "中文與符號 %&=+/",
      String(repeating: "x", count: 100),
    ] {
      let cipher = try ecpayAESEncrypt(plaintext: Array(input.utf8), key: sampleKey, iv: sampleIV)
      #expect(try ecpayAESDecrypt(ciphertext: cipher, key: sampleKey, iv: sampleIV) == input)
    }
    for key in ["16-byte-key-1234", "24-byte-key-111111111111", "32-byte-key-11111111111111111111"]
    {
      let keys = try EcpayKeys(key: key, iv: "B123456789012345")
      let json = #"{"MerchantID":"2000132","Amount":100,"Note":"中文 %&=+"}"#
      #expect(try keys.decryptData(keys.encryptData(json: json)) == json)
    }
  }

  @Test func encryptDataRefusesTextThatIsNotJSON() throws {
    let keys = try EcpayKeys(key: stageInvoiceKey, iv: stageInvoiceIV)
    #expect(throws: EcpayError.invalidJSON("malformed")) {
      try keys.encryptData(json: "MerchantID=2000132")
    }
    #expect(throws: EcpayError.invalidJSON("trailingContent")) {
      try keys.encryptData(json: "{} {}")
    }
  }

  // ecpay-rs tests/crypto.rs: test_encrypt_bad_key_length, test_encrypt_bad_iv_length, test_decrypt_bad_iv_length,
  // test_decrypt_invalid_base64, test_decrypt_bad_key_length, test_decrypt_error_order_is_base64_key_length_iv,
  // test_decrypt_non_block_multiple_length, test_decrypt_empty_ciphertext.
  @Test func decryptionReportsTheFirstFaultInAFixedOrder() throws {
    let short = Array("short".utf8)
    #expect(throws: EcpayError.aesKeySize(9)) {
      try ecpayAESEncrypt(plaintext: Array("data".utf8), key: Array("too-short".utf8), iv: sampleIV)
    }
    #expect(throws: EcpayError.invalidIVLength(got: 5, want: 16)) {
      try ecpayAESEncrypt(plaintext: Array("data".utf8), key: sampleKey, iv: short)
    }
    let good = try ecpayAESEncrypt(plaintext: Array("data".utf8), key: sampleKey, iv: sampleIV)
    let sevenBytes = Data(repeating: 0, count: 7).base64EncodedString()
    let oneBlock = Data(repeating: 0, count: 16).base64EncodedString()

    #expect(throws: EcpayError.invalidBase64("illegal character at byte 2")) {
      try ecpayAESDecrypt(ciphertext: "not!base64!!", key: short, iv: short)
    }
    #expect(throws: EcpayError.aesKeySize(5)) {
      try ecpayAESDecrypt(ciphertext: "", key: short, iv: sampleIV)
    }
    #expect(throws: EcpayError.aesKeySize(5)) {
      try ecpayAESDecrypt(ciphertext: oneBlock, key: short, iv: sampleIV)
    }
    #expect(throws: EcpayError.invalidCiphertextLength(7)) {
      try ecpayAESDecrypt(ciphertext: sevenBytes, key: sampleKey, iv: short)
    }
    #expect(throws: EcpayError.invalidCiphertextLength(0)) {
      try ecpayAESDecrypt(ciphertext: "", key: sampleKey, iv: sampleIV)
    }
    #expect(throws: EcpayError.invalidIVLength(got: 5, want: 16)) {
      try ecpayAESDecrypt(ciphertext: good, key: sampleKey, iv: short)
    }
  }

  // ecpay-rs tests/crypto.rs: test_raw_cbc_encrypt_round_trips_through_decrypt,
  // test_decrypt_invalid_padding_value, test_decrypt_invalid_padding_bytes, test_decrypt_non_utf8_plaintext.
  @Test func everyPaddingFaultIsTheSameErrorAndBytesThatAreNotUTF8AreRefused() throws {
    let valid = Array("hello world".utf8) + [5, 5, 5, 5, 5]
    #expect(
      try ecpayAESDecrypt(ciphertext: rawBlock(valid), key: sampleKey, iv: sampleIV)
        == "hello world")

    var over = [UInt8](repeating: 0, count: 16)
    over[15] = 0x20
    var inconsistent = [UInt8](repeating: 0, count: 16)
    inconsistent[13] = 1
    inconsistent[14] = 3
    inconsistent[15] = 3
    for block in [[UInt8](repeating: 0, count: 16), over, inconsistent] {
      let cipher = try rawBlock(block)
      #expect(throws: EcpayError.invalidPKCS7Padding) {
        try ecpayAESDecrypt(ciphertext: cipher, key: sampleKey, iv: sampleIV)
      }
    }

    let notUTF8 = try rawBlock([UInt8](repeating: 0xFF, count: 15) + [1])
    #expect(throws: EcpayError.invalidDecryptedUTF8) {
      try ecpayAESDecrypt(ciphertext: notUTF8, key: sampleKey, iv: sampleIV)
    }
    #expect(EcpayError.invalidDecryptedUTF8.description == "decrypted payload is not UTF-8")
  }

  // ecpay-rs tests/crypto.rs: test_decrypt_data_decrypt_error, test_decrypt_data_invalid_url_escaping,
  // test_decrypt_data_invalid_json.
  @Test func aPayloadThatDecryptsToSomethingElseThanJSONIsRefused() throws {
    let keys = try EcpayKeys(key: "A123456789012345", iv: "B123456789012345")
    #expect(throws: EcpayError.invalidBase64("illegal character at byte 2")) {
      try keys.decryptData("not!base64!!")
    }
    let brokenEscape = try ecpayAESEncrypt(
      plaintext: Array("%zz".utf8), key: sampleKey, iv: sampleIV)
    #expect(throws: EcpayError.invalidURLEscape("%zz")) {
      try keys.decryptData(brokenEscape)
    }
    #expect(EcpayError.invalidURLEscape("%zz").description == #"invalid URL escape "%zz""#)
    let notUTF8 = try ecpayAESEncrypt(plaintext: Array("%ff".utf8), key: sampleKey, iv: sampleIV)
    #expect(throws: EcpayError.invalidJSON("invalid UTF-8 in unescaped query")) {
      try keys.decryptData(notUTF8)
    }
    let notJSON = try ecpayAESEncrypt(
      plaintext: Array("not-json".utf8), key: sampleKey, iv: sampleIV)
    #expect(throws: EcpayError.invalidJSON("malformed")) {
      try keys.decryptData(notJSON)
    }
    let wrongKey = try ecpayAESEncrypt(
      plaintext: Array(#"{"RtnCode":1}"#.utf8), key: Array("0000000000000000".utf8), iv: sampleIV)
    #expect(throws: EcpayError.self) {
      try keys.decryptData(wrongKey)
    }
  }

  @Test func base64IsReadStrictly() throws {
    let good = try ecpayAESEncrypt(
      plaintext: Array(#"{"RtnCode":1}"#.utf8), key: sampleKey, iv: sampleIV)
    #expect(good.hasSuffix("=="))
    let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
    let beforePadding = good.index(good.endIndex, offsetBy: -3)
    let position = try #require(alphabet.firstIndex(of: good[beforePadding]))
    let trailingBit = String(good[..<beforePadding]) + String(alphabet[position ^ 1]) + "=="
    let split = good.index(good.startIndex, offsetBy: 10)
    #expect(throws: EcpayError.invalidBase64("non-zero trailing bits before ==")) {
      try decodeStrictStandardBase64(trailingBit)
    }
    #expect(throws: EcpayError.invalidBase64("line break in input")) {
      try decodeStrictStandardBase64(String(good[..<split]) + "\r\n" + String(good[split...]))
    }
    #expect(throws: EcpayError.invalidBase64("length 3 is not a multiple of 4")) {
      try decodeStrictStandardBase64("QUJ")
    }
    #expect(throws: EcpayError.invalidBase64("misplaced padding at byte 2")) {
      try decodeStrictStandardBase64("QQ==QUJD")
    }
    #expect(try decodeStrictStandardBase64("QUJD") == Array("ABC".utf8))
    #expect(try decodeStrictStandardBase64("QUI=") == Array("AB".utf8))
    #expect(try decodeStrictStandardBase64("QQ==") == Array("A".utf8))
    #expect(try decodeStrictStandardBase64("") == [])
  }
}

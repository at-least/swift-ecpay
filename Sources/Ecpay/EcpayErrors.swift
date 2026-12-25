/// A call of ECPay's by ECPay's own name of it, as an error says it.
public enum EcpayCall: String, Equatable, Sendable {
  /// `EcpayPaymentClient.queryTradeInfo`
  case queryTradeInfo = "QueryTradeInfo"
  /// `EcpayInvoiceClient.issueInvoice`
  case issue = "Issue"
  /// `EcpayInvoiceClient.voidInvoice`
  case invalid = "Invalid"
  /// `EcpayInvoiceClient.lookUpInvoice`
  case getIssue = "GetIssue"

  /// What to do once the call has failed and its error does not say what ECPay did.
  fileprivate var afterAnUnknownOutcome: String {
    switch self {
    case .issue:
      "ECPay may have issued the invoice: look it up with lookUpInvoice(.relateNumber(_:)) before you send again"
    case .invalid:
      "ECPay may have voided the invoice: look it up with lookUpInvoice, by .invoice(_:) or .relateNumber(_:), and see by the standing of the invoice it finds whether that is voided, before you send again"
    case .queryTradeInfo:
      "The call changes nothing at ECPay, and may be made again"
    case .getIssue:
      "The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid"
    }
  }
}

/// What is known of the request of a call that failed.
public enum EcpayRequestOutcome: Equatable, Sendable {
  /// ECPay got nothing: the call failed before a request went out.
  case notSent
  /// ECPay got the request and did not do what it asks. `issueInvoice` with a `RelateNumber` that ECPay took before is
  /// refused too, and the invoice that took it may stand: look it up with `lookUpInvoice(.relateNumber(_:))` before you
  /// tell a buyer that there is none. A `lookUpInvoice` that is refused does not say that there is no invoice either,
  /// whatever ECPay's message: only `.noInvoice` does, which `lookUpInvoice` returns and never throws.
  case refused
  /// ECPay may have done what the request asks: no answer came, or one that cannot be read whole or is about something else,
  /// or one with status 500 or another that is not 2xx, or one with a `TransCode` that is not known to be a refusal. After
  /// `issueInvoice` and `voidInvoice` the invoice may be issued or voided: look it up before you send the same again.
  /// `queryTradeInfo` and `lookUpInvoice` change nothing at ECPay, and can be made again. A look-up that failed does not say
  /// that there is no invoice: issue and void nothing by what it leaves unsaid.
  case unknown
}

/// What could be read of the invoice of a call in an answer that cannot be read whole, as one value that a program can hand
/// on. The number and the date are ECPay's texts as they came, and never empty.
public struct EcpayPartlyReadInvoice: Equatable, Sendable {
  public var invoiceNo: String
  /// When the invoice was issued. After `issueInvoice` it is the answer's `InvoiceDate`, `yyyy-MM-dd HH:mm:ss` or
  /// `yyyy/MM/dd HH:mm:ss` by ECPay's document, and after `lookUpInvoice` its `IIS_Create_Date`, `yyyy-MM-dd HH:mm:ss`. It is
  /// nil where the answer has none, or an empty one, or one that is no string.
  public var invoiceDate: String?
  /// What the answer to a look-up says of whether the invoice stands. Nil says only that the answer did not say it, and never
  /// that there is no invoice: one of its two statuses is missing or is none that ECPay's document names. A program then does
  /// not rely on the invoice: it looks it up again, and where that fails the same way, somebody looks in ECPay's merchant
  /// console. After `issueInvoice` it is always nil, as that answer has no status.
  public var standing: EcpayInvoiceStanding?

  public init(invoiceNo: String, invoiceDate: String?, standing: EcpayInvoiceStanding?) {
    self.invoiceNo = invoiceNo
    self.invoiceDate = invoiceDate
    self.standing = standing
  }

  /// The invoice as `voidInvoice` and a look-up by number take it. Nil where the answer gave no `invoiceDate`, or one that
  /// does not begin with a day.
  public var numberAndDay: EcpayInvoiceNumberAndDay? {
    invoiceDate.flatMap { EcpayInvoiceNumberAndDay(number: invoiceNo, issuedAt: $0) }
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.invoiceNo, b.invoiceNo) && sameDate(a.invoiceDate, b.invoiceDate)
      && a.standing == b.standing
  }
}

private func sameDate(_ a: String?, _ b: String?) -> Bool {
  (a == nil) == (b == nil) && sameBytes(a ?? "", b ?? "")
}

/// The invoice that an answer which cannot be read whole tells of, by whether that is known to be the invoice of the call.
public enum EcpayInvoiceNamedInReply: Equatable, Sendable {
  /// The number is ECPay's word on the invoice of the call: the `RtnCode` was read as 1 and, for a look-up, the
  /// `RelateNumber` or the number that the call named the invoice by was read too, and is the same, letter case aside. What
  /// could not be read is another member, wherever it stands in the answer.
  ///
  /// Of `issueInvoice` it is the invoice that ECPay says it issued. Its answer names no `RelateNumber`, so that the
  /// `RtnCode` of 1 and the number are all there is to know it by.
  ///
  /// Of `lookUpInvoice` it is the invoice that was found, which may be voided (作廢) or cancelled (註銷), as its `standing`
  /// says.
  ///
  /// `voidInvoice` never throws it.
  case theOneTheCallWasAbout(EcpayPartlyReadInvoice)
  /// ECPay says by its `RtnCode` of 1 that it found the invoice of the look-up, or issued the one it was asked to, and no
  /// number of it can be read. So there is an invoice, whether it stands or not: issue no other by what this leaves unsaid. A
  /// look-up by `RelateNumber` has read that too, and it is the same, letter case aside; one by number has nothing but the
  /// `RtnCode` to know the invoice by.
  ///
  /// Of `issueInvoice` it is an answer whose `InvoiceNo` is missing, null, empty or no string: the `reason` of the error says
  /// which. ECPay has then issued the invoice of the `RelateNumber` that the call gave.
  ///
  /// `invoiceDate` and `standing` are those of `EcpayPartlyReadInvoice`, each nil where the answer did not give it. Without
  /// its number the invoice can be neither given to a buyer nor voided: look it up again, and where that fails the same way,
  /// somebody looks in ECPay's merchant console.
  ///
  /// `voidInvoice` never throws it.
  case theOneTheCallWasAboutWithNoNumber(invoiceDate: String?, standing: EcpayInvoiceStanding?)
  /// It is not known that the number is of the invoice of the call: the `RtnCode` could not be read, or what the look-up
  /// named the invoice by could not be read. Take no number from it.
  ///
  /// This is so too where the number is the very one that the call gave: without a `RtnCode` that was read as 1, the answer
  /// does not say that anything was done or found.
  case notKnownToBeTheOneTheCallWasAbout(invoiceNo: String)

  public static func == (a: Self, b: Self) -> Bool {
    switch (a, b) {
    case (.theOneTheCallWasAbout(let a), .theOneTheCallWasAbout(let b)): a == b
    case (
      .theOneTheCallWasAboutWithNoNumber(let dateA, let standingA),
      .theOneTheCallWasAboutWithNoNumber(let dateB, let standingB)
    ):
      sameDate(dateA, dateB) && standingA == standingB
    case (.notKnownToBeTheOneTheCallWasAbout(let a), .notKnownToBeTheOneTheCallWasAbout(let b)):
      sameBytes(a, b)
    case (.theOneTheCallWasAbout, _), (.theOneTheCallWasAboutWithNoNumber, _),
      (.notKnownToBeTheOneTheCallWasAbout, _):
      false
    }
  }
}

/// The body of an answer whose HTTP status is not 2xx.
public enum EcpayAnswerBody: Equatable, Sendable {
  /// The whole of it, empty where the answer has none.
  case text(String)
  /// It broke off, or is longer than this package reads: `reason` says which.
  case unread(reason: String)

  public static func == (a: Self, b: Self) -> Bool {
    switch (a, b) {
    case (.text(let a), .text(let b)), (.unread(reason: let a), .unread(reason: let b)):
      sameBytes(a, b)
    case (.text, _), (.unread, _): false
    }
  }
}

/// How invoice `Data` could not be read, of which its text, `dump` and a mirror say nothing: they are the same whichever
/// step failed, so that a program that hands an error to whoever sent the `Data` tells them nothing by it. The time that
/// the reading took may still tell them: `EcpayInvoiceKeys.decryptData` says what an endpoint does about that.
///
/// `EcpayInvoiceKeys.decryptData` throws it, and a call whose answer has such `Data` has it in `EcpayError.dataUnreadable`.
public struct EcpayUnreadableData: Error, Equatable, Sendable, CustomStringConvertible,
  CustomReflectable
{
  /// The step of the reading that failed, the first of these in the order they stand.
  public enum Step: String, Equatable, Sendable {
    /// It is no standard base64 (RFC 4648) with its padding, or has a line break in it.
    case base64
    /// It is not one or more whole blocks of 16 bytes.
    case length
    /// The encryption library failed on it.
    case cipher
    /// What it decrypts to does not end as PKCS7 pads it: the first sign of keys that are not the ones it was made with.
    case padding
    case utf8
    /// What it decrypts to is no URL-encoded text.
    case urlEscape
    case json
  }

  /// Which step failed, for this server's own log, and never sent to anybody, in no other words either and not by another
  /// status: who is told that the padding was wrong, and not something else, can decrypt a ciphertext by sending changes
  /// of it.
  public let stepForServerLog: Step

  public var description: String {
    "ecpay: the Data cannot be read with the invoice keys: it has to be what ECPay encrypts for the merchant of these keys"
  }
  public var customMirror: Mirror { Mirror(self, children: []) }
}

/// What a program gave cannot be used: keys, a client's merchant, platform or base URL, a form to sign, a text to encrypt.
/// It is never a call's: that throws an `EcpayError`.
///
/// Its `description` says what is wrong and how to mend it, for a person who reads it, and is all that there is to it. It
/// never holds a key, and quotes a text that was given as `EcpayError` does.
public struct EcpayInputError: Error, Equatable, Sendable, CustomStringConvertible {
  /// What is wrong and how to mend it.
  let fault: String

  init(_ fault: String) { self.fault = fault }

  public var description: String { "ecpay: \(fault)" }

  public static func == (a: Self, b: Self) -> Bool { sameBytes(a.fault, b.fault) }
}

/// Why `EcpayPaymentClient.verifiedCallback(_:)` refuses a callback. Whichever it is, record nothing by the callback, and
/// tell its sender nothing of which it was. A program tells one from another by its case, never by its text, which is for a
/// person and changes; the text quotes a field's name as `EcpayError` does an answer.
public enum EcpayCallbackError: Error, Equatable, Sendable, CustomStringConvertible {
  /// Two fields have the name `name`, which may be `CheckMacValue` too: ECPay gives each name once.
  case repeatsField(name: String)
  /// The `CheckMacValue` is missing, or is not the one of the fields under the payment keys of `merchantID`: ECPay did not
  /// send the callback, or the keys are not that merchant's.
  case notSigned(merchantID: String, hasCheckMacValue: Bool)
  /// The `CheckMacValue` is right, and right for other fields too: the text of the field `name`, for `reason`, may be another
  /// field's. `verifiedCallback` says how. `reason` holds nothing of the field's value.
  case fieldAmbiguous(name: String, reason: String)

  public static func == (a: Self, b: Self) -> Bool {
    switch (a, b) {
    case (.repeatsField(let a), .repeatsField(let b)): sameBytes(a, b)
    case (
      .notSigned(let merchantA, let hasCheckMacValueA),
      .notSigned(let merchantB, let hasCheckMacValueB)
    ):
      sameBytes(merchantA, merchantB) && hasCheckMacValueA == hasCheckMacValueB
    case (.fieldAmbiguous(let nameA, let reasonA), .fieldAmbiguous(let nameB, let reasonB)):
      sameBytes(nameA, nameB) && sameBytes(reasonA, reasonB)
    case (.repeatsField, _), (.notSigned, _), (.fieldAmbiguous, _): false
    }
  }

  public var description: String {
    switch self {
    case .repeatsField(let name):
      "ecpay callback: the field \(bodyExcerpt(name)) comes more than once, and ECPay gives each name once: take it as forged and record nothing"
    case .notSigned(let merchantID, let hasCheckMacValue):
      "ecpay callback: \(hasCheckMacValue ? "the CheckMacValue is not the one of its fields under the payment keys" : "there is no CheckMacValue"): record nothing; it is forged, or, if ECPay sent it, check that the payment HashKey and HashIV are those of merchant \(merchantID)"
    case .fieldAmbiguous(let name, let reason):
      "ecpay callback: the CheckMacValue is right for these fields and for others, by the field \(bodyExcerpt(name)): \(reason). ECPay signs the fields joined with & and = and escapes neither, so that they may have been cut anew: record nothing, ask ECPay about the trade with queryTradeInfo, and sign checkout forms with EcpayPaymentClient.checkMacValue(_:), which lets no CustomField have such a text"
    }
  }
}

/// What a call to ECPay throws: `queryTradeInfo`, `issueInvoice`, `voidInvoice` and `lookUpInvoice`. A program tells one
/// error from another by its case, never by its text, which is for a person and changes. A case keeps the whole text ECPay
/// answered with; `description` quotes it, escapes what is not printable in it and cuts it at the length README.md says, so a
/// hostile answer can neither forge a log line nor flood a log.
public enum EcpayError: Error, Equatable, Sendable, CustomStringConvertible {
  /// What the program gave to the call cannot be used, and nothing was sent.
  case validation(call: EcpayCall, String)
  /// ECPay refused what an invoice call asks: `issueInvoice` or `voidInvoice` with a `RtnCode` other than 1, or
  /// `lookUpInvoice` with one that is neither 1, an invoice, nor 2, none. After `lookUpInvoice` it does not say that there
  /// is no invoice, whatever `message` says: issue and void nothing by it, and look to what the code and the message name.
  case api(call: EcpayCall, code: Int64, message: String)
  /// The answer has a status that is not 2xx, a redirect's too, whether its body could be read or not. Where the body says
  /// that ECPay refused an invoice request, as with status 500 and a `TransCode` of 104 or 110, the error is `.transCode`.
  case httpStatus(call: EcpayCall, status: Int, body: EcpayAnswerBody)
  case responseTooLarge(call: EcpayCall, declaredLength: Int64?)
  /// ECPay answered an invoice request with a `TransCode` other than 1. With 104 and 110 it refused the request and did
  /// nothing, whatever HTTP status it said that with: 104 is a `Timestamp` more than ten minutes off, and 110 is `Data`
  /// that ECPay does not take. Of 110, `message` tells which of two it is: where it names a member of the `Data`, as in
  /// "The parameter [Data] decrypt fail. InvoiceDate 格式錯誤", ECPay read the `Data` and does not take what that member
  /// has; where it names none, ECPay could not decrypt the `Data`, and the keys are not those of the `MerchantID`. Of any
  /// other `code` it is not known whether ECPay did what was asked, and `requestOutcome` is `.unknown`.
  case transCode(call: EcpayCall, code: Int64, message: String)
  case notAnEnvelope(call: EcpayCall, body: String)
  /// The `Data` of an invoice reply is not what ECPay's document says: `reason` names the member, and not its
  /// value, which may be a buyer's. It is thrown too for a reply by which ECPay issued or found an invoice and that does not
  /// give its number, and for one to a look-up that does not say whether the invoice stands: of `IIS_Issue_Status` and
  /// `IIS_Invalid_Status` alone `reason` says the value, where it is a string or a number of at most three characters, all
  /// printable ASCII.
  ///
  /// `invoice` is the invoice that the reply tells of, and says whether it is known to be the one the call was about, and then
  /// also its date and whether it stands, each where the reply gave it. An invoice that ECPay says it found or issued is
  /// never left out: where its number cannot be read, `invoice` is `.theOneTheCallWasAboutWithNoNumber`. It is nil where the
  /// reply names no number and was not read as far as that: its `RtnCode`, or the `RelateNumber` of a look-up by that, cannot
  /// be read, or it is one to `voidInvoice`. Nil does not say that there is no invoice.
  ///
  /// ECPay may have done what the call asked. After `issueInvoice` and `voidInvoice`, look the invoice up with
  /// `lookUpInvoice` before you send anything again. `lookUpInvoice` changes nothing and may be made again, and its error
  /// does not say that there is no invoice: issue and void nothing by what it leaves unsaid.
  case unexpectedReply(call: EcpayCall, reason: String, invoice: EcpayInvoiceNamedInReply?)
  /// A QueryTradeInfo reply whose `CheckMacValue` is not the one of its fields under the payment keys of `merchantID`.
  case replyNotSigned(merchantID: String)
  /// An answer to QueryTradeInfo with no `CheckMacValue`, which each signed reply of QueryTradeInfo has, with wrong keys too.
  /// Who wrote it is not known: it may be a page of a proxy's or a guest network's, of a server that the base URL should not
  /// name, or of ECPay's own, as during maintenance. `body` is what the answer has, empty where there was nothing.
  case notATradeInfoReply(body: String)
  /// A QueryTradeInfo reply ECPay signed, about another trade than the one asked for: `answered`, nil where it names none.
  case replyForAnotherTrade(asked: String, answered: String?)
  /// A reply to `lookUpInvoice` or `voidInvoice` about another invoice than the one asked for: `member` (`RelateNumber` or
  /// `InvoiceNo`) is what the call named it by, and `answered` the reply's own, nil where that of a look-up by
  /// `RelateNumber` has none. A look-up by number whose reply gives no number is `.unexpectedReply`.
  case replyForAnotherInvoice(call: EcpayCall, member: String, asked: String, answered: String?)
  /// The `Data` of the answer to an invoice call is not what ECPay encrypts under the invoice keys. The text is the same
  /// whatever is wrong and holds nothing of the `Data`.
  case dataUnreadable(call: EcpayCall, EcpayUnreadableData)
  /// The encryption library failed on the request of an invoice call, which is right, and nothing was sent.
  case cryptoFailure(call: EcpayCall, String)
  case bodyReadFailed(call: EcpayCall, String)
  /// Not one byte of the request went out: the proxy of the environment cannot be used, or no connection was made.
  case notSent(call: EcpayCall, String)
  /// The request may have gone out, and no answer came: the connection broke, or the time for a request passed. A
  /// connection refused where the base URL's host is an address in numbers, as `http://127.0.0.1:8080`, is this too: the
  /// system may give the same error for a connection that broke. One refused by a host with a name, or by the proxy, is
  /// `.notSent`.
  case noAnswer(call: EcpayCall, String)
  /// The task that made the call was cancelled, which is no failure of ECPay's. `requestHandedOver` is false where that was
  /// before the request was given to the HTTP client; where it is true the request may have gone out.
  case cancelled(call: EcpayCall, requestHandedOver: Bool)

  /// The call that threw the error.
  public var call: EcpayCall { parts.call }

  /// What is known of the request once a call has failed. Each case of `EcpayRequestOutcome` says what it asks for before the
  /// call is made again.
  public var requestOutcome: EcpayRequestOutcome {
    switch self {
    case .validation, .notSent, .cancelled(_, requestHandedOver: false), .cryptoFailure: .notSent
    case .api: .refused
    case .transCode(_, let code, _):
      transCodesOfARefusal.contains(code) ? .refused : .unknown
    case .httpStatus, .responseTooLarge, .notAnEnvelope, .unexpectedReply, .replyNotSigned,
      .notATradeInfoReply, .replyForAnotherTrade, .replyForAnotherInvoice, .bodyReadFailed,
      .noAnswer, .cancelled(_, requestHandedOver: true), .dataUnreadable:
      .unknown
    }
  }

  public static func == (a: Self, b: Self) -> Bool {
    if case .unexpectedReply(let callA, let reasonA, let invoiceA) = a,
      case .unexpectedReply(let callB, let reasonB, let invoiceB) = b
    {
      return callA == callB && sameBytes(reasonA, reasonB) && invoiceA == invoiceB
    }
    let (a, b) = (a.parts, b.parts)
    return a.call == b.call && a.numbers == b.numbers && sameBytes(a.texts, b.texts)
  }

  /// All that tells one error from another: its call, its numbers, and its texts, of which the first is the name of its
  /// case. The invoice of an `unexpectedReply` is left out, as `==` compares it by its own.
  private var parts: (call: EcpayCall, numbers: [Int64?], texts: [String]) {
    switch self {
    case .validation(let call, let message): (call, [], ["validation", message])
    case .api(let call, let code, let message): (call, [code], ["api", message])
    case .httpStatus(let call, let status, .text(let body)):
      (call, [Int64(status)], ["httpStatus", "text", body])
    case .httpStatus(let call, let status, .unread(let reason)):
      (call, [Int64(status)], ["httpStatus", "unread", reason])
    case .responseTooLarge(let call, let declared): (call, [declared], ["responseTooLarge"])
    case .transCode(let call, let code, let message): (call, [code], ["transCode", message])
    case .notAnEnvelope(let call, let body): (call, [], ["notAnEnvelope", body])
    case .unexpectedReply(let call, let reason, _): (call, [], ["unexpectedReply", reason])
    case .replyNotSigned(let merchantID): (.queryTradeInfo, [], ["replyNotSigned", merchantID])
    case .notATradeInfoReply(let body): (.queryTradeInfo, [], ["notATradeInfoReply", body])
    case .replyForAnotherTrade(let asked, let answered):
      (.queryTradeInfo, [answered == nil ? 0 : 1], ["replyForAnotherTrade", asked, answered ?? ""])
    case .replyForAnotherInvoice(let call, let member, let asked, let answered):
      (
        call, [answered == nil ? 0 : 1],
        ["replyForAnotherInvoice", member, asked, answered ?? ""]
      )
    case .dataUnreadable(let call, let data):
      (call, [], ["dataUnreadable", data.stepForServerLog.rawValue])
    case .cryptoFailure(let call, let reason): (call, [], ["cryptoFailure", reason])
    case .bodyReadFailed(let call, let reason): (call, [], ["bodyReadFailed", reason])
    case .notSent(let call, let reason): (call, [], ["notSent", reason])
    case .noAnswer(let call, let reason): (call, [], ["noAnswer", reason])
    case .cancelled(let call, let requestHandedOver):
      (call, [requestHandedOver ? 1 : 0], ["cancelled"])
    }
  }

  public var description: String {
    guard requestOutcome == .unknown else { return statement }
    return "\(statement). \(call.afterAnUnknownOutcome)"
  }

  private var statement: String {
    switch self {
    case .validation(let call, let message):
      "ecpay \(call.rawValue): \(message)"
    case .api(let call, let code, let message):
      "ecpay \(call.rawValue): ECPay refused it with RtnCode \(code) and says \(bodyExcerpt(message)): look to what that names\(call == .getIssue ? ". This error does not say that there is no invoice: only the .noInvoice that lookUpInvoice returns does" : "")"
    case .httpStatus(let call, let status, .text(let body)):
      "ecpay \(call.rawValue): the answer has HTTP status \(status), where 200 was wanted, and the body \(bodyExcerpt(body)): look to what that names"
    case .httpStatus(let call, let status, .unread(let reason)):
      "ecpay \(call.rawValue): the answer has HTTP status \(status), where 200 was wanted, and its body could not be read: \(reason)"
    case .responseTooLarge(let call, let declared):
      "ecpay \(call.rawValue): the answer is \(overTheLimit(declared)), and no answer of ECPay's is: look to what answers at the base URL and to the proxy"
    case .transCode(let call, let code, let message)
    where !transCodesOfARefusal.contains(code):
      "ecpay \(call.rawValue): ECPay answered with TransCode \(code), where 1 was wanted, and says \(bodyExcerpt(message)): look to what that names"
    case .transCode(let call, let code, let message):
      "ecpay \(call.rawValue): ECPay refused the request with TransCode \(code) and says \(bodyExcerpt(message)): \(code == 104 ? "its Timestamp is more than ten minutes off, so set this machine's clock right and give the call the present time as now" : "where that names a member of the Data beside Data itself, as InvoiceDate, mend what the call was given for it; where it names none, ECPay could not decrypt the Data, so check that the invoice HashKey and HashIV are those of the MerchantID")"
    case .notAnEnvelope(let call, let body):
      "ecpay \(call.rawValue): the answer is no envelope of ECPay's, which is a JSON object with a TransCode, but \(bodyExcerpt(body)): look to what answers at the base URL and to the proxy"
    case .unexpectedReply(let call, let reason, let invoice):
      "ecpay \(call.rawValue): in the Data of ECPay's answer\(invoice.map { ", which \(textOfNamedInvoice($0, in: call))," } ?? "") \(reason): ECPay's document says otherwise, so tell https://github.com/at-least/swift-ecpay"
    case .replyNotSigned(let merchantID):
      "ecpay QueryTradeInfo: the CheckMacValue of ECPay's reply is not the one of its fields under the payment keys: check that the payment HashKey and HashIV are those of merchant \(merchantID). Where they are, the checkout form of the trade may have had an & in a CustomField, as an earlier version of this package signed, and ECPay's answer about such a trade can never be read: look the trade up in ECPay's merchant console"
    case .notATradeInfoReply(let body):
      "ecpay QueryTradeInfo: the answer is no signed reply of QueryTradeInfo, which has a CheckMacValue, but \(bodyExcerpt(body)). It may be a page of the proxy's, of a server that the base URL should not name, or of ECPay's own, as during maintenance: look to what it says, and where that is not ECPay's, to the base URL and to the proxy"
    case .replyForAnotherTrade(let asked, let answered):
      "ecpay QueryTradeInfo: ECPay's signed reply \(answered.map { "is about MerchantTradeNo \(bodyExcerpt($0))" } ?? "names no MerchantTradeNo"), and \(bodyExcerpt(asked)) was asked about: take nothing from it"
    case .replyForAnotherInvoice(let call, let member, let asked, let answered):
      "ecpay \(call.rawValue): ECPay's reply \(answered.map { "is about the invoice of \(member) \(bodyExcerpt($0))" } ?? "names no \(member)"), and \(bodyExcerpt(asked)) was asked about: take nothing from it"
    case .dataUnreadable(let call, _):
      "ecpay \(call.rawValue): the Data of ECPay's answer cannot be read with the invoice keys: check that the invoice HashKey and HashIV are the merchant's own"
    case .cryptoFailure(let call, let reason):
      "ecpay \(call.rawValue): \(EncryptionFailure(reason: reason).fault)"
    case .bodyReadFailed(let call, let reason):
      "ecpay \(call.rawValue): the answer broke off: \(reason)"
    case .notSent(let call, let reason):
      "ecpay \(call.rawValue): \(reason): mend that and send it again"
    case .noAnswer(let call, let reason):
      "ecpay \(call.rawValue): \(reason)"
    case .cancelled(let call, let requestHandedOver):
      "ecpay \(call.rawValue): the call was cancelled \(requestHandedOver ? "while its request was under way" : "before its request was sent")"
    }
  }
}

/// What the answer to `call` says of `invoice` as the text of an error writes it, after "which": its number, whether it is
/// known to be the one the call was about and, where the answer gave them, its date and whether it stands.
private func textOfNamedInvoice(_ invoice: EcpayInvoiceNamedInReply, in call: EcpayCall) -> String {
  func text(date: String?) -> String { date.map { " of \(bodyExcerpt($0))" } ?? "" }
  func text(standing: EcpayInvoiceStanding?) -> String {
    standing.map { ", and says that it \(textOfStanding($0))" } ?? ""
  }
  return switch invoice {
  case .theOneTheCallWasAbout(let read):
    "names invoice \(bodyExcerpt(read.invoiceNo))\(text(date: read.invoiceDate)), the one the call was about\(text(standing: read.standing))"
  case .theOneTheCallWasAboutWithNoNumber(let invoiceDate, let standing):
    "says that ECPay \(call == .getIssue ? "found the invoice\(text(date: invoiceDate)) that the call asked about" : "issued the invoice\(text(date: invoiceDate))") and does not give its number\(text(standing: standing))"
  case .notKnownToBeTheOneTheCallWasAbout(let invoiceNo):
    "names invoice \(bodyExcerpt(invoiceNo)), not known to be the one the call was about"
  }
}

/// `standing` as the text of an error writes it, after "it".
private func textOfStanding(_ standing: EcpayInvoiceStanding) -> String {
  switch standing {
  case .stands: "stands"
  case .voided: "was voided (作廢)"
  case .cancelled: "was cancelled (註銷)"
  case .cancelledAndVoided: "was cancelled (註銷) and voided (作廢)"
  }
}

/// What is wrong with an answer of `declared` bytes, nil where it did not say how many.
func overTheLimit(_ declared: Int64?) -> String {
  "\(declared.map { "\($0) bytes long, " } ?? "")over the \(ecpayBodyLimit >> 20) MiB this package reads"
}

let ecpayBodyExcerptChars = 512

/// `body`, a text of ECPay's or of somebody else's, as every error writes one: in quotes, what is not printable escaped,
/// and cut at `ecpayBodyExcerptChars`.
func bodyExcerpt(_ body: String) -> String {
  var count = 0
  var index = body.unicodeScalars.startIndex
  while index < body.unicodeScalars.endIndex {
    if count == ecpayBodyExcerptChars {
      let prefix = String(body.unicodeScalars[..<index])
      return "\(quotedAndEscaped(prefix))… (\(body.utf8.count) bytes total)"
    }
    count += 1
    index = body.unicodeScalars.index(after: index)
  }
  return quotedAndEscaped(body)
}

func backslashEscape(_ scalar: Unicode.Scalar) -> String {
  switch scalar.value {
  case 0x09: return #"\t"#
  case 0x0D: return #"\r"#
  case 0x0A: return #"\n"#
  case 0x00: return #"\0"#
  case 0x5C: return #"\\"#
  case 0x22: return #"\""#
  default:
    return #"\u{"# + String(scalar.value, radix: 16, uppercase: false) + "}"
  }
}

func quotedAndEscaped(_ text: String) -> String {
  var out = "\""
  for scalar in text.unicodeScalars {
    switch scalar.value {
    case 0x09, 0x0D, 0x0A, 0x00, 0x5C, 0x22:
      out.append(backslashEscape(scalar))
    default:
      if !isPrintable(scalar) {
        out.append(backslashEscape(scalar))
      } else {
        out.unicodeScalars.append(scalar)
      }
    }
  }
  out.append("\"")
  return out
}

private func isPrintable(_ scalar: Unicode.Scalar) -> Bool {
  if scalar.value == 0x20 { return true }
  switch scalar.properties.generalCategory {
  case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
    .spacingMark,
    .decimalNumber, .letterNumber, .otherNumber,
    .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
    .initialPunctuation, .finalPunctuation, .otherPunctuation,
    .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
    return true
  case .nonspacingMark, .enclosingMark,
    .spaceSeparator, .lineSeparator, .paragraphSeparator,
    .control, .format, .surrogate, .privateUse, .unassigned:
    return false
  @unknown default:
    return false
  }
}

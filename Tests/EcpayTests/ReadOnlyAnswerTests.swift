// No @testable: these tests see of the package what a program that uses it sees.
import Ecpay
import Testing

/// The members of an answer as a program names them. Which `name` the compiler takes for a member says whether the program may
/// write it: a key path to one that it may only read is no `WritableKeyPath`.
private struct AnswerMembers<Answer> {
  private let stored: Int
  private var named = 0
  private var writable: [String] = []

  init(of answer: Answer) {
    stored = Mirror(reflecting: answer).children.count
  }

  mutating func name(_ member: KeyPath<Answer, some Any>) {
    named += 1
  }

  mutating func name(_ member: WritableKeyPath<Answer, some Any>) {
    named += 1
    writable.append("\(member) can be written by a program: declare it public internal(set) var")
  }

  var faults: [String] {
    named == stored
      ? writable
      : writable + [
        "\(Answer.self) stores \(stored) members and this test names \(named): name each"
      ]
  }
}

@Suite struct ReadOnlyAnswerTests {
  @Test func aProgramReadsWhatECPayAnsweredAndWritesNoneOfIt() {
    var issued = AnswerMembers(of: blankIssueOutput())
    issued.name(\.rtnMsg)
    issued.name(\.invoiceNo)
    issued.name(\.invoiceDate)
    issued.name(\.randomNumber)
    #expect(issued.faults == [])

    var voided = AnswerMembers(of: blankVoidOutput())
    voided.name(\.rtnMsg)
    voided.name(\.invoiceNo)
    #expect(voided.faults == [])

    var partlyRead = AnswerMembers(
      of:
        EcpayPartlyReadInvoice(invoiceNo: "", invoiceDate: nil, standing: nil))
    partlyRead.name(\.invoiceNo)
    partlyRead.name(\.invoiceDate)
    partlyRead.name(\.standing)
    #expect(partlyRead.faults == [])

    var found = AnswerMembers(of: blankFoundInvoice())
    found.name(\.standing)
    found.name(\.rtnMsg)
    found.name(\.iisMerID)
    found.name(\.channelPartner)
    found.name(\.iisNumber)
    found.name(\.iisRelateNumber)
    found.name(\.iisCustomerID)
    found.name(\.iisIdentifier)
    found.name(\.iisCustomerName)
    found.name(\.iisCustomerAddr)
    found.name(\.iisCustomerPhone)
    found.name(\.iisCustomerEmail)
    found.name(\.iisClearanceMark)
    found.name(\.iisType)
    found.name(\.iisCategory)
    found.name(\.iisTaxType)
    found.name(\.zeroTaxRateReason)
    found.name(\.specialTaxType)
    found.name(\.iisTaxRate)
    found.name(\.iisTaxAmount)
    found.name(\.iisSalesAmount)
    found.name(\.iisCheckNumber)
    found.name(\.iisCarrierType)
    found.name(\.iisCarrierNum)
    found.name(\.iisLoveCode)
    found.name(\.iisIP)
    found.name(\.iisCreateDate)
    found.name(\.iisIssueStatus)
    found.name(\.iisInvalidStatus)
    found.name(\.iisUploadStatus)
    found.name(\.iisUploadDate)
    found.name(\.iisTurnkeyStatus)
    found.name(\.iisRemainAllowanceAmt)
    found.name(\.iisPrintFlag)
    found.name(\.iisAwardFlag)
    found.name(\.iisAwardType)
    found.name(\.items)
    found.name(\.iisRandomNumber)
    found.name(\.invoiceRemark)
    found.name(\.posBarCode)
    found.name(\.qrCodeLeft)
    found.name(\.qrCodeRight)
    #expect(found.faults == [])
  }
}

@testable import Ecpay

// Values of the types whose initializers give nothing a default, every text of them empty and every number 0, for a test
// that says only what it is about: `change` sets that. An input of `Issue` alone has a RelateNumber, as none is sent
// without.

func blankItem(_ change: (inout EcpayInvoiceItem) -> Void = { _ in }) -> EcpayInvoiceItem {
  var item = EcpayInvoiceItem(
    itemSeq: 0, itemName: "", itemCount: 0, itemWord: "", itemPrice: 0, itemAmount: 0)
  change(&item)
  return item
}

func blankRecipientMembers() -> EcpayRecipientMembers {
  EcpayRecipientMembers(
    print: EcpayPrintMark(rawValue: ""), donation: EcpayDonation(rawValue: ""))
}

func blankTaxMembers(taxAmount: Int64? = nil) -> EcpayTaxMembers {
  EcpayTaxMembers(
    taxType: EcpayTaxType(rawValue: ""), invType: EcpayInvType(rawValue: ""), taxAmount: taxAmount)
}

func blankIssueInput(
  _ change: (inout EcpayIssueInvoiceInput) -> Void = { _ in }
) -> EcpayIssueInvoiceInput {
  var input = EcpayIssueInvoiceInput(
    relateNumber: "o1", recipient: .other(blankRecipientMembers()),
    tax: .other(blankTaxMembers()), salesAmount: 0, items: [])
  change(&input)
  return input
}

func blankIssueOutput(
  _ change: (inout EcpayIssueInvoiceOutput) -> Void = { _ in }
) -> EcpayIssueInvoiceOutput {
  var output = EcpayIssueInvoiceOutput(
    rtnMsg: "", invoiceNo: "", invoiceDate: "", randomNumber: "")
  change(&output)
  return output
}

func blankVoidOutput(
  _ change: (inout EcpayVoidInvoiceOutput) -> Void = { _ in }
) -> EcpayVoidInvoiceOutput {
  var output = EcpayVoidInvoiceOutput(rtnMsg: "", invoiceNo: "")
  change(&output)
  return output
}

func blankFoundInvoice(
  _ change: (inout EcpayFoundInvoice) -> Void = { _ in }
) -> EcpayFoundInvoice {
  var output = EcpayFoundInvoice(
    standing: .stands, rtnMsg: "", iisMerID: nil, channelPartner: "", iisNumber: "",
    iisRelateNumber: "",
    iisCustomerID: "", iisIdentifier: "", iisCustomerName: "", iisCustomerAddr: "",
    iisCustomerPhone: "", iisCustomerEmail: "", iisClearanceMark: "", iisType: "",
    iisCategory: nil, iisTaxType: "", zeroTaxRateReason: "", specialTaxType: nil, iisTaxRate: nil,
    iisTaxAmount: nil, iisSalesAmount: nil, iisCheckNumber: "", iisCarrierType: "",
    iisCarrierNum: "", iisLoveCode: "", iisIP: "", iisCreateDate: "", iisIssueStatus: nil,
    iisInvalidStatus: nil, iisUploadStatus: nil, iisUploadDate: "", iisTurnkeyStatus: "",
    iisRemainAllowanceAmt: nil, iisPrintFlag: "", iisAwardFlag: nil, iisAwardType: nil, items: nil,
    iisRandomNumber: "", invoiceRemark: "", posBarCode: "", qrCodeLeft: "", qrCodeRight: "")
  change(&output)
  return output
}

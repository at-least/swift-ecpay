@testable import Ecpay

// Values of the types whose initializers give nothing a default, every text of them empty and every number 0, for a test
// that says only what it is about: `change` sets that.

func blankItem(_ change: (inout EcpayInvoiceItem) -> Void = { _ in }) -> EcpayInvoiceItem {
  var item = EcpayInvoiceItem(
    itemSeq: 0, itemName: "", itemCount: 0, itemWord: "", itemPrice: 0, itemAmount: 0)
  change(&item)
  return item
}

func blankIssueInput(
  _ change: (inout EcpayIssueInvoiceInput) -> Void = { _ in }
) -> EcpayIssueInvoiceInput {
  var input = EcpayIssueInvoiceInput(
    relateNumber: "", print: EcpayPrintMark(rawValue: ""), donation: EcpayDonation(rawValue: ""),
    taxType: EcpayTaxType(rawValue: ""), salesAmount: 0, items: [],
    invType: EcpayInvType(rawValue: ""))
  change(&input)
  return input
}

func blankVoidInput(
  _ change: (inout EcpayVoidInvoiceInput) -> Void = { _ in }
) -> EcpayVoidInvoiceInput {
  var input = EcpayVoidInvoiceInput(invoiceNo: "", invoiceDate: "", reason: "")
  change(&input)
  return input
}

func blankIssueOutput(
  _ change: (inout EcpayIssueInvoiceOutput) -> Void = { _ in }
) -> EcpayIssueInvoiceOutput {
  var output = EcpayIssueInvoiceOutput(
    rtnCode: 0, rtnMsg: "", invoiceNo: "", invoiceDate: "", randomNumber: "")
  change(&output)
  return output
}

func blankVoidOutput(
  _ change: (inout EcpayVoidInvoiceOutput) -> Void = { _ in }
) -> EcpayVoidInvoiceOutput {
  var output = EcpayVoidInvoiceOutput(rtnCode: 0, rtnMsg: "", invoiceNo: "")
  change(&output)
  return output
}

func blankLookUpOutput(
  _ change: (inout EcpayLookUpInvoiceOutput) -> Void = { _ in }
) -> EcpayLookUpInvoiceOutput {
  var output = EcpayLookUpInvoiceOutput(
    rtnCode: 0, rtnMsg: "", iisMerID: nil, channelPartner: "", iisNumber: "", iisRelateNumber: "",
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

func blankTradeOutput(
  _ change: (inout EcpayQueryTradeInfoOutput) -> Void = { _ in }
) -> EcpayQueryTradeInfoOutput {
  var output = EcpayQueryTradeInfoOutput(
    merchantID: "", merchantTradeNo: "", storeID: "", tradeNo: "", tradeAmt: "", paymentDate: "",
    paymentType: "", handlingCharge: "", paymentTypeChargeFee: "", tradeDate: "", tradeStatus: "",
    customField1: "", customField2: "", customField3: "", customField4: "", fields: [])
  change(&output)
  return output
}

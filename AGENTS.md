# swift-ecpay

A client for ECPay's All-in-One payment API and B2C e-invoice API. `README.md` is the one file for people.

## Gate

Before each commit these are run, which send nothing to ECPay:

```
swift build --build-tests
swift test --filter '^EcpayTests\.'
swift test --filter '^EcpayStageTests\.StageCleanUpTests/'
one-gate format
one-gate standard
```

`one-gate test` is not run before a commit whose change a step of the stage tests reads (its `reads` in `one-gate.json`): it
would send to ECPay, which the runs named under "Stage tests" alone may do. The landing's gate runs it, and with it the rest.
`one-gate.json` says what it runs on each system and why; what it skips, runs again and prints is told by OneGate's README
(https://github.com/at-least/one-gate).

- A run that is in a step of the stage tests is never cancelled by hand, on GitHub's machines
  (`.github/workflows/gate.yml`) as anywhere: it would end without voiding the invoice it had issued.
- `one-gate.json` names no `"lock"`: a background's run that holds one is ended by a signal once another run waits for it,
  and a stage run ended so can leave the invoice it had issued standing at ECPay.

### On macOS

```
on-mini one-gate test
```

It is the landing's too where the step `stage-certificate` reads the change, as it then asks ECPay's stage.

## The wire

A byte ECPay sees is changed only with a vector that says ECPay expects the new byte: the CheckMacValue preimage
(.NET's `HttpUtility.UrlEncode`, lowercased), the invoice payload (JSON member order, numbers of an item written
with a fraction and 7 decimals at most, PHP's `urlencode`, AES-CBC with PKCS7, standard base64), the envelope's member order,
and the form body's order.

## Errors

- A function throws one type of error, and `eachFunctionThrowsTheOneTypeOfItsErrors` holds which. A program tells one
  `EcpayError` or `EcpayCallbackError` from another by its case, never by its text; an `EcpayInputError` has a text alone, as
  nobody who gets one has anything to do but read it. `everyErrorHasItsExactText` is there to show a change of a text, and no
  program is asked before one is made.
- A text names ECPay's call, what was found, what was wanted and the fix, and, where ECPay may have done what was
  asked, how to find out before it is sent again. What ECPay or anybody else wrote stands in it as
  `bodyExcerpt` writes it, and by nothing else.

## Test vectors

- A byte that goes to ECPay or a value ECPay computes is expected as a literal, with a comment naming where it
  comes from: never made by running the code under test. (A test may still say two calls agree, as that the
  checkout form and the queries of one client go to one root.)
- The baseline is ecpay-rs (https://github.com/at-least/ecpay-rs, MIT), at commit 6a38513: its `tests/*.rs`, the
  inline tests of its `src/`, and `tests/fixtures/python_sdk_vectors.json`, whose CheckMacValues ECPay's official
  Python SDK computed. `Tests/EcpayTests/PythonSDKVectors.swift` is that file's `check_value`, `differential` and
  `create_order` sections as Swift literals.
- A ciphertext ecpay-rs has no vector for is computed with OpenSSL (`openssl enc -aes-128-cbc`) over Python's
  `urllib.parse.quote_plus` with `~` as `%7E`, and such a CheckMacValue with Python's `hashlib` over the documented
  preimage: each the same way that reproduces ECPay's published values.
- A QueryTradeInfo reply in a test is one that this package's own stage test was given, with the day it was answered
  beside it (`aReplyRecordedFromStageVerifiesAndGivesItsItemNameAsItCame`), or has made-up values and is signed with the
  published keys. It is never one about another's trade.
- The only credentials anywhere are ones ECPay publishes: its stage merchants' (`2000132`, `3002607`), and the key and IV
  of the encryption sample in its document gw_p603 (`A123456789012345`, `B123456789012345`), which are no merchant's.
  Any other key in a test is made up for it and is nobody's.

## Unit tests reach no host

- A unit test that sends a request starts `FakeECPay` on 127.0.0.1 (`Tests/EcpayTests/FakeECPay.swift`) and makes
  its client with `paymentClient(_:)` or `invoiceClient(_:)` (`Tests/EcpayTests/TestSupport.swift`), whose proxy for
  every host but a loopback one is a port nothing listens on.
- A unit test that sends never names ECPay's hosts: it sends to the fake's origin, or, to see a request refused or
  proxied, to a `.invalid` host (`unroutableURLs`), so that a broken proxy rule still reaches nobody.
- `NoTestReachesECPayTests` holds this: every ECPay URL is proxied by the dead proxy, and no client of one is made with an
  unusable one, a client with the dead proxy reaches no host but a loopback one, no unit test file writes the client's
  initializer anywhere else, and no unit test that sends names ECPay's hosts.

## Stage tests

- `Tests/EcpayStageTests` is the one place that sends to ECPay: to `EcpayURLs.stage`, as the merchants ECPay
  publishes for stage, with the proxy the process's environment names. Never a production host, never another
  credential. `theStageTestsReachOnlyTheStageHostsAsThePublishedMerchants` holds it: the clients, the keys and the
  one call of the transport are in `StageSupport.swift`, no file there names a host, and `Tests/` has no third
  target.
- Each test is named for what ECPay's own backend confirms (its signature equals ours, it reads back the bytes
  we encrypted, the code and message it refuses with). A fact stage showed that differs from ECPay's documents is
  written where the code relies on it. `StageCleanUpTests` alone sends nothing: it tests from values what
  becomes of an invoice after a failure.
- A run sends its requests one after another. Every invoice a test issues it voids, also when the test
  fails; a new test keeps both, and issues with `withStageInvoice`, or with `issueOnStage` where ECPay is to refuse:
  `besides` is then the invoice the RelateNumber has already, or nil where it has none. Where an invoice may stand all
  the same, `StageInvoiceMayStand` is thrown: it names the RelateNumber, and the invoice where an answer told its
  number, for a person to void by hand.
- ECPay's stage is asked by GitHub's daily run, by one run by hand before a tag (`gh workflow run gate.yml`), and by the
  gate of a landing whose change the step `stage` reads. The Mac's gate of a landing whose change the step
  `stage-certificate` reads asks it too: about an unknown trade, once as each of the two published merchants, and issues
  nothing.
- Nothing else sends to ECPay at all, neither to stage nor to production: no look at the code, no proof and no script of
  anybody's. What is to be asked of stage becomes a stage test, which the next of the runs above runs. Everyone who tries
  ECPay out shares stage's invoice numbers, so `"hosts-closed-to-reviews"` in `one-gate.json` keeps a review from its hosts.
- A run that failed is not started again by hand on the same day unless the user says so.
- README's version line goes into the landing of the change that becomes the version, so that one run serves both.
- A test that has to hold on a Mac too issues nothing and stands in `StageCertificateTests`, which the gate runs there.
- A mutation of the transport, the proxy rule or the HTTPS rule is never run against the stage tests: its
  failure mode is a request sent where it must not go.

## Public names

A caller passes and receives Swift's own types (`String`, `Date`, arrays of `(name:value:)`) and the package's public
ones, each with the prefix `Ecpay`, so that a caller's own names stay free. A call that ECPay names badly in English has a
name that says what it does (`issueInvoice`, `voidInvoice`, `lookUpInvoice`), and its documentation has ECPay's own
(`Issue`, `Invalid`, `GetIssue`), where a search finds it. The JSON value, the form encoding and the proxy settings are
internal, as their names are ones a caller may have.

# swift-ecpay

A client for ECPay's All-in-One payment API and B2C e-invoice API. `README.md` is the one file for people.

## Gate

`one-gate test`, run before each commit, is OneGate's: its standard, then what `one-gate.json` lists, each program under a
bound. `unit` runs the tests of `Tests/EcpayTests`, which reach no host but 127.0.0.1, in
every run; where one fails the gate ends, so that `stage`, the tests of `Tests/EcpayStageTests`, which call ECPay's stage
hosts, sends nothing. `one-gate format` lays the files out.

- `one-gate test` skips `stage`, on a line that says why, where it passed for the files it reads, or where it has no end
  kept for them and they are those of the last commit every step passed for, or of main. Stage was asked only where a
  line says how many tests of `stage` ran. So the gate is run before the commit and not after it. A file those tests
  come to read is added to the step's `reads`.
- When stage cannot be reached the gate fails, and the error of each test that met it says so (`StageUnreachable`): the
  network or ECPay, not the change. The step runs again at each `one-gate test` until it passed.
- GitHub's machines run every step, `stage` too, on each push of main (`.github/workflows/gate.yml`). Such a run is never
  cancelled by hand: one that is in `stage` would end without voiding the invoice it had issued.
- `one-gate.json` names no `"lock"`: a background's run that holds one is ended by a signal once another run waits for it,
  and a stage run ended so can leave the invoice it had issued standing at ECPay.

### On macOS

`on-mini one-gate test`, run from the checkout on boss, runs the gate on the mini on what the checkout holds, what is not
committed yet too: the build and `unit`, and not `stage`, which `one-gate.json` leaves to Linux, so that main's whole runs
ask ECPay's stage hosts once and not once from each system. Only on the mini can
`aClosedPortRefusesAtOnceDirectlyAndAsTheProxyWhichItNames` fail for the sockets it is about.

ECPay's certificate is checked against macOS's own trust by the stage tests alone, so before the commit of a change to
`Transport.swift` or to the version of AsyncHTTPClient or swift-nio they are run there by hand, once `one-gate test`
passed on both:

```
on-mini swift test --filter '^EcpayStageTests\.'
```

## The wire

A byte ECPay sees is changed only with a vector that says ECPay expects the new byte: the CheckMacValue preimage
(.NET's `HttpUtility.UrlEncode`, lowercased), the invoice payload (JSON member order, numbers of an item written
with a fraction, PHP's `urlencode`, AES-CBC with PKCS7, standard base64), the envelope's member order, and the
form body's order. `EcpayError`'s descriptions are read by the programs that log them: their text is held by
`everyErrorHasItsExactText` and changes only with those programs.

## Test vectors

- A byte that goes to ECPay or a value ECPay computes is expected as a literal, with a comment naming where it
  comes from: never made by running the code under test. (A test may still say two calls agree, as that a client
  signs with its own MerchantID.)
- The baseline is ecpay-rs (https://github.com/at-least/ecpay-rs, MIT), at commit 6a38513: its `tests/*.rs`, the
  inline tests of its `src/`, and `tests/fixtures/python_sdk_vectors.json`, whose CheckMacValues ECPay's official
  Python SDK computed. `Tests/EcpayTests/PythonSDKVectors.swift` is that file's `check_value`, `differential` and
  `create_order` sections as Swift literals.
- A ciphertext ecpay-rs has no vector for is computed with OpenSSL (`openssl enc -aes-128-cbc`) over Python's
  `urllib.parse.quote_plus` with `~` as `%7E`, and such a CheckMacValue with Python's `hashlib` over the documented
  preimage: each the same way that reproduces ECPay's published values.
- The only credentials anywhere are ECPay's published stage merchants (`2000132`, `3002607`). A key of another
  length in a test of AES-192 or AES-256 is made up and is nobody's.

## Unit tests reach no host

- The package never reads the process's environment: a client is given it, and uses only its proxy variables.
- A unit test that sends a request starts `FakeECPay` on 127.0.0.1 (`Tests/EcpayTests/FakeECPay.swift`) and makes
  its client with `testClient` (`Tests/EcpayTests/TestSupport.swift`), whose proxy for every host but a loopback
  one is a port nothing listens on.
- A unit test that sends never names ECPay's hosts: it sends to the fake's origin, or, to see a request refused or
  proxied, to a `.invalid` host (`unroutableURLs`), so that a broken proxy rule still reaches nobody.
- `NoTestReachesECPayTests` holds this: every ECPay URL is proxied by the dead proxy and refused by an unusable one,
  a client with the dead proxy reaches no host but a loopback one, no unit test file writes the client's
  initializer anywhere else, and no unit test that sends names ECPay's hosts.

## Stage tests

- `Tests/EcpayStageTests` is the one place that sends to ECPay: to `EcpayURLs.stage`, as the merchants ECPay
  publishes for stage, with the proxy the process's environment names. Never a production host, never another
  credential. `theStageTestsReachOnlyTheStageHostsAsThePublishedMerchants` holds it: the clients, the keys and the
  one call of the transport are in `StageSupport.swift`, no file there names a host, and `Tests/` has no third
  target.
- Each test is named for what ECPay's own backend confirms (its signature equals ours, it reads back the bytes
  we encrypted, the code and message it refuses with). A fact stage showed that differs from ECPay's documents is
  written where the code relies on it. `StageCleanUpTests` alone sends nothing: it tests the clean-up's errors.
- A run sends about forty requests, one after another. Every invoice a test issues it voids, also when the test
  fails; a new test keeps both, and issues with `withStageInvoice`. A void or a look-up that fails throws
  `StageInvoiceMayStand`, which names the invoice a person is to void by hand.
- A test that has to hold on a Mac too issues nothing and stands in `StageCertificateTests`, which the gate runs there.
- A mutation of the transport, the proxy rule or the HTTPS rule is never run against the stage tests: its
  failure mode is a request sent where it must not go.

## Public names

The JSON value, the form encoding and the proxy settings are internal: a caller passes and receives Swift's own
types (`String`, `Date`, arrays of `(name:value:)`), so the package's names cannot collide with a caller's.

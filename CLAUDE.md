# swift-ecpay

A client for ECPay's All-in-One payment API and B2C e-invoice API. `README.md` is the one file for people.

## Gate

`scripts/gate.sh`: swift-format's lint with `.swift-format`, `swift build --build-tests` with every warning an error,
`swift test`. A change is committed when it passes.

## The wire

A byte ECPay sees is changed only with a vector that says ECPay expects the new byte: the CheckMacValue preimage
(.NET's `HttpUtility.UrlEncode`, lowercased), the invoice payload (JSON member order, numbers of an item written
with a fraction, PHP's `urlencode`, AES-128-CBC with PKCS7, standard base64), the envelope's member order, and the
form body's order. `EcpayError`'s descriptions are read by the programs that log them: their text is held by tests.

## Test vectors

- Expected values in the tests are literals, each with a comment naming where it comes from. A vector is never made
  by running the code under test.
- The baseline is ecpay-rs (https://github.com/at-least/ecpay-rs, MIT), at commit 6a38513: its `tests/*.rs`, the
  inline tests of its `src/`, and `tests/fixtures/python_sdk_vectors.json`, whose CheckMacValues ECPay's official
  Python SDK computed. `Tests/EcpayTests/PythonSDKVectors.swift` is that file's `check_value`, `differential` and
  `create_order` sections as Swift literals.
- A ciphertext ecpay-rs has no vector for is computed with OpenSSL (`openssl enc -aes-128-cbc`) over Python's
  `urllib.parse.quote_plus` with `~` as `%7E`, the same way that reproduces ECPay's published ciphertexts.
- The only credentials anywhere are ECPay's published stage merchants (`2000132`, `3002607`).

## No test reaches ECPay

- A test that sends a request starts `FakeECPay` on 127.0.0.1 (`Tests/EcpayTests/FakeECPay.swift`) and makes its
  client with `testClient` (`Tests/EcpayTests/TestSupport.swift`), whose proxy for every host but a loopback one is a
  port nothing listens on.
- `NoTestReachesECPayTests` holds this: a client for ECPay's stage hosts fails without leaving the machine, a
  request for an ECPay host goes to the proxy, and no test file makes a client another way.
- The gate runs the tests with the same dead proxy in the environment.

## Public names

The JSON value, the form encoding and the proxy settings are internal: a caller passes and receives Swift's own
types (`String`, `Date`, arrays of `(name:value:)`), so the package's names cannot collide with a caller's.

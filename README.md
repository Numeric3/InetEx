# InetEx UDF

Internet helpers for AutoIt that hold up: HTTP(S) through WinHTTP, DNS through
`getaddrinfo` (IPv4 and IPv6), a strict RFC 3986 URL codec and TLS mail through
CDO. Pure AutoIt, no external dependency beyond the Windows COM objects.

    #include "InetEx.au3"

    Local $body
    Local $status = _IE_HttpGet("https://example.com/", $body)   ; system proxy honoured
    Local $text
    _IE_HttpGetText("https://example.com/", $text)               ; UTF-8 aware

## Why not Inet.au3?

`Inet.au3` ships with AutoIt but several of its parts no longer hold up. What
InetEx changes:

| Inet.au3 | InetEx.au3 |
| --- | --- |
| `_INetSmtpMail`: plain SMTP on port 25, no STARTTLS, no AUTH - cannot reach a real server anymore, and would send a password in clear | `_IE_SendMailTls`: CDO with TLS and authentication (submission port) |
| `_INetGetSource`: decodes the body without knowing the encoding (UTF-8 pages come back mangled) | `_IE_HttpGet` returns the raw bytes; `_IE_HttpGetText` decodes UTF-8 when the server declares it (or a BOM) |
| `_INetExplorerCapable`: does not encode the quote - argument injection in the mailto command line | `_IE_UrlEncode`: strict RFC 3986, every reserved character escaped |
| `_TCPIpToName`: strides the alias list by 4 bytes - **wrong on x64** - and uses legacy `gethostbyaddr` | `_IE_DnsLookup`: `getaddrinfo`, 64-bit clean, IPv4 and IPv6 |
| no timeouts anywhere | every HTTP call takes a timeout |

## Requirements

Windows 7 or later and AutoIt 3.3.18 or later (the TLS mail path uses the CDO
objects of Windows 10+). Nothing else.

## Install

Copy `InetEx.au3` next to your script (or in an Include folder) and `#include` it.

## Quick start

    #include "InetEx.au3"

    ; HTTP
    Local $body
    Local $status = _IE_HttpGet("https://api.example.com/data", $body, 10000) ; 10 s timeout
    Local $text
    _IE_HttpGetText("https://example.com/page.html", $text)                  ; decoded
    _IE_HttpGetToFile("https://example.com/file.zip", @TempDir & "\file.zip")
    Local $posted = _IE_HttpPost("https://example.com/api", '{"k":1}', "application/json")

    ; DNS (IPv4 and IPv6)
    Local $a = _IE_DnsLookup("github.com")         ; $a[0] = count, $a[1..] = addresses
    Local $a4 = _IE_DnsLookup("localhost", 2)      ; AF_INET only

    ; URL codec
    _IE_UrlEncode("a b&c")                         ; a%20b%26c
    _IE_UrlDecode("a%20b%26c")                     ; a b&c

    ; mail over TLS (not covered by the self-test: it needs a real server)
    _IE_SendMailTls("smtp.example.com", 465, "user", "pass", "me@example.com", "you@example.com", "Subject", "Body")

## API

| Group | Function | Role |
| --- | --- | --- |
| HTTP | `_IE_HttpGet($sUrl, ByRef $vBody[, $iTimeoutMs])` | GET, returns the HTTP status, body as bytes |
| | `_IE_HttpGetText($sUrl, ByRef $sText[, $iTimeoutMs])` | GET, body decoded (UTF-8 aware) |
| | `_IE_HttpGetToFile($sUrl, $sFile[, $iTimeoutMs])` | GET written to a file, returns the size |
| | `_IE_HttpPost($sUrl, $vData[, $sContentType, $iTimeoutMs])` | POST, returns the status |
| | `_IE_HeaderValue($sHeaders, $sName)` | one header from a raw block |
| DNS | `_IE_DnsLookup($sHost[, $iFamily])` | addresses of a host |
| URL | `_IE_UrlEncode($sText[, $bSpaceAsPlus])` | RFC 3986 encoding |
| | `_IE_UrlDecode($sText[, $bPlusIsSpace])` | decoding |
| Mail | `_IE_SendMailTls($sServer, $iPort, $sUser, $sPass, $sFrom, $sTo, $sSubject, $vBody[, $bTls])` | authenticated TLS mail |

The full header of each function is in `InetEx.au3`.

## Design notes

- **HTTP**: `WinHttp.WinHttpRequest.5.1` COM object - the system proxy is honoured,
  HTTPS works, the socket code stays in Windows. COM failures are caught by an
  AutoIt error handler (never a dialog) and reported through `@error`.
- **DNS**: `getaddrinfo` with zeroed hints; the `ADDRINFOA` layout contains a
  `size_t` and pointers, so it differs between x86 and x64 - `DllStruct` aligns
  them naturally. Winsock is reference-counted around the call, so your own
  sockets are never disturbed.
- **Errors**: `@error` = 1 (call/COM failure), 2 (bad argument), 3 (network or
  protocol error), 4 (file); `@extended` carries the COM or getaddrinfo code.

## Tests

`T87_InetEx.au3` (with `_Lib.au3`) runs **entirely offline**: URL codec round
trips, header parsing, `localhost` resolution, and HTTP against a toy server
started in a child process (AutoIt is single-threaded) - 200 with body, UTF-8
text, 404, GET to file, POST echo.

    AutoIt3.exe T87_InetEx.au3      ; exit 0 = all passed

Passed 22/22 in x86 and x64 (AutoIt 3.3.18).

## Files

| File | Role |
| --- | --- |
| `InetEx.au3` | the UDF |
| `T87_InetEx.au3` | self-test (offline) |
| `_Lib.au3` | test harness used by the self-test |
| `LICENSE` | MIT |
| `CHANGELOG.md` | versions |

## License

MIT - Copyright (c) 2026 Kalilou Sagnon (Numeric1). See `LICENSE`.

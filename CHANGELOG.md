# Changelog

## 1.0.0 - 2026-12-22

First release.

- HTTP(S) through WinHTTP: `_IE_HttpGet`, `_IE_HttpGetText`, `_IE_HttpGetToFile`,
  `_IE_HttpPost`, with timeouts and a COM error handler.
- `_IE_HeaderValue` header parsing.
- DNS: `_IE_DnsLookup` (getaddrinfo, IPv4 and IPv6, x64 clean).
- URL codec: `_IE_UrlEncode`, `_IE_UrlDecode` (RFC 3986).
- Mail: `_IE_SendMailTls` (CDO, TLS and authentication).
- Self-test `T87_InetEx.au3`, offline (local HTTP server in a child process):
  22 checks, x86 and x64.

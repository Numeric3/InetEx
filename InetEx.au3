; #INDEX# =======================================================================================================================
; Title .........: InetEx UDF
; AutoIt Version : 3.3.18+
; Language .......: English (ASCII code, English comments)
; Version ........: 1.0.0
; Modified .......: 2026-12-22
; Description ...: Internet helpers that hold up: HTTP(S) through WinHTTP (system proxy,
;                  UTF-8 aware, timeouts, status and headers), DNS through getaddrinfo
;                  (IPv4 and IPv6), a strict RFC 3986 URL codec, and TLS mail through CDO.
;                  It replaces Inet.au3's fragile parts (see the design notes).
; Author ........: Kalilou Sagnon (Numeric1)
; Link ..........: https://github.com/Numeric3
; License .......: MIT, Copyright (c) 2026 Kalilou Sagnon. Keep this header in any copy.
; -------------------------------------------------------------------------------------------------------------------------------
; FUNCTION INDEX (alphabetical inside each group; the full header of each one is in the file)
;   DNS
;     _IE_DnsLookup($sHost[, $iFamily])                                      : addresses of a host
;   HTTP
;     _IE_HttpGet($sUrl, ByRef $vBody[, $iTimeoutMs])                       : GET, returns the status
;     _IE_HttpGetText($sUrl, ByRef $sText[, $iTimeoutMs])                   : GET, body decoded
;     _IE_HttpGetToFile($sUrl, $sFile[, $iTimeoutMs])                       : GET straight to a file
;     _IE_HttpPost($sUrl, $vData[, $sContentType, $iTimeoutMs])             : POST, status
;     _IE_HeaderValue($sHeaders, $sName)                                    : one header from the block
;   Mail
;     _IE_SendMailTls($sServer, $iPort, $sUser, $sPass, $sFrom, $sTo, $sSubject, $vBody[, $bTls]) : SMTP over TLS
;   URL codec
;     _IE_UrlDecode($sText[, $bPlusIsSpace])                                : %XX and + back
;     _IE_UrlEncode($sText[, $bSpaceAsPlus])                                : RFC 3986
; -------------------------------------------------------------------------------------------------------------------------------
; ===============================================================================================================================
; Requirements: Windows 10 or later for the TLS mail (CDO), Windows 7+ for the rest.
;               AutoIt 3.3.18+. No external dependency beyond the Windows COM objects.
;
; Design notes:
;   WHAT IS WRONG WITH Inet.au3 (and what is done here)
;     - _INetSmtpMail speaks plain SMTP on port 25, with no STARTTLS and no AUTH: it
;       cannot reach a real mail server anymore, and would send a password in clear.
;       Here: CDO.Message over a TLS submission port with credentials.
;     - _INetGetSource converts the body without knowing the encoding (UTF-8 pages
;       come back mangled). Here: the raw bytes are returned, and the text helper
;       decodes UTF-8 when the server says so.
;     - _INetExplorerCapable does not encode the quote character (argument injection
;       in the mailto command line). Here: _IE_UrlEncode follows RFC 3986 strictly.
;     - _TCPIpToName strides the alias list by 4 bytes, wrong on x64. Here DNS goes
;       through getaddrinfo, which is 64-bit clean and returns IPv4 and IPv6.
;     - no timeouts anywhere. Here: every HTTP call has one.
;   HTTP
;     WinHttp.WinHttpRequest.5.1: system proxy honoured, HTTPS included, no reimplemented
;     socket code. COM failures are caught by an AutoIt error handler, never a dialog.
;   DNS
;     getaddrinfo with a zeroed hints (AF_UNSPEC), parsing ADDRINFOA: the layout has a
;     size_t and pointers, so it differs between x86 and x64 and DllStruct handles it.
;   MAIL
;     CDO with smtpserver, smtpusessl, sendusername/sendpassword - the 4 fields of the
;     cdo configuration field, set through Fields.Item(...) / Update().
;   ERRORS
;     @error = 1 call or COM failure, 2 bad argument, 3 network or protocol error,
;     4 file error. @extended carries the COM number or the Win32 error when relevant.
; ===============================================================================================================================

#include-once
#include <FileConstants.au3>
#include <StringConstants.au3>

Global $__IE_ComErr = False, $__IE_ComNum = 0, $__IE_ComDesc = ""

; COM error handler installed around the WinHTTP calls (never a dialog).
Func __IE_ComHandler($oError)
	$__IE_ComErr = True
	$__IE_ComNum = $oError.number
	$__IE_ComDesc = $oError.description
EndFunc   ;==>__IE_ComHandler

; ===============================================================================================================================
; URL codec
; ===============================================================================================================================

; #FUNCTION# ====================================================================================================================
; Name ..........: _IE_UrlEncode
; Description ...: Percent-encodes a string following RFC 3986: everything except the
;                  unreserved set A-Z a-z 0-9 - . _ ~ is escaped, byte by byte.
; Syntax ........: _IE_UrlEncode($sText[, $bSpaceAsPlus = False])
; Parameters ....: $sText       - The text (bytes; a UTF-8 string is encoded as its bytes).
;                  $bSpaceAsPlus - True for form encoding (space becomes '+').
; Return values .: The encoded text.
; Author ........: Kalilou Sagnon
; Remarks .......: Unlike Inet.au3's _INetExplorerCapable, the quote, the ampersand and
;                  every reserved character are escaped: no argument injection is left.
; Related .......: _IE_UrlDecode
; ===============================================================================================================================
Func _IE_UrlEncode($sText, $bSpaceAsPlus = False)
	Local $sOut = ""
	For $i = 1 To StringLen($sText)
		Local $c = StringMid($sText, $i, 1), $a = Asc($c)
		Local $bPlain = ($a >= 65 And $a <= 90) Or ($a >= 97 And $a <= 122) Or ($a >= 48 And $a <= 57)
		If $bPlain Or $a = 45 Or $a = 46 Or $a = 95 Or $a = 126 Then
			$sOut &= $c
		ElseIf $bSpaceAsPlus And $c = " " Then
			$sOut &= "+"
		Else
			$sOut &= "%" & StringUpper(Hex($a, 2))
		EndIf
	Next
	Return $sOut
EndFunc   ;==>_IE_UrlEncode

; #FUNCTION# ====================================================================================================================
; Name ..........: _IE_UrlDecode
; Description ...: Reverses _IE_UrlEncode: "%XX" becomes the byte, optionally '+' a space.
;                  An invalid escape is kept as it is (never an error).
; Syntax ........: _IE_UrlDecode($sText[, $bPlusIsSpace = False])
; Parameters ....: $sText       - The encoded text.
;                  $bPlusIsSpace - True for form encoding.
; Return values .: The decoded text (bytes).
; Author ........: Kalilou Sagnon
; Related .......: _IE_UrlEncode
; ===============================================================================================================================
Func _IE_UrlDecode($sText, $bPlusIsSpace = False)
	Local $sOut = "", $i = 1, $n = StringLen($sText)
	While $i <= $n
		Local $c = StringMid($sText, $i, 1)
		If $c = "%" And $i + 2 <= $n Then
			Local $h = StringMid($sText, $i + 1, 2)
			If StringRegExp($h, "^[0-9A-Fa-f]{2}$") Then
				$sOut &= Chr(Dec($h))
				$i += 3
				ContinueLoop
			EndIf
		EndIf
		If $bPlusIsSpace And $c = "+" Then
			$sOut &= " "
		Else
			$sOut &= $c
		EndIf
		$i += 1
	WEnd
	Return $sOut
EndFunc   ;==>_IE_UrlDecode

; #FUNCTION# ====================================================================================================================
; Name ..........: _IE_HeaderValue
; Description ...: Value of one header in a raw header block ("Name: value" lines).
; Syntax ........: _IE_HeaderValue($sHeaders, $sName)
; Parameters ....: $sHeaders - The block returned by WinHTTP (CRLF separated).
;                  $sName    - The header name (case-insensitive).
; Return values .: Success: the trimmed value.
;                  Failure: "" with @error = 1 when the header is absent.
; Author ........: Kalilou Sagnon
; Remarks .......: The first occurrence wins (Set-Cookie repeats).
; ===============================================================================================================================
Func _IE_HeaderValue($sHeaders, $sName)
	Local $aLines = StringSplit(StringReplace($sHeaders, @CRLF, @LF), @LF, 1)
	For $k = 1 To $aLines[0]
		Local $iColon = StringInStr($aLines[$k], ":")
		If $iColon = 0 Then ContinueLoop
		If StringStripWS(StringLeft($aLines[$k], $iColon - 1), 3) = $sName Then
			Return StringStripWS(StringMid($aLines[$k], $iColon + 1), 3)
		EndIf
	Next
	Return SetError(1, 0, "")
EndFunc   ;==>_IE_HeaderValue

; ===============================================================================================================================
; HTTP (WinHTTP COM)
; ===============================================================================================================================

; The common core: one request, the body, the status and the raw headers.
Func __IE_HttpRequest($sMethod, $sUrl, $vData, $sContentType, $iTimeoutMs, ByRef $vBody, ByRef $iStatus, ByRef $sHeaders)
	$vBody = Binary("")
	$iStatus = 0
	$sHeaders = ""
	Local $oHttp = ObjCreate("WinHttp.WinHttpRequest.5.1")
	If Not IsObj($oHttp) Then Return SetError(1, 0, 0)
	$__IE_ComErr = False
	ObjEvent("AutoIt.Error", "__IE_ComHandler")
	$oHttp.Open($sMethod, $sUrl, False)
	If $__IE_ComErr Then
		Local $iNum = $__IE_ComNum
		ObjEvent("AutoIt.Error", "")
		Return SetError(1, $iNum, 0)
	EndIf
	If $iTimeoutMs < 1 Then $iTimeoutMs = 30000
	$oHttp.SetTimeouts($iTimeoutMs, $iTimeoutMs, $iTimeoutMs, $iTimeoutMs)
	If $sContentType <> "" Then $oHttp.SetRequestHeader("Content-Type", $sContentType)
	If $sMethod = "POST" Then
		$oHttp.Send($vData)
	Else
		$oHttp.Send()
	EndIf
	Local $bErr = $__IE_ComErr, $iNum = $__IE_ComNum
	ObjEvent("AutoIt.Error", "")
	If $bErr Then Return SetError(1, $iNum, 0)
	$iStatus = $oHttp.Status
	$vBody = $oHttp.ResponseBody
	$sHeaders = $oHttp.GetAllResponseHeaders
	$oHttp = 0 ; release the COM object before the interpreter exits (avoids a crash at exit)
	Return 1
EndFunc   ;==>__IE_HttpRequest

; #FUNCTION# ====================================================================================================================
; Name ..........: _IE_HttpGet
; Description ...: HTTP(S) GET through WinHTTP (system proxy honoured), body returned as raw bytes.
; Syntax ........: _IE_HttpGet($sUrl, ByRef $vBody[, $iTimeoutMs = 30000])
; Parameters ....: $sUrl - The URL (http:// or https://).
;                  $vBody - Receives the response body (binary).
;                  $iTimeoutMs - Connect/send/receive timeout in milliseconds.
; Return values .: Success: the HTTP status (200, 404... - the request worked even for a 404).
;                  Failure: 0 with @error = 1 (COM or call, @extended = COM error).
; Author ........: Kalilou Sagnon
; Remarks .......: Tested offline against a local server in Theoremes\T87_InetEx.au3.
; Related .......: _IE_HttpGetText, _IE_HttpGetToFile
; ===============================================================================================================================
Func _IE_HttpGet($sUrl, ByRef $vBody, $iTimeoutMs = 30000)
	Local $iStatus, $sHeaders
	If Not __IE_HttpRequest("GET", $sUrl, "", "", $iTimeoutMs, $vBody, $iStatus, $sHeaders) Then
		Return SetError(@error, @extended, 0)
	EndIf
	Return $iStatus
EndFunc   ;==>_IE_HttpGet

; #FUNCTION# ====================================================================================================================
; Name ..........: _IE_HttpGetText
; Description ...: HTTP(S) GET, body decoded: UTF-8 when the Content-Type says so (or a
;                  UTF-8 BOM), the system code page otherwise.
; Syntax ........: _IE_HttpGetText($sUrl, ByRef $sText[, $iTimeoutMs = 30000])
; Parameters ....: $sUrl - The URL.
;                  $sText - Receives the decoded body.
;                  $iTimeoutMs - Timeout.
; Return values .: Success: the HTTP status. Failure: 0 with @error from _IE_HttpGet.
; Author ........: Kalilou Sagnon
; Remarks .......: This is the fix of _INetGetSource, which always decoded as ANSI.
; Related .......: _IE_HttpGet
; ===============================================================================================================================
Func _IE_HttpGetText($sUrl, ByRef $sText, $iTimeoutMs = 30000)
	$sText = ""
	Local $vBody, $iStatus, $sHeaders
	If Not __IE_HttpRequest("GET", $sUrl, "", "", $iTimeoutMs, $vBody, $iStatus, $sHeaders) Then Return SetError(@error, @extended, 0)
	Local $sCt = _IE_HeaderValue($sHeaders, "Content-Type")
	Local $bUtf8 = (StringInStr(StringUpper($sCt), "UTF-8") > 0)
	If Not $bUtf8 And BinaryMid($vBody, 1, 3) == Binary("EFBBBF") Then $bUtf8 = True
	If $bUtf8 Then
		$sText = BinaryToString($vBody, $SB_UTF8)
	Else
		$sText = BinaryToString($vBody, $SB_ANSI)
	EndIf
	Return $iStatus
EndFunc   ;==>_IE_HttpGetText

; #FUNCTION# ====================================================================================================================
; Name ..........: _IE_HttpGetToFile
; Description ...: HTTP(S) GET written straight to a file.
; Syntax ........: _IE_HttpGetToFile($sUrl, $sFile[, $iTimeoutMs = 30000])
; Parameters ....: $sUrl - The URL.
;                  $sFile - Destination (overwritten).
;                  $iTimeoutMs - Timeout.
; Return values .: Success: the number of bytes written.
;                  Failure: 0 with @error = 1/2 (request, see _IE_HttpGet) or 4 (file).
; Author ........: Kalilou Sagnon
; ===============================================================================================================================
Func _IE_HttpGetToFile($sUrl, $sFile, $iTimeoutMs = 30000)
	Local $vBody
	Local $iStatus = _IE_HttpGet($sUrl, $vBody, $iTimeoutMs)
	If $iStatus = 0 Then Return SetError(@error, @extended, 0)
	Local $h = FileOpen($sFile, $FO_OVERWRITE + $FO_BINARY)
	If $h = -1 Then Return SetError(4, 0, 0)
	Local $w = FileWrite($h, $vBody)
	FileClose($h)
	If Not $w Then Return SetError(4, 0, 0)
	Return BinaryLen($vBody)
EndFunc   ;==>_IE_HttpGetToFile

; #FUNCTION# ====================================================================================================================
; Name ..........: _IE_HttpPost
; Description ...: HTTP(S) POST of a body with its content type.
; Syntax ........: _IE_HttpPost($sUrl, $vData[, $sContentType = "application/x-www-form-urlencoded"[, $iTimeoutMs = 30000]])
; Parameters ....: $sUrl - The URL.
;                  $vData - String or binary body.
;                  $sContentType - The Content-Type header.
;                  $iTimeoutMs - Timeout.
; Return values .: Success: the HTTP status (>= 100), and the response body is left in @extended? no:
;                  Success: the HTTP status. The response body is discarded.
;                  Failure: 0 with @error = 1/2 (see _IE_HttpGet).
; Author ........: Kalilou Sagnon
; ===============================================================================================================================
Func _IE_HttpPost($sUrl, $vData, $sContentType = "application/x-www-form-urlencoded", $iTimeoutMs = 30000)
	Local $vBody, $iStatus, $sHeaders
	If Not __IE_HttpRequest("POST", $sUrl, $vData, $sContentType, $iTimeoutMs, $vBody, $iStatus, $sHeaders) Then
		Return SetError(@error, @extended, 0)
	EndIf
	Return $iStatus
EndFunc   ;==>_IE_HttpPost

; ===============================================================================================================================
; DNS (getaddrinfo)
; ===============================================================================================================================

; #FUNCTION# ====================================================================================================================
; Name ..........: _IE_DnsLookup
; Description ...: Resolves a host name through getaddrinfo (IPv4 and IPv6, 64-bit clean).
; Syntax ........: _IE_DnsLookup($sHost[, $iFamily = 0])
; Parameters ....: $sHost   - The host name or address.
;                  $iFamily - 0 = any (default), 2 = AF_INET (IPv4), 23 = AF_INET6 (IPv6).
; Return values .: Success: array [count][addresses] - element 0 is the count, then
;                  "1.2.3.4" or "2001:db8::1" strings.
;                  Failure: 0 with @error = 1 (DllCall), 2 (Winsock initialization) or
;                  3 (@extended = the getaddrinfo error code).
; Author ........: Kalilou Sagnon
; Remarks .......: As good as the system resolver; no caching is done here.
; Related .......: None - this replaces the x64-broken _TCPIpToName.
; ===============================================================================================================================
Func _IE_DnsLookup($sHost, $iFamily = 0)
	If $sHost = "" Then Return SetError(2, 0, 0)
	; Winsock reference counted around the call (never disrupts the caller's sockets).
	; WSADATA is about 400 bytes: a generous raw buffer, a smaller typed struct
	; would be overflowed by WSAStartup.
	Local $tWs = DllStructCreate("byte[512]")
	Local $rWs = DllCall("ws2_32.dll", "int", "WSAStartup", "ushort", 0x0202, "ptr", DllStructGetPtr($tWs))
	If @error Or $rWs[0] <> 0 Then Return SetError(2, 0, 0)
	Local $tHints = DllStructCreate("int ai_flags; int ai_family; int ai_socktype; int ai_protocol; ulong_ptr ai_addrlen; ptr ai_canonname; ptr ai_addr; ptr ai_next")
	DllStructSetData($tHints, "ai_family", $iFamily)
	Local $tRes = DllStructCreate("ptr")
	Local $r = DllCall("ws2_32.dll", "int", "getaddrinfo", "str", $sHost, "ptr", 0, "ptr", DllStructGetPtr($tHints), "ptr", DllStructGetPtr($tRes))
	DllCall("ws2_32.dll", "int", "WSACleanup")
	If @error Then Return SetError(1, 0, 0)
	If $r[0] <> 0 Then Return SetError(3, $r[0], 0)
	Local $pAi = DllStructGetData($tRes, 1)
	Local $aOut[1], $n = 0
	While $pAi <> 0
		Local $tAi = DllStructCreate("int ai_flags; int ai_family; int ai_socktype; int ai_protocol; ulong_ptr ai_addrlen; ptr ai_canonname; ptr ai_addr; ptr ai_next", $pAi)
		Local $iFam = DllStructGetData($tAi, "ai_family")
		Local $pAddr = DllStructGetData($tAi, "ai_addr")
		Local $sIp = ""
		If $iFam = 2 Then ; AF_INET
			Local $tSa = DllStructCreate("ushort family; ushort port; byte ip[4]", $pAddr)
			$sIp = DllStructGetData($tSa, "ip", 1) & "." & DllStructGetData($tSa, "ip", 2) & "." & _
					DllStructGetData($tSa, "ip", 3) & "." & DllStructGetData($tSa, "ip", 4)
		ElseIf $iFam = 23 Then ; AF_INET6
			Local $tSa = DllStructCreate("ushort family; ushort port; ulong flowinfo; byte addr[16]; ulong scope", $pAddr)
			For $g = 0 To 7
				If $g > 0 Then $sIp &= ":"
				Local $v = DllStructGetData($tSa, "addr", $g * 2 + 1) * 256 + DllStructGetData($tSa, "addr", $g * 2 + 2)
				$sIp &= Hex($v, 1)
			Next
		EndIf
		If $sIp <> "" Then
			ReDim $aOut[$n + 2]
			$aOut[$n + 1] = $sIp
			$n += 1
		EndIf
		$pAi = DllStructGetData($tAi, "ai_next")
	WEnd
	DllCall("ws2_32.dll", "none", "freeaddrinfo", "ptr", DllStructGetData($tRes, 1))
	$aOut[0] = $n
	Return $aOut
EndFunc   ;==>_IE_DnsLookup

; ===============================================================================================================================
; Mail (CDO, TLS + authentication)
; ===============================================================================================================================

; #FUNCTION# ====================================================================================================================
; Name ..........: _IE_SendMailTls
; Description ...: Sends a mail through an authenticated TLS SMTP server (CDO.Message).
; Syntax ........: _IE_SendMailTls($sServer, $iPort, $sUser, $sPass, $sFrom, $sTo, $sSubject, $vBody[, $bTls = True])
; Parameters ....: $sServer - SMTP host (e.g. smtp.gmail.com).
;                  $iPort   - Submission port (465 for implicit TLS, 587 for STARTTLS).
;                  $sUser, $sPass - Credentials.
;                  $sFrom, $sTo   - Addresses (one recipient; separate several with ';').
;                  $sSubject - Subject (single line: CR/LF are refused).
;                  $vBody    - Plain text body.
;                  $bTls     - True for a TLS connection.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 (COM unavailable), 2 (bad argument),
;                  3 (send failed, @extended = the COM error number).
; Author ........: Kalilou Sagnon
; Remarks .......: Needs the CDO objects (cdoex.dll / cdosys.dll, present on Windows).
;                  NOT covered by the self-test (it would need a real server).
; Related .......: None (this replaces _INetSmtpMail).
; ===============================================================================================================================
Func _IE_SendMailTls($sServer, $iPort, $sUser, $sPass, $sFrom, $sTo, $sSubject, $vBody, $bTls = True)
	If $sServer = "" Or $sFrom = "" Or $sTo = "" Then Return SetError(2, 0, 0)
	If StringInStr($sSubject, @CR) Or StringInStr($sSubject, @LF) Then Return SetError(2, 0, 0)
	Local $oMsg = ObjCreate("CDO.Message")
	If Not IsObj($oMsg) Then Return SetError(1, 0, 0)
	Local $oConf = ObjCreate("CDO.Configuration")
	If Not IsObj($oConf) Then Return SetError(1, 0, 0)
	$__IE_ComErr = False
	ObjEvent("AutoIt.Error", "__IE_ComHandler")
	Local $oFields = $oConf.Fields
	$oFields.Item("http://schemas.microsoft.com/cdo/configuration/sendusing") = 2
	$oFields.Item("http://schemas.microsoft.com/cdo/configuration/smtpserver") = $sServer
	$oFields.Item("http://schemas.microsoft.com/cdo/configuration/smtpserverport") = $iPort
	$oFields.Item("http://schemas.microsoft.com/cdo/configuration/smtpusessl") = $bTls
	$oFields.Item("http://schemas.microsoft.com/cdo/configuration/smtpauthenticate") = 1
	$oFields.Item("http://schemas.microsoft.com/cdo/configuration/sendusername") = $sUser
	$oFields.Item("http://schemas.microsoft.com/cdo/configuration/sendpassword") = $sPass
	$oFields.Update()
	$oMsg.Configuration = $oConf
	$oMsg.From = $sFrom
	$oMsg.To = $sTo
	$oMsg.Subject = $sSubject
	$oMsg.TextBody = $vBody
	$oMsg.Send()
	Local $bErr = $__IE_ComErr, $iNum = $__IE_ComNum
	ObjEvent("AutoIt.Error", "")
	If $bErr Then Return SetError(3, $iNum, 0)
	Return 1
EndFunc   ;==>_IE_SendMailTls

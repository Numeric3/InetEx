#Region ; T87 - self-test of InetEx.au3, entirely offline.
;
; - URL codec: round trips, reserved characters, invalid escapes;
; - header parsing;
; - DNS on localhost (getaddrinfo) and a failing lookup;
; - HTTP against a toy server running in a child process (AutoIt is single-threaded):
;   200 with body and UTF-8 text, 404, GET to file, POST echo.

#include "_Lib.au3"
#include "InetEx.au3"
#include <FileConstants.au3>

T_Init("T87_InetEx")
T_Seed(87)

; --- 1. URL codec ---------------------------------------------------------------------------------
Local $bRound = True
For $t = 1 To 200
	Local $iLen0 = T_RandInt(0, 40), $s0 = ""
	For $k = 1 To $iLen0
		$s0 &= Chr(T_RandInt(32, 126))
	Next
	If _IE_UrlDecode(_IE_UrlEncode($s0)) <> $s0 Then $bRound = False
Next
T_Check($bRound, "200 aller-retours encode/decode")
T_Check(_IE_UrlEncode("a b&c=d") = "a%20b%26c%3Dd", "caracteres reserves echappes")
T_Check(_IE_UrlEncode("a b", True) = "a+b", "espace en + pour les formulaires")
T_Check(_IE_UrlDecode("a+b", True) = "a b", "decodage du +")
T_Check(_IE_UrlDecode("%ZZ") = "%ZZ", "echappement invalide conserve tel quel")
T_Check(_IE_UrlEncode("-_.~") = "-_.~", "non reserves conserves")
T_Check(_IE_UrlEncode('"') = "%22", "le guillemet est echappe (injection fermee)")

; --- 2. en-tetes -----------------------------------------------------------------------------------
Local $sHdr = "HTTP/1.1 200 OK" & @CRLF & "Content-Type: text/plain; charset=UTF-8" & @CRLF & "X-Test: abc" & @CRLF
T_Check(_IE_HeaderValue($sHdr, "x-test") = "abc", "en-tete lu, casse ignoree")
T_Check(_IE_HeaderValue($sHdr, "Content-Type") = "text/plain; charset=UTF-8", "valeur avec parametres")
Local $vAbsent = _IE_HeaderValue($sHdr, "Absent")
T_Check($vAbsent = "" And @error = 1, "en-tete absent : @error = 1")

; --- 3. DNS ----------------------------------------------------------------------------------------
Local $aDns = _IE_DnsLookup("localhost"), $bLocal = False
If IsArray($aDns) Then
	For $k = 1 To $aDns[0]
		If $aDns[$k] = "127.0.0.1" Then $bLocal = True
	Next
EndIf
T_Check($bLocal, "localhost -> 127.0.0.1")
Local $vNoHost = _IE_DnsLookup("hote-qui-nexiste-pas.invalid")
T_Check($vNoHost = 0 And @error = 3, "hote inconnu : @error = 3")

; --- 4. serveur HTTP local (processus enfant) --------------------------------------------------------
Local $sWorker = @ScriptDir & "\t87_srv.au3"
Local $hW = FileOpen($sWorker, 2)
FileWriteLine($hW, '; TEMPORARY server written by T87 - deleted at the end')
FileWriteLine($hW, 'Local $iBase = Int($CmdLine[1])')
FileWriteLine($hW, 'TCPStartup()')
FileWriteLine($hW, 'Local $hListen = -1, $iPort = 0')
FileWriteLine($hW, 'For $p = $iBase To $iBase + 20')
FileWriteLine($hW, '	$hListen = TCPListen("127.0.0.1", $p, 50)')
FileWriteLine($hW, '	If $hListen <> -1 Then')
FileWriteLine($hW, '		$iPort = $p')
FileWriteLine($hW, '		ExitLoop')
FileWriteLine($hW, '	EndIf')
FileWriteLine($hW, 'Next')
FileWriteLine($hW, 'If $hListen = -1 Then')
FileWriteLine($hW, '	FileWrite(@ScriptDir & "\t87_rdy.txt", "fail")')
FileWriteLine($hW, '	Exit 1')
FileWriteLine($hW, 'EndIf')
FileWriteLine($hW, 'FileWrite(@ScriptDir & "\t87_rdy.txt", "ready:" & $iPort)')
FileWriteLine($hW, 'Local $hTimer = TimerInit()')
FileWriteLine($hW, 'While TimerDiff($hTimer) < 30000')
FileWriteLine($hW, '	Local $hConn = TCPAccept($hListen)')
FileWriteLine($hW, '	If $hConn = -1 Then')
FileWriteLine($hW, '		Sleep(5)')
FileWriteLine($hW, '		ContinueLoop')
FileWriteLine($hW, '	EndIf')
FileWriteLine($hW, '	Local $sReq = TCPRecv($hConn, 8192)')
FileWriteLine($hW, '	Local $sBody = "hello", $sStatus = "200 OK"')
FileWriteLine($hW, '	If StringInStr($sReq, "GET /absent") Then')
FileWriteLine($hW, '		$sStatus = "404 Not Found"')
FileWriteLine($hW, '		$sBody = "not here"')
FileWriteLine($hW, '	ElseIf StringLeft($sReq, 4) = "POST" Then')
FileWriteLine($hW, '		Local $iSep = StringInStr($sReq, @CRLF & @CRLF)')
FileWriteLine($hW, '		Local $sData = ""')
FileWriteLine($hW, '		If $iSep Then $sData = StringMid($sReq, $iSep + 4)')
FileWriteLine($hW, '		$sBody = "post:" & $sData')
FileWriteLine($hW, '	EndIf')
FileWriteLine($hW, '	TCPSend($hConn, "HTTP/1.1 " & $sStatus & @CRLF & "Content-Type: text/plain; charset=UTF-8" & @CRLF & "X-Test: abc" & @CRLF & "Content-Length: " & StringLen($sBody) & @CRLF & "Connection: close" & @CRLF & @CRLF & $sBody)')
FileWriteLine($hW, '	TCPCloseSocket($hConn)')
FileWriteLine($hW, 'WEnd')
FileWriteLine($hW, 'TCPCloseSocket($hListen)')
FileWriteLine($hW, 'TCPShutdown()')
FileClose($hW)

FileDelete(@ScriptDir & "\t87_rdy.txt")
Local $iBase = 18100 + T_RandInt(0, 500)
Local $iSrvPid = Run('"' & @AutoItExe & '" "' & $sWorker & '" ' & $iBase, @ScriptDir, @SW_HIDE)
Local $hWait = TimerInit()
While Not FileExists(@ScriptDir & "\t87_rdy.txt") And TimerDiff($hWait) < 8000
	Sleep(20)
WEnd
Local $sReady = FileRead(@ScriptDir & "\t87_rdy.txt")
T_Check(StringLeft($sReady, 6) = "ready:", "serveur local demarre (" & $sReady & ")")
Local $iPort = Int(StringMid($sReady, 7))
Local $sBaseUrl = "http://127.0.0.1:" & $iPort
Local $vBody

; --- 5. HTTP -----------------------------------------------------------------------------------------
Local $iSt = _IE_HttpGet($sBaseUrl & "/x", $vBody)
T_Check($iSt = 200, "GET : statut 200 (" & $iSt & ")")
T_Check(BinaryToString($vBody) = "hello", "GET : corps 'hello'")
Local $sText
T_Check(_IE_HttpGetText($sBaseUrl & "/x", $sText) = 200 And $sText = "hello", "GET texte decode (UTF-8)")
T_Check(_IE_HttpGet($sBaseUrl & "/absent", $vBody) = 404, "GET /absent : statut 404")
Local $sFile = @ScriptDir & "\t87_body.txt"
T_Check(_IE_HttpGetToFile($sBaseUrl & "/x", $sFile) = 5, "GET vers fichier : 5 octets")
T_Check(FileRead($sFile) = "hello", "fichier ecrit")
FileDelete($sFile)
T_Check(_IE_HttpPost($sBaseUrl & "/p", "abc") = 200, "POST : statut 200")

; arret du serveur
ProcessClose($iSrvPid)
FileDelete($sWorker)
FileDelete(@ScriptDir & "\t87_rdy.txt")

; --- 6. mail : validation d'arguments seulement (pas de serveur ici) ----------------------------------
T_Check(_IE_SendMailTls("", 465, "", "", "a@b.c", "d@e.f", "sujet", "corps") = 0 And @error = 2, "serveur vide : @error = 2")
T_Check(_IE_SendMailTls("smtp.x", 465, "", "", "a@b.c", "d@e.f", "sujet" & @CRLF & "Bcc: x", "corps") = 0 And @error = 2, "CRLF dans le sujet refuse (injection)")

T_Close()

Set ws = CreateObject("Wscript.Shell")
exe = WScript.Arguments(0)
mode = "/open"
If WScript.Arguments.Count > 1 Then mode = WScript.Arguments(1)
ws.Run """" & exe & """ " & mode, 0, False

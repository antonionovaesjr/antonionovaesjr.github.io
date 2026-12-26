' =============================================================================
' Macro LibreOffice (Writer / Calc / Impress / Draw / PDF aberto)
' Gera 1 único arquivo <documento>-assinado.pdf com:
'   1. Rodapé discreto (Cert SHA-256, Orig SHA-256, UTC, verify.antonionovaesjr.com.br)
'   2. Assinatura criptográfica PAdES EMBUTIDA dentro do próprio PDF (sem .sig/.asc separado)
'
' Instalação:
'   Ferramentas → Macros → Organizar macros → Basic → Minhas macros → Standard → Module1 → Editar
'   Cole este código, salve (Ctrl+S) e vincule a um botão em Ferramentas → Personalizar.
' =============================================================================

Sub ExportarPDFAssinado()
    Dim oDoc As Object
    Dim sDocURL As String, sDocPath As String, sBase As String, sExt As String
    Dim sInputPDF As String, sOutPDF As String, sScript As String, sArgs As String
    Dim sFilter As String
    Dim bDeleteTmp As Boolean
    Dim iDot As Long, i As Long
    Dim aProps(0) As New com.sun.star.beans.PropertyValue

    oDoc = ThisComponent
    If Not oDoc.hasLocation() Then
        MsgBox "Salve o documento primeiro (Ctrl+S) antes de exportar assinado.", 48, "Assinatura Digital"
        Exit Sub
    End If

    sDocURL = oDoc.getURL()
    sDocPath = ConvertFromURL(sDocURL)
    iDot = 0
    For i = Len(sDocPath) To 1 Step -1
        If Mid(sDocPath, i, 1) = "." Then
            iDot = i
            Exit For
        End If
    Next i
    If iDot > 0 Then
        sBase = Left(sDocPath, iDot - 1)
        sExt = LCase(Mid(sDocPath, iDot + 1))
    Else
        sBase = sDocPath
        sExt = ""
    End If
    sOutPDF = sBase & "-assinado.pdf"
    bDeleteTmp = False

    If sExt = "pdf" Then
        ' PDF já aberto no LibreOffice Draw: usa o arquivo original direto (sem oDoc.store)
        sInputPDF = sDocPath
    Else
        ' Salva alterações pendentes em documentos editáveis (ODT/DOCX/ODS/ODP/ODG)
        If oDoc.isModified() Then
            oDoc.store()
        End If

        If oDoc.supportsService("com.sun.star.text.TextDocument") Then
            sFilter = "writer_pdf_Export"
        ElseIf oDoc.supportsService("com.sun.star.sheet.SpreadsheetDocument") Then
            sFilter = "calc_pdf_Export"
        ElseIf oDoc.supportsService("com.sun.star.presentation.PresentationDocument") Then
            sFilter = "impress_pdf_Export"
        ElseIf oDoc.supportsService("com.sun.star.drawing.DrawingDocument") Then
            sFilter = "draw_pdf_Export"
        Else
            MsgBox "Tipo de documento não suportado por esta macro.", 48, "Assinatura Digital"
            Exit Sub
        End If

        sInputPDF = "/tmp/lo-export-sign-" & Format(Now, "yyyymmddhhmmss") & ".pdf"
        aProps(0).Name = "FilterName"
        aProps(0).Value = sFilter
        oDoc.storeToURL(ConvertToURL(sInputPDF), aProps())
        bDeleteTmp = True
    End If

    ' Carimba o rodapé + aplica assinatura PAdES EMBUTIDA no PDF (pede senha via janela gráfica)
    sScript = "/home/antonio/Projetos/antonionovaesjr.github.io/scripts/pki/stamp-and-sign.sh"
    sArgs = "--gui --no-sig --out """ & sOutPDF & """ """ & sInputPDF & """"
    Shell(sScript, 0, sArgs, True)

    If bDeleteTmp Then
        On Error Resume Next
        Kill sInputPDF
    End If
End Sub

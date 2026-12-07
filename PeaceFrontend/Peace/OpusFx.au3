; System Sound simple mode: one borderless window drawn with GDI+ (title bar, preset and device pickers,
; response visualizer and band editor) laid out with the FxSound window measures. The legacy controls of the main window stay
; alive off screen and keep holding the values, so writing the configuration is unchanged.
#include-once

; window: title bar of 56 px and a divider, content of 511 px, bottom margin of 21 px (the corner radius)
Global Const $OpusFxWidth = 1040,$OpusFxHeight = 589,$OpusFxTitleHeight = 56,$OpusFxCorner = 21
Global Const $OpusFxDefaultAccent = 0x3FB6FF			; default accent color (RGB); the user picks another in the menu
Global $OpusFxAccent = $OpusFxDefaultAccent
Global Const $OpusFxWindowColor = 0x181818,$OpusFxOuterColor = 0x131313,$OpusFxPanelColor = 0x0F0F0F
; layout (x, y, width, height)
Global Const $OpusFxOuter[4] = [20,73,1000,487]
Global Const $OpusFxPickerY = 89
Global Const $OpusFxCurve[4] = [40,149,960,120]
Global Const $OpusFxBands[4] = [40,285,960,257]
; band columns: 16 px margins, a dashed slider of 180 px (216 px without knobs), thumb radius 8, then the label and a 36 px knob
Global Const $OpusFxColumnMargin = 16,$OpusFxSliderTop = 293,$OpusFxThumb = 8,$OpusFxKnobLimit = 10
; title bar buttons: menu after the name on the left; power, minimize and close on the right
Global Const $OpusFxMenu[4] = [160,16,24,24]
Global Const $OpusFxPower[3] = [917,28,10]				; center x, center y, radius
Global Const $OpusFxMinimize[4] = [949,15,26,26]
Global Const $OpusFxClose[4] = [995,16,24,24]

Global $OpusFxActive = False,$OpusFxPic = 0,$OpusFxMenuAnchor = 0,$OpusFxSignature = "",$OpusFxCheckTimer = 0
Global $OpusFxDrag = "",$OpusFxDragIndex = -1,$OpusFxDragY = 0,$OpusFxDragValue = 0,$OpusFxDragRange = 12
Global $OpusFxWriteTimer = 0,$OpusFxPending = False,$OpusFxPrimary = False,$OpusFxSecondary = False,$OpusFxGuard = 0,$OpusFxCombos[0],$OpusFxLastPress = 0
Global $OpusFxFamily = 0,$OpusFxFonts[4],$OpusFxFormats[3],$OpusFxColorItem = 0

Func OpusFxBuild($Window, Const ByRef $Keep)			; after the main window is built: hide the legacy layout and create the canvas
	OpusFxRelease()
	GUISwitch($Window)
	Local $Last = GUICtrlCreateDummy()
	For $Control = 1 To $Last
		Local $Handle = GUICtrlGetHandle($Control)
		If $Handle = 0 Or _WinAPI_GetParent($Handle) <> $Window Then ContinueLoop
		Local $Kept = False
		For $Index = 0 To UBound($Keep)-1
			If $Keep[$Index] = $Control Then $Kept = True
		Next
		If Not $Kept Then GUICtrlSetPos($Control,-4000,-4000)
	Next
	GUISetBkColor($OpusFxWindowColor,$Window)
	$OpusFxAccent = OpusFxReadAccent()
	$OpusFxColorItem = GUICtrlCreateDummy()
	DllCall("dwmapi.dll","long","DwmSetWindowAttribute","hwnd",$Window,"dword",33,"dword*",2,"dword",4)	; rounded corners on Windows 11
	$OpusFxMenuAnchor = GUICtrlCreateLabel("",$OpusFxMenu[0],$OpusFxMenu[1]+$OpusFxMenu[3]-1,1,1)	; only places the menu: a larger label would hide the drawn icon
	GUICtrlSetBkColor(-1,$GUI_BKCOLOR_TRANSPARENT)
	GUICtrlSetState(-1,$GUI_DISABLE)
	$OpusFxPic = GUICtrlCreatePic("",0,0,$OpusFxWidth,$OpusFxHeight,BitOR($SS_NOTIFY,$WS_CLIPSIBLINGS))	; enabled: a click also arrives as its control event
	_WinAPI_SetWindowPos(GUICtrlGetHandle($OpusFxPic),$HWND_BOTTOM,0,0,0,0,BitOR($SWP_NOMOVE,$SWP_NOSIZE,$SWP_NOACTIVATE))
	$OpusFxFamily = _GDIPlus_FontFamilyCreate("Segoe UI")
	$OpusFxFonts[0] = _GDIPlus_FontCreate($OpusFxFamily,16,1,2)		; title
	$OpusFxFonts[1] = _GDIPlus_FontCreate($OpusFxFamily,12,0,2)		; labels
	$OpusFxFonts[2] = _GDIPlus_FontCreate($OpusFxFamily,10.5,0,2)	; small labels
	$OpusFxFonts[3] = _GDIPlus_FontCreate($OpusFxFamily,11,1,2)		; values
	For $Align = 0 To 2
		$OpusFxFormats[$Align] = _GDIPlus_StringFormatCreate()
		_GDIPlus_StringFormatSetAlign($OpusFxFormats[$Align],$Align)
		_GDIPlus_StringFormatSetLineAlign($OpusFxFormats[$Align],1)
	Next
	$OpusFxCombos = $Keep
	$OpusFxActive = True
	$OpusFxGuard = TimerInit()
	$OpusFxSignature = ""
	$OpusFxDrag = ""
	$OpusFxCheckTimer = TimerInit()
	$OpusFxWriteTimer = TimerInit()
	$OpusFxLastPress = TimerInit()
EndFunc

Func OpusFxRelease()									; free the fonts when the main window is destroyed
	If Not $OpusFxActive Then Return
	$OpusFxActive = False
	ToolTip("")
	For $Index = 0 To 3
		_GDIPlus_FontDispose($OpusFxFonts[$Index])
	Next
	For $Index = 0 To 2
		_GDIPlus_StringFormatDispose($OpusFxFormats[$Index])
	Next
	_GDIPlus_FontFamilyDispose($OpusFxFamily)
	$OpusFxPic = 0
	$OpusFxMenuAnchor = 0
EndFunc

Func OpusFxGuardNow()									; ignore mouse presses for a moment (after a menu or a picker list)
	$OpusFxGuard = TimerInit()
	_WinAPI_GetAsyncKeyState(0x01)
	_WinAPI_GetAsyncKeyState(0x02)
EndFunc

Func OpusFxStyleCombo($Combo,$X,$Width)					; tall flat pickers in the header row
	If $Combo = 0 Then Return
	GUICtrlSetPos($Combo,$X,$OpusFxPickerY,$Width,320)
	GUICtrlSetFont($Combo,10.5)
	Local $Handle = GUICtrlGetHandle($Combo)
	_SendMessage($Handle,$CB_SETITEMHEIGHT,-1,34)
	_SendMessage($Handle,$CB_SETITEMHEIGHT,0,26)
EndFunc

Func OpusFxReadAccent()
	Local $Text = IniRead($IniFile,"General","Accent Color","")
	If StringRegExp($Text,"^[0-9A-Fa-f]{6}$") Then Return Dec($Text)
	Return $OpusFxDefaultAccent
EndFunc

Func OpusFxPickAccent($Window)							; menu item: choose the accent color, or go back to the default
	Local $Color = _ChooseColor(2,$OpusFxAccent,2,$Window)
	If $Color = -1 Then Return
	$OpusFxAccent = $Color
	IniWrite($IniFile,"General","Accent Color",Hex($Color,6))
	OpusFxRedraw()
EndFunc

Func OpusFxBlend($From,$To,$Amount)					; mix two RGB colors
	Local $Result = 0
	For $Shift = 0 To 16 Step 8
		Local $A = BitAND(BitShift($From,$Shift),0xFF),$B = BitAND(BitShift($To,$Shift),0xFF)
		$Result = BitOR($Result,BitShift(Round($A+($B-$A)*$Amount),-$Shift))
	Next
	Return $Result
EndFunc

Func OpusFxInRect($X,$Y, Const ByRef $Rect)
	Return $X >= $Rect[0] And $X <= $Rect[0]+$Rect[2] And $Y >= $Rect[1] And $Y <= $Rect[1]+$Rect[3]
EndFunc

; ---- state -------------------------------------------------------------------------------------

Func OpusFxBandCount()
	Return $dBSlidersMax
EndFunc

Func OpusFxColumn()										; width of one band column
	Return ($OpusFxBands[2]-2*$OpusFxColumnMargin)/Max(OpusFxBandCount(),1)
EndFunc

Func OpusFxBandX($Band)
	Return $OpusFxBands[0]+$OpusFxColumnMargin+OpusFxColumn()*($Band+0.5)
EndFunc

Func OpusFxKnobs()										; frequency knobs fit up to ten bands; past that the label is dragged instead
	Return OpusFxBandCount() <= $OpusFxKnobLimit
EndFunc

Func OpusFxSliderHeight()
	Return OpusFxKnobs() ? 180 : 216
EndFunc

Func OpusFxZero()										; y of 0 dB on the band sliders
	Return $OpusFxSliderTop+OpusFxSliderHeight()/2
EndFunc

Func OpusFxSpan()										; thumb travel from 0 dB to the top
	Return OpusFxSliderHeight()/2-$OpusFxThumb
EndFunc

Func OpusFxLabelY()
	Return $OpusFxSliderTop+OpusFxSliderHeight()+6
EndFunc

Func OpusFxGain($Band)
	Return Number(GUICtrlRead($dBValues[$Band]))
EndFunc

Func OpusFxFrequency($Band)
	Return Number(GUICtrlRead($Frequencies[$Band]))
EndFunc

Func OpusFxRange()										; visible gain range of the band editor and the curve
	Local $Peak = 0
	For $Band = 0 To OpusFxBandCount()-1
		$Peak = Max($Peak,Abs(OpusFxGain($Band)))
	Next
	If $Peak <= 12 Then Return 12
	If $Peak <= 24 Then Return Min(24,$dBLimit)
	Return $dBLimit
EndFunc

Func OpusFxSetGain($Band,$Gain)
	$Gain = Clamp($dBSnapValue*Round($Gain/$dBSnapValue),-$dBLimit,$dBLimit)
	If $Gain = OpusFxGain($Band) Then Return False
	GUICtrlSetData($dBValues[$Band],$Gain)
	GUICtrlSetData($dBSliders[$Band],-$Gain*$dBMultiplier)
	Return True
EndFunc

Func OpusFxSetFrequency($Band,$Frequency)
	$Frequency = Clamp($Frequency,10,Min(20000,$SampleFrequency/2-1))
	$Frequency = $Frequency < 100 ? Round($Frequency) : ($Frequency < 1000 ? 5*Round($Frequency/5) : 10*Round($Frequency/10))
	If $Frequency = OpusFxFrequency($Band) Then Return False
	GUICtrlSetData($Frequencies[$Band],$Frequency)
	Return True
EndFunc

Func OpusFxStateSignature()
	Local $Text = $OnOffSwitch & "|" & $Muted & "|" & $SampleFrequency & "|" & GUICtrlRead($PreAmp) & "|" & $Effects[14][0] & "|" & $Effects[15][0] & "|" & $Effects[2][0] & "|" & $Effects[14][1] & "|" & $Effects[15][1]
	For $Band = 0 To OpusFxBandCount()-1
		$Text &= "|" & GUICtrlRead($Frequencies[$Band]) & ":" & GUICtrlRead($dBValues[$Band]) & ":" & GUICtrlRead($Qualities[$Band]) & ":" & $Equalizer[$CurrentSpeaker][4][$Band] & ":" & $Equalizer[$CurrentSpeaker][5][$Band]
	Next
	Return $Text
EndFunc

; ---- input -------------------------------------------------------------------------------------

; Returns 0 nothing, 1 write the configuration, 2 open the menu, 3 toggle the equalizer.
Func OpusFxInput($Window, Const ByRef $Message)		; $Message is the GUIGetMsg(1) array of this loop
	If Not $OpusFxActive Then Return 0
	Local $Cursor = GUIGetCursorInfo($Window)
	If Not IsArray($Cursor) Then Return 0
	Local $Primary = $Cursor[2] = 1
	; the canvas raises no press event: poll the buttons (the async low bit keeps presses shorter than one loop)
	Local $PrimaryState = _WinAPI_GetAsyncKeyState(0x01),$SecondaryState = _WinAPI_GetAsyncKeyState(0x02)
	Local $PrimaryPressed = BitAND($PrimaryState,1) <> 0 Or (BitAND($PrimaryState,0x8000) <> 0 And Not $OpusFxPrimary)
	Local $SecondaryPressed = BitAND($SecondaryState,1) <> 0 Or (BitAND($SecondaryState,0x8000) <> 0 And Not $OpusFxSecondary)
	$OpusFxPrimary = BitAND($PrimaryState,0x8000) <> 0
	$OpusFxSecondary = BitAND($SecondaryState,0x8000) <> 0
	For $Index = 0 To UBound($OpusFxCombos)-1				; clicks in an open picker list must not reach the canvas below it
		If $OpusFxCombos[$Index] And _SendMessage(GUICtrlGetHandle($OpusFxCombos[$Index]),$CB_GETDROPPEDSTATE) <> 0 Then OpusFxGuardNow()
	Next
	If $Message[0] = $OpusFxPic And $OpusFxDrag = "" And TimerDiff($OpusFxLastPress) > 400 Then $PrimaryPressed = True	; click too short for the polling
	If TimerDiff($OpusFxGuard) < 250 Then
		$PrimaryPressed = False
		$SecondaryPressed = False
	EndIf
	If $PrimaryPressed Or $SecondaryPressed Or $Primary Then $OpusFxLastPress = TimerInit()	; the click event follows the release
	If $OpusFxDrag <> "" Then
		If Not $Primary Then								; released: always write the final value
			$OpusFxDrag = ""
			ToolTip("")
			OpusFxRedraw()
			If $OpusFxPending Then
				$OpusFxPending = False
				Return 1
			EndIf
			Return 0
		EndIf
		If OpusFxDragTo($Cursor[0],$Cursor[1]) Then
			OpusFxRedraw()
			$OpusFxPending = True
		EndIf
		If $OpusFxPending And TimerDiff($OpusFxWriteTimer) > 90 Then
			$OpusFxPending = False
			$OpusFxWriteTimer = TimerInit()
			Return 1
		EndIf
		Return 0
	EndIf
	If ($PrimaryPressed Or $SecondaryPressed) And WinActive($Window) And $Cursor[0] >= 0 And $Cursor[1] >= 0 And $Cursor[0] < $OpusFxWidth And $Cursor[1] < $OpusFxHeight And _
			($Cursor[4] = 0 Or $Cursor[4] = $OpusFxPic Or $Cursor[4] = $OpusFxMenuAnchor) Then
		Local $X = $Cursor[0],$Y = $Cursor[1]
		If $PrimaryPressed And ($X-$OpusFxPower[0])^2+($Y-$OpusFxPower[1])^2 <= ($OpusFxPower[2]+6)^2 Then Return 3
		If $PrimaryPressed And OpusFxInRect($X,$Y,$OpusFxMenu) Then Return 2
		If $PrimaryPressed And OpusFxInRect($X,$Y,$OpusFxMinimize) Then Return 4
		If $PrimaryPressed And OpusFxInRect($X,$Y,$OpusFxClose) Then Return 5
		If $PrimaryPressed And $Y < $OpusFxTitleHeight Then		; the title bar moves the window
			DllCall("user32.dll","bool","ReleaseCapture")
			_SendMessage($Window,$WM_NCLBUTTONDOWN,2,0)		; HTCAPTION
			OpusFxGuardNow()
			Return 0
		EndIf
		If OpusFxHit($X,$Y) Then
			If $SecondaryPressed Then						; right click resets the control under the mouse
				Local $Changed = False
				Switch $OpusFxDrag
					Case "gain"
						$Changed = OpusFxSetGain($OpusFxDragIndex,0)
				EndSwitch
				$OpusFxDrag = ""
				If $Changed Then
					OpusFxRedraw()
					Return 1
				EndIf
				Return 0
			EndIf
			$OpusFxPending = False
			$OpusFxWriteTimer = TimerInit()
			If $OpusFxDrag <> "freq" And OpusFxDragTo($X,$Y) Then	; clicking moves the control to the mouse at once
				OpusFxRedraw()
				$OpusFxPending = True
			EndIf
		EndIf
		Return 0
	EndIf
	If TimerDiff($OpusFxCheckTimer) > 200 Then			; follow changes made elsewhere: presets, hotkeys, tray, MIDI
		$OpusFxCheckTimer = TimerInit()
		If OpusFxStateSignature() <> $OpusFxSignature Then OpusFxRedraw()
	EndIf
	Return 0
EndFunc

Func OpusFxHit($X,$Y)									; start a drag on the control under the mouse
	Local $Count = OpusFxBandCount(),$Half = OpusFxColumn()/2,$LabelY = OpusFxLabelY()
	If $X >= $OpusFxBands[0] And $X <= $OpusFxBands[0]+$OpusFxBands[2] Then
		For $Band = 0 To $Count-1
			If Abs($X-OpusFxBandX($Band)) > $Half Then ContinueLoop
			If $Y >= $LabelY-2 And $Y <= $LabelY+(OpusFxKnobs() ? 53 : 22) Then
				$OpusFxDrag = "freq"
			ElseIf $Y >= $OpusFxSliderTop-4 And $Y <= $OpusFxSliderTop+OpusFxSliderHeight()+2 Then
				$OpusFxDrag = "gain"
			Else
				Return False
			EndIf
			$OpusFxDragIndex = $Band
			$OpusFxDragY = $Y
			$OpusFxDragValue = $OpusFxDrag = "gain" ? OpusFxGain($Band) : OpusFxFrequency($Band)
			$OpusFxDragRange = OpusFxRange()
			Return True
		Next
	EndIf
	Return False
EndFunc

Func OpusFxDragTo($X,$Y)
	Local $Band = $OpusFxDragIndex,$Changed = False
	Switch $OpusFxDrag
		Case "gain"
			Local $Zero = OpusFxZero(),$Span = OpusFxSpan()
			$Changed = OpusFxSetGain($Band,($Zero-Clamp($Y,$Zero-$Span,$Zero+$Span))*$OpusFxDragRange/$Span)
			ToolTip(OpusFxFrequencyText(OpusFxFrequency($Band)) & ": " & OpusFxGainText(OpusFxGain($Band)) & " dB")
		Case "freq"										; vertical drag, 300 px cover 20 Hz to 20 kHz
			Local $Position = Log($OpusFxDragValue/20)/Log(1000)+($OpusFxDragY-$Y)/300
			$Changed = OpusFxSetFrequency($Band,20*1000^Clamp($Position,0,1))
			ToolTip(OpusText("Frequ" & ChrW(234) & "ncia: ","Frequency: ") & OpusFxFrequencyText(OpusFxFrequency($Band)))
	EndSwitch
	Return $Changed
EndFunc

; ---- text --------------------------------------------------------------------------------------

Func OpusFxDecimal($Value,$Digits)
	Local $Text = StringFormat("%." & $Digits & "f",$Value)
	If $Digits > 0 Then
		While StringRight($Text,1) = "0"
			$Text = StringTrimRight($Text,1)
		WEnd
		If StringRight($Text,1) = "." Then $Text = StringTrimRight($Text,1)
	EndIf
	Return OpusText(StringReplace($Text,".",","),$Text)
EndFunc

Func OpusFxGainText($Gain)
	If Abs($Gain) < 0.05 Then Return "0"
	Return ($Gain > 0 ? "+" : ChrW(8722)) & OpusFxDecimal(Abs($Gain),1)
EndFunc

Func OpusFxFrequencyText($Frequency)
	If $Frequency < 1000 Then Return Round($Frequency) & " Hz"
	Return OpusFxDecimal($Frequency/1000,$Frequency < 10000 ? 2 : 1) & " kHz"
EndFunc

; ---- response ----------------------------------------------------------------------------------

Func OpusFxBiquad($Type,$Frequency,$Gain,$Quality)	; RBJ coefficients [b0,b1,b2,a1,a2] normalized by a0
	Local $Result[5] = [1,0,0,0,0]
	Local $Rate = $SampleFrequency > 0 ? $SampleFrequency : 48000
	If $Frequency <= 0 Or $Frequency >= $Rate/2 Then Return $Result
	If $Quality <= 0 Then $Quality = 0.707
	Local $A = 10^($Gain/40),$W = 2*$Pi*$Frequency/$Rate,$Cos = Cos($W),$Alpha = Sin($W)/(2*$Quality),$Root = 2*Sqrt($A)*$Alpha
	Local $B0,$B1,$B2,$A0,$A1,$A2
	Switch $Type
		Case "peak"
			$B0 = 1+$Alpha*$A
			$B1 = -2*$Cos
			$B2 = 1-$Alpha*$A
			$A0 = 1+$Alpha/$A
			$A1 = -2*$Cos
			$A2 = 1-$Alpha/$A
		Case "low"
			$B0 = $A*(($A+1)-($A-1)*$Cos+$Root)
			$B1 = 2*$A*(($A-1)-($A+1)*$Cos)
			$B2 = $A*(($A+1)-($A-1)*$Cos-$Root)
			$A0 = ($A+1)+($A-1)*$Cos+$Root
			$A1 = -2*(($A-1)+($A+1)*$Cos)
			$A2 = ($A+1)+($A-1)*$Cos-$Root
		Case Else
			$B0 = $A*(($A+1)+($A-1)*$Cos+$Root)
			$B1 = -2*$A*(($A-1)+($A+1)*$Cos)
			$B2 = $A*(($A+1)+($A-1)*$Cos-$Root)
			$A0 = ($A+1)-($A-1)*$Cos+$Root
			$A1 = 2*(($A-1)-($A+1)*$Cos)
			$A2 = ($A+1)-($A-1)*$Cos-$Root
	EndSwitch
	$Result[0] = $B0/$A0
	$Result[1] = $B1/$A0
	$Result[2] = $B2/$A0
	$Result[3] = $A1/$A0
	$Result[4] = $A2/$A0
	Return $Result
EndFunc

Func OpusFxResponse($Points)						; total gain in dB at $Points log-spaced frequencies from 20 Hz to 20 kHz
	Local $Filters[OpusFxBandCount()+2][5],$FilterCount = 0,$Coefficients
	Local $Graphic = $Equalizer[$CurrentSpeaker][0][4]
	For $Band = 0 To OpusFxBandCount()-1
		If $Equalizer[$CurrentSpeaker][5][$Band] <> 0 Then ContinueLoop
		Local $Type = $Equalizer[$CurrentSpeaker][4][$Band],$Kind = "peak",$Quality = Number(GUICtrlRead($Qualities[$Band]))
		If Not $Graphic Then
			Switch $Type
				Case 0
					$Kind = "peak"
				Case 4,8,14,16
					$Kind = "low"
				Case 5,9,15,17
					$Kind = "high"
				Case Else
					ContinueLoop
			EndSwitch
			If $Type = 4 Or $Type = 5 Or $Type = 8 Or $Type = 9 Then $Quality = 0.707
		EndIf
		If OpusFxGain($Band) = 0 Then ContinueLoop
		$Coefficients = OpusFxBiquad($Kind,OpusFxFrequency($Band),OpusFxGain($Band),$Quality)
		For $Index = 0 To 4
			$Filters[$FilterCount][$Index] = $Coefficients[$Index]
		Next
		$FilterCount += 1
	Next
	For $Shelf = 0 To 1									; bass and treble shortcuts
		Local $ShelfGain = $Effects[14+$Shelf][0]
		If $ShelfGain = 0 Then ContinueLoop
		$Coefficients = OpusFxBiquad($Shelf = 0 ? "low" : "high",$Effects[14+$Shelf][1] > 0 ? $Effects[14+$Shelf][1] : ($Shelf = 0 ? 100 : 6000),$ShelfGain,0.707)
		For $Index = 0 To 4
			$Filters[$FilterCount][$Index] = $Coefficients[$Index]
		Next
		$FilterCount += 1
	Next
	Local $Gains[$Points],$Rate = $SampleFrequency > 0 ? $SampleFrequency : 48000
	For $Point = 0 To $Points-1
		Local $W = 2*$Pi*20*1000^($Point/($Points-1))/$Rate,$C1 = Cos($W),$C2 = Cos(2*$W),$Total = 0
		For $Filter = 0 To $FilterCount-1
			Local $B0 = $Filters[$Filter][0],$B1 = $Filters[$Filter][1],$B2 = $Filters[$Filter][2],$A1 = $Filters[$Filter][3],$A2 = $Filters[$Filter][4]
			Local $Numerator = $B0*$B0+$B1*$B1+$B2*$B2+2*($B0*$B1+$B1*$B2)*$C1+2*$B0*$B2*$C2
			Local $Denominator = 1+$A1*$A1+$A2*$A2+2*($A1+$A1*$A2)*$C1+2*$A2*$C2
			If $Numerator > 0 And $Denominator > 0 Then $Total += 10*Log($Numerator/$Denominator)/Log(10)
		Next
		$Gains[$Point] = $Total
	Next
	Return $Gains
EndFunc

; ---- drawing -----------------------------------------------------------------------------------

Func OpusFxRoundRect($Graphics,$X,$Y,$Width,$Height,$Radius,$Color)
	Local $Path = _GDIPlus_PathCreate()
	Local $D = 2*$Radius
	_GDIPlus_PathAddArc($Path,$X,$Y,$D,$D,180,90)
	_GDIPlus_PathAddArc($Path,$X+$Width-$D,$Y,$D,$D,270,90)
	_GDIPlus_PathAddArc($Path,$X+$Width-$D,$Y+$Height-$D,$D,$D,0,90)
	_GDIPlus_PathAddArc($Path,$X,$Y+$Height-$D,$D,$D,90,90)
	_GDIPlus_PathCloseFigure($Path)
	Local $Brush = _GDIPlus_BrushCreateSolid(0xFF000000+$Color)
	_GDIPlus_GraphicsFillPath($Graphics,$Path,$Brush)
	_GDIPlus_BrushDispose($Brush)
	_GDIPlus_PathDispose($Path)
EndFunc

Func OpusFxText($Graphics,$Text,$X,$Y,$Width,$Height,$Font,$Color,$Align = 0)
	Local $Brush = _GDIPlus_BrushCreateSolid(0xFF000000+$Color)
	Local $Layout = _GDIPlus_RectFCreate($X,$Y,$Width,$Height)
	_GDIPlus_GraphicsDrawStringEx($Graphics,$Text,$OpusFxFonts[$Font],$Layout,$OpusFxFormats[$Align],$Brush)
	_GDIPlus_BrushDispose($Brush)
EndFunc

Func OpusFxPolyline($Graphics, ByRef $Points,$Pen)		; $Points[0][0] holds the count
	For $Index = 2 To $Points[0][0]
		_GDIPlus_GraphicsDrawLine($Graphics,$Points[$Index-1][0],$Points[$Index-1][1],$Points[$Index][0],$Points[$Index][1],$Pen)
	Next
EndFunc

Func OpusFxDashedLine($Graphics,$X1,$Y1,$X2,$Y2,$Color)
	Local $Pen = _GDIPlus_PenCreate(0xFF000000+$Color,1)
	_GDIPlus_PenSetDashStyle($Pen,$GDIP_DASHSTYLEDASH)
	_GDIPlus_GraphicsDrawLine($Graphics,$X1,$Y1,$X2,$Y2,$Pen)
	_GDIPlus_PenDispose($Pen)
EndFunc

Func OpusFxRedraw()
	If Not $OpusFxActive Then Return
	$OpusFxSignature = OpusFxStateSignature()
	Local $Enabled = $OnOffSwitch And Not $Muted
	Local $Accent = $Enabled ? $OpusFxAccent : 0x9A9A9A
	Local $Bitmap = _GDIPlus_BitmapCreateFromScan0($OpusFxWidth,$OpusFxHeight)
	Local $Graphics = _GDIPlus_ImageGetGraphicsContext($Bitmap)
	_GDIPlus_GraphicsSetSmoothingMode($Graphics,$GDIP_SMOOTHINGMODE_HIGHQUALITY)
	_GDIPlus_GraphicsSetTextRenderingHint($Graphics,4)
	_GDIPlus_GraphicsClear($Graphics,0xFF000000+$OpusFxWindowColor)

	; title bar: name and menu on the left; power, minimize and close on the right; a divider below
	OpusFxText($Graphics,"System Sound",$OpusFxCorner,0,140,$OpusFxTitleHeight,0,0xFFFFFF)
	Local $Pen = _GDIPlus_PenCreate(0xFFD0D0D0,2)
	_GDIPlus_PenSetLineCap($Pen,2,2,2)
	For $Line = 0 To 2
		_GDIPlus_GraphicsDrawLine($Graphics,$OpusFxMenu[0]+3,$OpusFxMenu[1]+6+6*$Line,$OpusFxMenu[0]+21,$OpusFxMenu[1]+6+6*$Line,$Pen)
	Next
	Local $MinimizeY = $OpusFxMinimize[1]+$OpusFxMinimize[3]/2
	_GDIPlus_GraphicsDrawLine($Graphics,$OpusFxMinimize[0]+6,$MinimizeY,$OpusFxMinimize[0]+$OpusFxMinimize[2]-6,$MinimizeY,$Pen)
	_GDIPlus_PenDispose($Pen)
	$Pen = _GDIPlus_PenCreate(0xFF000000+$OpusFxAccent,2)
	_GDIPlus_PenSetLineCap($Pen,2,2,2)
	_GDIPlus_GraphicsDrawLine($Graphics,$OpusFxClose[0]+6,$OpusFxClose[1]+6,$OpusFxClose[0]+$OpusFxClose[2]-6,$OpusFxClose[1]+$OpusFxClose[3]-6,$Pen)
	_GDIPlus_GraphicsDrawLine($Graphics,$OpusFxClose[0]+$OpusFxClose[2]-6,$OpusFxClose[1]+6,$OpusFxClose[0]+6,$OpusFxClose[1]+$OpusFxClose[3]-6,$Pen)
	_GDIPlus_PenDispose($Pen)
	$Pen = _GDIPlus_PenCreate(0xFF000000+($OnOffSwitch ? $OpusFxAccent : 0xD0D0D0),2.2)
	_GDIPlus_PenSetLineCap($Pen,2,2,2)
	Local $R = $OpusFxPower[2]
	_GDIPlus_GraphicsDrawArc($Graphics,$OpusFxPower[0]-$R,$OpusFxPower[1]-$R+1,2*$R,2*$R,-60,300,$Pen)
	_GDIPlus_GraphicsDrawLine($Graphics,$OpusFxPower[0],$OpusFxPower[1]-$R-1,$OpusFxPower[0],$OpusFxPower[1]-2,$Pen)
	_GDIPlus_PenDispose($Pen)
	If Not $OnOffSwitch Then OpusFxText($Graphics,OpusText("Equalizador desligado","Equalizer off"),660,0,230,$OpusFxTitleHeight,1,0x8A8A8A,2)
	$Pen = _GDIPlus_PenCreate(0xFF000000+$OpusFxPanelColor,1)
	_GDIPlus_GraphicsDrawLine($Graphics,0,$OpusFxTitleHeight,$OpusFxWidth,$OpusFxTitleHeight,$Pen)
	_GDIPlus_PenDispose($Pen)

	OpusFxRoundRect($Graphics,$OpusFxOuter[0],$OpusFxOuter[1],$OpusFxOuter[2],$OpusFxOuter[3],8,$OpusFxOuterColor)
	OpusFxRoundRect($Graphics,40,$OpusFxPickerY,470,40,6,$SkinBoxColor)		; behind the pickers while they repaint
	OpusFxRoundRect($Graphics,530,$OpusFxPickerY,470,40,6,$SkinBoxColor)

	; visualizer: 4 px bars of the response, up for a boost and down for a cut; a dashed line when flat
	OpusFxRoundRect($Graphics,$OpusFxCurve[0],$OpusFxCurve[1],$OpusFxCurve[2],$OpusFxCurve[3],8,$OpusFxPanelColor)
	Local $Range = OpusFxRange(),$Light = OpusFxBlend($Accent,0xFFFFFF,0.45)
	Local $CurveMid = $OpusFxCurve[1]+$OpusFxCurve[3]/2,$CurveHalf = $OpusFxCurve[3]/2-12
	Local Const $Bars = 96
	Local $Gains = OpusFxResponse($Bars),$BarStep = ($OpusFxCurve[2]-40)/($Bars-1)
	Local $Up = _GDIPlus_LineBrushCreate(0,$CurveMid-$CurveHalf,0,$CurveMid+1,0xFF000000+$Accent,0xFF000000+$Light,1)
	Local $Down = _GDIPlus_LineBrushCreate(0,$CurveMid-1,0,$CurveMid+$CurveHalf,0xFF000000+$Light,0xFF000000+$Accent,1)
	For $Bar = 0 To $Bars-1
		Local $BarX = $OpusFxCurve[0]+20+$Bar*$BarStep-2,$BarHeight = Max(1.5,Clamp(Abs($Gains[$Bar])/$Range,0,1)*$CurveHalf)
		If $Gains[$Bar] >= 0 Then
			_GDIPlus_GraphicsFillRect($Graphics,$BarX,$CurveMid-$BarHeight,4,$BarHeight,$Up)
		Else
			_GDIPlus_GraphicsFillRect($Graphics,$BarX,$CurveMid,4,$BarHeight,$Down)
		EndIf
	Next
	_GDIPlus_BrushDispose($Down)
	_GDIPlus_BrushDispose($Up)

	; band editor: dashed slider tracks, a thin line through the thumbs with a fading fill, labels and knobs
	OpusFxRoundRect($Graphics,$OpusFxBands[0],$OpusFxBands[1],$OpusFxBands[2],$OpusFxBands[3],8,$OpusFxPanelColor)
	Local $Count = OpusFxBandCount(),$Nodes[$Count+1][2],$Column = OpusFxColumn(),$Knobs = OpusFxKnobs()
	Local $Top = $OpusFxSliderTop,$Bottom = $OpusFxSliderTop+OpusFxSliderHeight(),$Zero = OpusFxZero(),$Span = OpusFxSpan(),$LabelY = OpusFxLabelY()
	$Nodes[0][0] = $Count
	Local $Track = _GDIPlus_LineBrushCreate(0,$Top,0,$Bottom,0x66000000+$Accent,0x66F3F3F3,1)
	$Pen = _GDIPlus_PenCreate2($Track,1)
	_GDIPlus_PenSetDashStyle($Pen,$GDIP_DASHSTYLECUSTOM)
	Local $Dashes = DllStructCreate("float[2]")
	DllStructSetData($Dashes,1,5,1)
	DllStructSetData($Dashes,1,2,2)
	DllCall($__g_hGDIPDll,"int","GdipSetPenDashArray","handle",$Pen,"struct*",$Dashes,"int",2)
	For $Band = 0 To $Count-1
		$Nodes[$Band+1][0] = OpusFxBandX($Band)
		$Nodes[$Band+1][1] = $Zero-Clamp(OpusFxGain($Band)/$Range,-1,1)*$Span
		_GDIPlus_GraphicsDrawLine($Graphics,$Nodes[$Band+1][0],$Top,$Nodes[$Band+1][0],$Bottom,$Pen)
	Next
	_GDIPlus_PenDispose($Pen)
	_GDIPlus_BrushDispose($Track)
	If $Count > 0 Then
		Local $Path = _GDIPlus_PathCreate(),$Outline[$Count+3][2]
		$Outline[0][0] = $Count+2
		For $Band = 1 To $Count
			$Outline[$Band][0] = $Nodes[$Band][0]
			$Outline[$Band][1] = $Nodes[$Band][1]
		Next
		$Outline[$Count+1][0] = $Nodes[$Count][0]
		$Outline[$Count+1][1] = $Bottom-$OpusFxThumb
		$Outline[$Count+2][0] = $Nodes[1][0]
		$Outline[$Count+2][1] = $Bottom-$OpusFxThumb
		_GDIPlus_PathAddPolygon($Path,$Outline)
		Local $Fade = _GDIPlus_LineBrushCreate(0,$Top,0,$Bottom+1,0x57000000+$Accent,0x00000000+$Accent,1)
		_GDIPlus_GraphicsFillPath($Graphics,$Path,$Fade)
		_GDIPlus_BrushDispose($Fade)
		_GDIPlus_PathDispose($Path)
		$Pen = _GDIPlus_PenCreate(0xFF000000+$Accent,1)
		If $Count > 1 Then OpusFxPolyline($Graphics,$Nodes,$Pen)
		_GDIPlus_PenDispose($Pen)
	EndIf
	Local $Fill = _GDIPlus_BrushCreateSolid(0xFF000000+$Accent),$Glow = _GDIPlus_BrushCreateSolid(0x2E000000+$Accent),$Focus = _GDIPlus_BrushCreateSolid(0x1A000000+$Accent)
	For $Band = 0 To $Count-1
		Local $BandX = $Nodes[$Band+1][0],$NodeY = $Nodes[$Band+1][1],$Gain = OpusFxGain($Band)
		If $OpusFxDrag <> "" And $OpusFxDragIndex = $Band Then
			Local $FocusPath = _GDIPlus_PathCreate()
			_GDIPlus_PathAddArc($FocusPath,$BandX-16,$Top-8,32,32,180,180)
			_GDIPlus_PathAddArc($FocusPath,$BandX-16,$Bottom-24,32,32,0,180)
			_GDIPlus_PathCloseFigure($FocusPath)
			_GDIPlus_GraphicsFillPath($Graphics,$FocusPath,$Focus)
			_GDIPlus_PathDispose($FocusPath)
		EndIf
		_GDIPlus_GraphicsFillEllipse($Graphics,$BandX-$OpusFxThumb-4,$NodeY-$OpusFxThumb-2,2*$OpusFxThumb+8,2*$OpusFxThumb+8,$Glow)
		_GDIPlus_GraphicsFillEllipse($Graphics,$BandX-$OpusFxThumb,$NodeY-$OpusFxThumb,2*$OpusFxThumb,2*$OpusFxThumb,$Fill)
		OpusFxText($Graphics,OpusFxGainText($Gain),$BandX-$Column/2,$NodeY-3*$OpusFxThumb-6,$Column,13,2,0xB1B1B1,1)
		Local $Label = OpusFxFrequencyText(OpusFxFrequency($Band))
		If Not $Knobs Then $Label = StringReplace($Label," ",@CRLF)
		OpusFxText($Graphics,$Label,$BandX-$Column/2,$LabelY,$Column,$Knobs ? 13 : 26,2,0xB1B1B1,1)
		If $Knobs Then OpusFxKnob($Graphics,$BandX,$LabelY+13+4+18,Log(Clamp(OpusFxFrequency($Band),20,20000)/20)/Log(1000),$Accent)
	Next
	_GDIPlus_BrushDispose($Focus)
	_GDIPlus_BrushDispose($Glow)
	_GDIPlus_BrushDispose($Fill)

	_GDIPlus_GraphicsDispose($Graphics)
	Local $Handle = _GDIPlus_BitmapCreateHBITMAPFromBitmap($Bitmap)
	_GDIPlus_BitmapDispose($Bitmap)
	Local $Previous = GUICtrlSendMsg($OpusFxPic,$STM_SETIMAGE,$IMAGE_BITMAP,$Handle)
	If $Previous Then _WinAPI_DeleteObject($Previous)
	If GUICtrlSendMsg($OpusFxPic,$STM_GETIMAGE,$IMAGE_BITMAP,0) <> $Handle Then _WinAPI_DeleteObject($Handle)
EndFunc

Func OpusFxKnob($Graphics,$X,$Y,$Ratio,$Accent)		; 300 degree arc of 5 px with a round thumb at the value
	Local Const $Radius = 13.5,$Start = 120,$Sweep = 300
	Local $Pen = _GDIPlus_PenCreate(0x33000000+$Accent,5)
	_GDIPlus_PenSetLineCap($Pen,2,2,2)
	_GDIPlus_GraphicsDrawArc($Graphics,$X-$Radius,$Y-$Radius,2*$Radius,2*$Radius,$Start,$Sweep,$Pen)
	_GDIPlus_PenDispose($Pen)
	Local $Angle = $Sweep*Clamp($Ratio,0,1)
	If $Angle >= 1 Then
		$Pen = _GDIPlus_PenCreate(0xFF000000+$Accent,5)
		_GDIPlus_PenSetLineCap($Pen,2,2,2)
		_GDIPlus_GraphicsDrawArc($Graphics,$X-$Radius,$Y-$Radius,2*$Radius,2*$Radius,$Start,$Angle,$Pen)
		_GDIPlus_PenDispose($Pen)
	EndIf
	Local $Radians = ($Start+$Angle)*$Pi/180,$Brush = _GDIPlus_BrushCreateSolid(0xFF000000+$Accent)
	_GDIPlus_GraphicsFillEllipse($Graphics,$X+Cos($Radians)*$Radius-5,$Y+Sin($Radians)*$Radius-5,10,10,$Brush)
	_GDIPlus_BrushDispose($Brush)
EndFunc

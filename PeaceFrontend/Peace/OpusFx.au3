; System Sound simple mode: one window drawn with GDI+ (header, preset and device pickers,
; response curve, effects panel and band editor). The legacy controls of the main window stay
; alive off screen and keep holding the values, so writing the configuration is unchanged.
#include-once

Global Const $OpusFxWidth = 1040,$OpusFxHeight = 560
Global Const $OpusFxAccent = 0x3FB6FF				; System Sound accent color (RGB); change it only here
Global Const $OpusFxWindowColor = 0x181818,$OpusFxOuterColor = 0x131313,$OpusFxPanelColor = 0x0F0F0F
; layout
Global Const $OpusFxCurve[4] = [40,132,960,120]			; x, y, width, height
Global Const $OpusFxEffects[4] = [40,268,169,256]
Global Const $OpusFxBands[4] = [226,268,774,256]
Global Const $OpusFxBandLeft = 277,$OpusFxBandRight = 943,$OpusFxZeroY = 375,$OpusFxSpan = 74
Global Const $OpusFxLabelY = 468,$OpusFxKnobY = 502,$OpusFxKnobRadius = 12
Global Const $OpusFxTrackLeft = 55,$OpusFxTrackRight = 194,$OpusFxRowY = 290,$OpusFxRowStep = 56
Global Const $OpusFxPower[3] = [1000,26,11]				; center x, center y, radius
Global Const $OpusFxMenu[4] = [146,12,30,28]
; effect rows: preamp, bass, treble, balance
Global Const $OpusFxEffectMin[4] = [-20,-20,-20,-0.5],$OpusFxEffectMax[4] = [20,20,20,0.5]

Global $OpusFxActive = False,$OpusFxPic = 0,$OpusFxMenuAnchor = 0,$OpusFxSignature = "",$OpusFxCheckTimer = 0
Global $OpusFxDrag = "",$OpusFxDragIndex = -1,$OpusFxDragY = 0,$OpusFxDragValue = 0,$OpusFxDragRange = 12
Global $OpusFxWriteTimer = 0,$OpusFxPending = False,$OpusFxPrimary = False,$OpusFxSecondary = False,$OpusFxGuard = 0,$OpusFxCombos[0],$OpusFxLastPress = 0
Global $OpusFxFamily = 0,$OpusFxFonts[4],$OpusFxFormats[3]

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
	$OpusFxMenuAnchor = GUICtrlCreateLabel("",$OpusFxMenu[0],$OpusFxMenu[1],$OpusFxMenu[2],$OpusFxMenu[3])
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
	GUICtrlSetPos($Combo,$X,72,$Width,320)
	GUICtrlSetFont($Combo,10.5)
	Local $Handle = GUICtrlGetHandle($Combo)
	_SendMessage($Handle,$CB_SETITEMHEIGHT,-1,34)
	_SendMessage($Handle,$CB_SETITEMHEIGHT,0,26)
EndFunc

; ---- state -------------------------------------------------------------------------------------

Func OpusFxBandCount()
	Return $dBSlidersMax
EndFunc

Func OpusFxBandX($Band)
	Local $Count = OpusFxBandCount()
	If $Count < 2 Then Return Round(($OpusFxBandLeft+$OpusFxBandRight)/2)
	Return Round($OpusFxBandLeft+$Band*($OpusFxBandRight-$OpusFxBandLeft)/($Count-1))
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

Func OpusFxEffect($Row)
	Switch $Row
		Case 0
			Return Number(GUICtrlRead($PreAmp))
		Case 1
			Return $Effects[14][0]
		Case 2
			Return $Effects[15][0]
		Case Else
			Return $Effects[2][0]
	EndSwitch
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

Func OpusFxSetEffect($Row,$Value)
	$Value = Clamp($Value,$OpusFxEffectMin[$Row],$OpusFxEffectMax[$Row])
	Switch $Row
		Case 0
			$Value = Clamp($dBSnapValue*Round($Value/$dBSnapValue),-$dBPreAmpLimit,$dBPreAmpLimit)
			If $Value = OpusFxEffect(0) Then Return False
			GUICtrlSetData($PreAmp,$Value)
			GUICtrlSetData($PreAmpSlider,$Value*$dBMultiplier)
			If $CurrentSpeaker = 0 Then SetPreAmpsOnGUIs($Value)
		Case 1,2
			$Value = Round($Value*2)/2
			Local $Index = $Row = 1 ? 14 : 15
			If $Value = $Effects[$Index][0] Then Return False
			$Effects[$Index][0] = $Value
			GUICtrlSetData($Row = 1 ? $BassSlider : $TrebleSlider,$Value*$dBMultiplier)
			GUICtrlSetData($Row = 1 ? $Bass : $Treble,$Value)
			If $GUIEffects <> -1 Then
				RotaryKnobSetValue($Row = 1 ? $KnobBassGain : $KnobTrebleGain,$Value)
				RotaryKnobEnable($Row = 1 ? $KnobBassFrequency : $KnobTrebleFrequency,$Value <> 0)
				If $Row = 1 Then SwitchKnobEnable($SwitchSubwoofer,$Value <> 0)
			EndIf
			SetEffectsButtons()
		Case Else
			$Value = Round($Value*100)/100
			If $Value = $Effects[2][0] Then Return False
			$Effects[2][0] = $Value
			GUICtrlSetData($BalanceSlider,$Value*200)
			GUICtrlSetData($Balance,$Value*2)
			If $GUIEffects <> -1 Then
				RotaryKnobSetValue($KnobBalanceStereo,2*$Value)
				RotaryKnobEnable($KnobBalanceAmp,$Value <> 0)
			EndIf
			SetEffectsButtons()
	EndSwitch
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
		If $PrimaryPressed And $X >= $OpusFxMenu[0] And $X <= $OpusFxMenu[0]+$OpusFxMenu[2] And $Y >= $OpusFxMenu[1] And $Y <= $OpusFxMenu[1]+$OpusFxMenu[3] Then Return 2
		If OpusFxHit($X,$Y) Then
			If $SecondaryPressed Then						; right click resets the control under the mouse
				Local $Changed = False
				Switch $OpusFxDrag
					Case "gain"
						$Changed = OpusFxSetGain($OpusFxDragIndex,0)
					Case "fx"
						$Changed = OpusFxSetEffect($OpusFxDragIndex,0)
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
	Local $Count = OpusFxBandCount(),$Half = $Count > 1 ? ($OpusFxBandRight-$OpusFxBandLeft)/($Count-1)/2 : 30
	If $X >= $OpusFxBands[0] And $X <= $OpusFxBands[0]+$OpusFxBands[2] Then
		For $Band = 0 To $Count-1
			If Abs($X-OpusFxBandX($Band)) > Max($Half,8) Then ContinueLoop
			If Abs($Y-$OpusFxKnobY) <= $OpusFxKnobRadius+6 Then
				$OpusFxDrag = "freq"
			ElseIf $Y >= $OpusFxZeroY-$OpusFxSpan-16 And $Y <= $OpusFxZeroY+$OpusFxSpan+12 Then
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
	ElseIf $X >= $OpusFxTrackLeft-10 And $X <= $OpusFxTrackRight+10 Then
		For $Row = 0 To 3
			If Abs($Y-($OpusFxRowY+$OpusFxRowStep*$Row+22)) > 12 Then ContinueLoop
			$OpusFxDrag = "fx"
			$OpusFxDragIndex = $Row
			Return True
		Next
	EndIf
	Return False
EndFunc

Func OpusFxDragTo($X,$Y)
	Local $Band = $OpusFxDragIndex,$Changed = False
	Switch $OpusFxDrag
		Case "gain"
			$Changed = OpusFxSetGain($Band,($OpusFxZeroY-Clamp($Y,$OpusFxZeroY-$OpusFxSpan,$OpusFxZeroY+$OpusFxSpan))*$OpusFxDragRange/$OpusFxSpan)
			ToolTip(OpusFxFrequencyText(OpusFxFrequency($Band)) & ": " & OpusFxGainText(OpusFxGain($Band)) & " dB")
		Case "freq"										; vertical drag, 300 px cover 20 Hz to 20 kHz
			Local $Position = Log($OpusFxDragValue/20)/Log(1000)+($OpusFxDragY-$Y)/300
			$Changed = OpusFxSetFrequency($Band,20*1000^Clamp($Position,0,1))
			ToolTip(OpusText("Frequ" & ChrW(234) & "ncia: ","Frequency: ") & OpusFxFrequencyText(OpusFxFrequency($Band)))
		Case "fx"
			Local $Row = $OpusFxDragIndex
			Local $Ratio = Clamp(($X-$OpusFxTrackLeft)/($OpusFxTrackRight-$OpusFxTrackLeft),0,1)
			$Changed = OpusFxSetEffect($Row,$OpusFxEffectMin[$Row]+$Ratio*($OpusFxEffectMax[$Row]-$OpusFxEffectMin[$Row]))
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

Func OpusFxEffectText($Row,$Value)
	If $Row = 3 Then
		If Abs($Value) < 0.005 Then Return OpusText("Centro","Center")
		Return ($Value < 0 ? OpusText("E ","L ") : OpusText("D ","R ")) & Round(Abs($Value)*200) & "%"
	EndIf
	Return OpusFxGainText($Value) & " dB"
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

Func OpusFxFillUnder($Graphics, ByRef $Points,$Count,$BaseY,$Top,$Color)	; translucent gradient under a line
	Local $Path = _GDIPlus_PathCreate()
	Local $Outline[$Count+3][2]
	$Outline[0][0] = $Count+2
	For $Index = 1 To $Count
		$Outline[$Index][0] = $Points[$Index][0]
		$Outline[$Index][1] = $Points[$Index][1]
	Next
	$Outline[$Count+1][0] = $Points[$Count][0]
	$Outline[$Count+1][1] = $BaseY
	$Outline[$Count+2][0] = $Points[1][0]
	$Outline[$Count+2][1] = $BaseY
	_GDIPlus_PathAddPolygon($Path,$Outline)
	Local $Brush = _GDIPlus_LineBrushCreate(0,$Top,0,$BaseY+1,0x66000000+$Color,0x00000000+$Color,1)
	_GDIPlus_GraphicsFillPath($Graphics,$Path,$Brush)
	_GDIPlus_BrushDispose($Brush)
	_GDIPlus_PathDispose($Path)
EndFunc

Func OpusFxRedraw()
	If Not $OpusFxActive Then Return
	$OpusFxSignature = OpusFxStateSignature()
	Local $Enabled = $OnOffSwitch And Not $Muted
	Local $Accent = $Enabled ? $OpusFxAccent : 0x9A9A9A,$Dim = $Enabled ? 0x2B3A44 : 0x333333
	Local $Bitmap = _GDIPlus_BitmapCreateFromScan0($OpusFxWidth,$OpusFxHeight)
	Local $Graphics = _GDIPlus_ImageGetGraphicsContext($Bitmap)
	_GDIPlus_GraphicsSetSmoothingMode($Graphics,$GDIP_SMOOTHINGMODE_HIGHQUALITY)
	_GDIPlus_GraphicsSetTextRenderingHint($Graphics,4)
	_GDIPlus_GraphicsClear($Graphics,0xFF000000+$OpusFxWindowColor)

	; header: name, menu and power
	OpusFxText($Graphics,"System Sound",20,10,130,32,0,0xFFFFFF)
	Local $Pen = _GDIPlus_PenCreate(0xFFD0D0D0,2)
	For $Line = 0 To 2
		_GDIPlus_GraphicsDrawLine($Graphics,$OpusFxMenu[0]+6,$OpusFxMenu[1]+8+6*$Line,$OpusFxMenu[0]+24,$OpusFxMenu[1]+8+6*$Line,$Pen)
	Next
	_GDIPlus_PenDispose($Pen)
	$Pen = _GDIPlus_PenCreate(0xFF000000+($OnOffSwitch ? $OpusFxAccent : 0x8A8A8A),2.2)
	_GDIPlus_PenSetLineCap($Pen,2,2,2)
	Local $R = $OpusFxPower[2]
	_GDIPlus_GraphicsDrawArc($Graphics,$OpusFxPower[0]-$R,$OpusFxPower[1]-$R+1,2*$R,2*$R,-60,300,$Pen)
	_GDIPlus_GraphicsDrawLine($Graphics,$OpusFxPower[0],$OpusFxPower[1]-$R-1,$OpusFxPower[0],$OpusFxPower[1]-2,$Pen)
	_GDIPlus_PenDispose($Pen)
	If Not $OnOffSwitch Then OpusFxText($Graphics,OpusText("Equalizador desligado","Equalizer off"),760,10,220,32,1,0x8A8A8A,2)

	OpusFxRoundRect($Graphics,20,52,1000,492,8,$OpusFxOuterColor)
	OpusFxRoundRect($Graphics,40,72,469,40,6,$SkinBoxColor)			; behind the pickers while they repaint
	OpusFxRoundRect($Graphics,529,72,471,40,6,$SkinBoxColor)

	; response curve
	OpusFxRoundRect($Graphics,$OpusFxCurve[0],$OpusFxCurve[1],$OpusFxCurve[2],$OpusFxCurve[3],6,$OpusFxPanelColor)
	Local $Range = OpusFxRange()
	Local $CurveMid = $OpusFxCurve[1]+$OpusFxCurve[3]/2,$CurveHalf = $OpusFxCurve[3]/2-14
	OpusFxDashedLine($Graphics,$OpusFxCurve[0]+20,$CurveMid,$OpusFxCurve[0]+$OpusFxCurve[2]-20,$CurveMid,0x3A3A3A)
	Local Const $Points = 160
	Local $Gains = OpusFxResponse($Points),$Curve[$Points+1][2]
	$Curve[0][0] = $Points
	For $Point = 0 To $Points-1
		$Curve[$Point+1][0] = $OpusFxCurve[0]+20+$Point*($OpusFxCurve[2]-40)/($Points-1)
		$Curve[$Point+1][1] = $CurveMid-Clamp($Gains[$Point]/$Range,-1,1)*$CurveHalf
	Next
	OpusFxFillUnder($Graphics,$Curve,$Points,$CurveMid,$CurveMid-$CurveHalf,$Accent)
	$Pen = _GDIPlus_PenCreate(0xFF000000+$Accent,2)
	OpusFxPolyline($Graphics,$Curve,$Pen)
	_GDIPlus_PenDispose($Pen)
	OpusFxText($Graphics,"+" & $Range & " dB",$OpusFxCurve[0]+$OpusFxCurve[2]-90,$OpusFxCurve[1]+4,82,16,2,0x6A6A6A,2)
	OpusFxText($Graphics,ChrW(8722) & $Range & " dB",$OpusFxCurve[0]+$OpusFxCurve[2]-90,$OpusFxCurve[1]+$OpusFxCurve[3]-20,82,16,2,0x6A6A6A,2)

	; effects panel
	OpusFxRoundRect($Graphics,$OpusFxEffects[0],$OpusFxEffects[1],$OpusFxEffects[2],$OpusFxEffects[3],6,$OpusFxPanelColor)
	Local $Names[4] = [OpusText("Pr" & ChrW(233) & "-amplificador","Preamp"),OpusText("Graves","Bass"),OpusText("Agudos","Treble"),OpusText("Balan" & ChrW(231) & "o","Balance")]
	For $Row = 0 To 3
		Local $RowY = $OpusFxRowY+$OpusFxRowStep*$Row,$Value = OpusFxEffect($Row)
		OpusFxText($Graphics,$Names[$Row],$OpusFxTrackLeft-2,$RowY,90,16,2,0xD8D8D8)
		OpusFxText($Graphics,OpusFxEffectText($Row,$Value),$OpusFxTrackLeft+60,$RowY,$OpusFxTrackRight-$OpusFxTrackLeft-58,16,3,$Value = 0 ? 0x8A8A8A : 0xFFFFFF,2)
		OpusFxSlider($Graphics,$RowY+22,($Value-$OpusFxEffectMin[$Row])/($OpusFxEffectMax[$Row]-$OpusFxEffectMin[$Row]),$Accent,$Dim)
	Next

	; band editor
	OpusFxRoundRect($Graphics,$OpusFxBands[0],$OpusFxBands[1],$OpusFxBands[2],$OpusFxBands[3],6,$OpusFxPanelColor)
	Local $Count = OpusFxBandCount(),$Nodes[$Count+1][2]
	$Nodes[0][0] = $Count
	For $Band = 0 To $Count-1
		Local $BandX = OpusFxBandX($Band)
		OpusFxDashedLine($Graphics,$BandX,$OpusFxZeroY-$OpusFxSpan,$BandX,$OpusFxZeroY+$OpusFxSpan,0x2E2E2E)
		$Nodes[$Band+1][0] = $BandX
		$Nodes[$Band+1][1] = $OpusFxZeroY-Clamp(OpusFxGain($Band)/$Range,-1,1)*$OpusFxSpan
	Next
	OpusFxDashedLine($Graphics,$OpusFxBands[0]+20,$OpusFxZeroY,$OpusFxBands[0]+$OpusFxBands[2]-20,$OpusFxZeroY,0x262626)
	If $Count > 0 Then
		OpusFxFillUnder($Graphics,$Nodes,$Count,$OpusFxZeroY+$OpusFxSpan,$OpusFxZeroY-$OpusFxSpan,$Accent)
		$Pen = _GDIPlus_PenCreate(0xFF000000+$Accent,2)
		If $Count > 1 Then OpusFxPolyline($Graphics,$Nodes,$Pen)
		_GDIPlus_PenDispose($Pen)
	EndIf
	Local $Small = $Count > 16,$Ring = _GDIPlus_PenCreate(0xFF000000+$Accent,2.5),$Hole = _GDIPlus_BrushCreateSolid(0xFF000000)
	Local $Step = $Count > 1 ? ($OpusFxBandRight-$OpusFxBandLeft)/($Count-1) : 60,$NodeRadius = $Small ? 5 : 7
	Local $KnobRadius = Min($OpusFxKnobRadius,Floor($Step/2)-3)
	For $Band = 0 To $Count-1
		$BandX = $Nodes[$Band+1][0]
		Local $NodeY = $Nodes[$Band+1][1],$Gain = OpusFxGain($Band)
		Local $Active = $OpusFxDrag <> "" And $OpusFxDragIndex = $Band
		_GDIPlus_GraphicsFillEllipse($Graphics,$BandX-$NodeRadius,$NodeY-$NodeRadius,2*$NodeRadius,2*$NodeRadius,$Hole)
		_GDIPlus_GraphicsDrawEllipse($Graphics,$BandX-$NodeRadius,$NodeY-$NodeRadius,2*$NodeRadius,2*$NodeRadius,$Ring)
		If $Active Then
			Local $Dot = _GDIPlus_BrushCreateSolid(0xFF000000+$Accent)
			_GDIPlus_GraphicsFillEllipse($Graphics,$BandX-3,$NodeY-3,6,6,$Dot)
			_GDIPlus_BrushDispose($Dot)
		EndIf
		If Not $Small Or $Active Then OpusFxText($Graphics,OpusFxGainText($Gain),$BandX-30,$NodeY-$NodeRadius-20,60,16,2,$Gain = 0 ? 0x9A9A9A : 0xFFFFFF,1)
		Local $Label = OpusFxFrequencyText(OpusFxFrequency($Band))
		If $Small Then $Label = StringReplace(StringReplace($Label," kHz","k")," Hz","")
		OpusFxText($Graphics,$Label,$BandX-$Step/2-6,$OpusFxLabelY,$Step+12,16,2,0xA8A8A8,1)
		OpusFxKnob($Graphics,$BandX,$OpusFxKnobY,$KnobRadius,Log(Clamp(OpusFxFrequency($Band),20,20000)/20)/Log(1000),$Accent,$Dim)
	Next
	_GDIPlus_BrushDispose($Hole)
	_GDIPlus_PenDispose($Ring)

	_GDIPlus_GraphicsDispose($Graphics)
	Local $Handle = _GDIPlus_BitmapCreateHBITMAPFromBitmap($Bitmap)
	_GDIPlus_BitmapDispose($Bitmap)
	Local $Previous = GUICtrlSendMsg($OpusFxPic,$STM_SETIMAGE,$IMAGE_BITMAP,$Handle)
	If $Previous Then _WinAPI_DeleteObject($Previous)
	If GUICtrlSendMsg($OpusFxPic,$STM_GETIMAGE,$IMAGE_BITMAP,0) <> $Handle Then _WinAPI_DeleteObject($Handle)
EndFunc

Func OpusFxSlider($Graphics,$Y,$Ratio,$Accent,$Dim)	; bipolar effect slider: rail, fill from the center, round thumb
	Local $Left = $OpusFxTrackLeft,$Right = $OpusFxTrackRight,$Center = ($Left+$Right)/2
	Local $ThumbX = $Left+Clamp($Ratio,0,1)*($Right-$Left)
	Local $Pen = _GDIPlus_PenCreate(0xFF000000+$Dim,3)
	_GDIPlus_PenSetLineCap($Pen,2,2,2)
	_GDIPlus_GraphicsDrawLine($Graphics,$Left,$Y,$Right,$Y,$Pen)
	_GDIPlus_PenDispose($Pen)
	If Abs($ThumbX-$Center) >= 1 Then
		$Pen = _GDIPlus_PenCreate(0xFF000000+$Accent,3)
		_GDIPlus_GraphicsDrawLine($Graphics,$Center,$Y,$ThumbX,$Y,$Pen)
		_GDIPlus_PenDispose($Pen)
	EndIf
	Local $Tick = _GDIPlus_BrushCreateSolid(0xFF5A5A5A)
	_GDIPlus_GraphicsFillRect($Graphics,$Center-0.5,$Y-5,1,10,$Tick)
	_GDIPlus_BrushDispose($Tick)
	Local $Hole = _GDIPlus_BrushCreateSolid(0xFF000000),$Ring = _GDIPlus_PenCreate(0xFF000000+$Accent,2.5)
	_GDIPlus_GraphicsFillEllipse($Graphics,$ThumbX-6,$Y-6,12,12,$Hole)
	_GDIPlus_GraphicsDrawEllipse($Graphics,$ThumbX-6,$Y-6,12,12,$Ring)
	_GDIPlus_PenDispose($Ring)
	_GDIPlus_BrushDispose($Hole)
EndFunc

Func OpusFxKnob($Graphics,$X,$Y,$Radius,$Ratio,$Accent,$Dim)	; 270 degree arc knob with a pointer
	If $Radius < 5 Then $Radius = 5
	Local $Pen = _GDIPlus_PenCreate(0xFF000000+$Dim,3)
	_GDIPlus_PenSetLineCap($Pen,2,2,2)
	_GDIPlus_GraphicsDrawArc($Graphics,$X-$Radius,$Y-$Radius,2*$Radius,2*$Radius,135,270,$Pen)
	_GDIPlus_PenDispose($Pen)
	Local $Sweep = 270*Clamp($Ratio,0,1)
	$Pen = _GDIPlus_PenCreate(0xFF000000+$Accent,3)
	_GDIPlus_PenSetLineCap($Pen,2,2,2)
	If $Sweep >= 1 Then _GDIPlus_GraphicsDrawArc($Graphics,$X-$Radius,$Y-$Radius,2*$Radius,2*$Radius,135,$Sweep,$Pen)
	Local $Angle = (135+$Sweep)*$Pi/180
	_GDIPlus_GraphicsDrawLine($Graphics,$X+Cos($Angle)*($Radius-7),$Y+Sin($Angle)*($Radius-7),$X+Cos($Angle)*($Radius-2),$Y+Sin($Angle)*($Radius-2),$Pen)
	_GDIPlus_PenDispose($Pen)
EndFunc

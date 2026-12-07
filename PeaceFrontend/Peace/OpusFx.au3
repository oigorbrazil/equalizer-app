; System Sound simple mode: one borderless window drawn with GDI+ (title bar, preset and device pickers,
; response visualizer and band editor) laid out with the FxSound window measures. The legacy controls of the main window stay
; alive off screen and keep holding the values, so writing the configuration is unchanged.
#include-once

; window: title bar of 56 px and a divider, content of 511 px, bottom margin of 21 px (the corner radius)
Global Const $OpusFxWidth = 1040,$OpusFxHeight = 602,$OpusFxTitleHeight = 56,$OpusFxCorner = 21
Global Const $OpusFxDefaultAccent = 0x3FB6FF			; default accent color (RGB); the user picks another in the menu
Global $OpusFxAccent = $OpusFxDefaultAccent
Global Const $OpusFxWindowColor = 0x181818,$OpusFxOuterColor = 0x131313,$OpusFxPanelColor = 0x0F0F0F
; layout (x, y, width, height)
Global Const $OpusFxOuter[4] = [20,73,1000,500]
Global Const $OpusFxPickerY = 89
Global Const $OpusFxCurve[4] = [40,149,960,120]
Global Const $OpusFxBands[4] = [40,285,960,270]
; band columns: a 52 px scale on the left, a dashed slider of 150 px (thumb radius 8) for the gain of +/- $dBLimit,
; then the Peace fields of each band in four rows: frequency, gain, quality (Q) and filter type
Global Const $OpusFxScale = 52,$OpusFxColumnMargin = 16,$OpusFxSliderTop = 297,$OpusFxSliderHeight = 150,$OpusFxThumb = 8
Global Const $OpusFxRowTop = 459,$OpusFxRowHeight = 23,$OpusFxBoxHeight = 19
; title bar buttons: menu after the name on the left; power, minimize and close on the right
Global Const $OpusFxMenu[4] = [160,16,24,24]
Global Const $OpusFxPower[3] = [917,28,10]				; center x, center y, radius
Global Const $OpusFxMinimize[4] = [949,15,26,26]
Global Const $OpusFxClose[4] = [995,16,24,24]

Global $OpusFxActive = False,$OpusFxPic = 0,$OpusFxMenuAnchor = 0,$OpusFxSignature = "",$OpusFxCheckTimer = 0
Global $OpusFxDrag = "",$OpusFxDragIndex = -1,$OpusFxDragY = 0,$OpusFxDragValue = 0,$OpusFxDragRange = 12
Global $OpusFxWriteTimer = 0,$OpusFxPending = False,$OpusFxPrimary = False,$OpusFxSecondary = False,$OpusFxGuard = 0,$OpusFxCombos[0],$OpusFxLastPress = 0
Global $OpusFxFamily = 0,$OpusFxFonts[4],$OpusFxFormats[3]
Global $OpusFxEdit = 0,$OpusFxEditRow = -1,$OpusFxEditBand = -1,$OpusFxEditEsc = 1,$OpusFxFilterBand = -1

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
	OpusFxEndEdit(False)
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

Func OpusFxPickAccent($Window)							; settings: choose the accent color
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
	Return ($OpusFxBands[2]-$OpusFxScale-$OpusFxColumnMargin)/Max(OpusFxBandCount(),1)
EndFunc

Func OpusFxBandX($Band)
	Return $OpusFxBands[0]+$OpusFxScale+OpusFxColumn()*($Band+0.5)
EndFunc

Func OpusFxZero()										; y of 0 dB on the band sliders
	Return $OpusFxSliderTop+$OpusFxSliderHeight/2
EndFunc

Func OpusFxSpan()										; thumb travel from 0 dB to the top
	Return $OpusFxSliderHeight/2-$OpusFxThumb
EndFunc

Func OpusFxBox($Row,$Band)								; value box of a field row: x, y, width, height
	Local $Box[4],$Width = Min(OpusFxColumn()-4,64)
	$Box[0] = OpusFxBandX($Band)-$Width/2
	$Box[1] = $OpusFxRowTop+$Row*$OpusFxRowHeight
	$Box[2] = $Width
	$Box[3] = $OpusFxBoxHeight
	Return $Box
EndFunc

Func OpusFxGraphic()									; graphic equalizer: the bands have no type or quality
	Return $Equalizer[$CurrentSpeaker][0][4] <> 0
EndFunc

Func OpusFxBandOff($Band)
	Return $Equalizer[$CurrentSpeaker][5][$Band] <> 0
EndFunc

Func OpusFxHasGain($Band)								; the filter type uses the gain
	If OpusFxGraphic() Then Return True
	Return $FilterTypes[$Equalizer[$CurrentSpeaker][4][$Band]][1]
EndFunc

Func OpusFxHasQuality($Band)							; the filter type uses the quality
	If OpusFxGraphic() Then Return False
	Return $FilterTypes[$Equalizer[$CurrentSpeaker][4][$Band]][2]
EndFunc

Func OpusFxQuality($Band)
	Return Number(GUICtrlRead($Qualities[$Band]))
EndFunc

Func OpusFxGain($Band)
	Return Number(GUICtrlRead($dBValues[$Band]))
EndFunc

Func OpusFxFrequency($Band)
	Return Number(GUICtrlRead($Frequencies[$Band]))
EndFunc

Func OpusFxRange()										; visible gain range of the visualizer (the band sliders always show +/- $dBLimit)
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

Func OpusFxSetFrequency($Band,$Frequency,$Exact = False)	; $Exact keeps a typed value (two decimals) instead of the drag steps
	$Frequency = Clamp($Frequency,10,Min(20000,($SampleFrequency > 0 ? $SampleFrequency : 48000)/2-1))
	If $Exact Then
		$Frequency = Round($Frequency,2)
	Else
		$Frequency = $Frequency < 100 ? Round($Frequency) : ($Frequency < 1000 ? 5*Round($Frequency/5) : 10*Round($Frequency/10))
	EndIf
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

; Returns 0 nothing, 1 write the configuration, 2 open the menu, 3 toggle the equalizer, 4 minimize, 5 close,
; 6 choose the filter type of band $OpusFxFilterBand.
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
	If $OpusFxEdit Then										; a field is being typed: Enter or a click elsewhere keeps it, Esc cancels
		Local $Enter = _WinAPI_GetAsyncKeyState(0x0D),$Escape = _WinAPI_GetAsyncKeyState(0x1B)
		Local $Focused = WinActive($Window) And ControlGetHandle($Window,"",ControlGetFocus($Window)) = GUICtrlGetHandle($OpusFxEdit)
		If $Focused And BitAND($Escape,0x8001) <> 0 Then
			OpusFxEndEdit(False)
			Return 0
		EndIf
		If ($Focused And BitAND($Enter,0x8001) <> 0) Or Not $Focused Or (($PrimaryPressed Or $SecondaryPressed) And $Cursor[4] <> $OpusFxEdit) Then
			OpusFxGuardNow()
			Return OpusFxEndEdit(True) ? 1 : 0
		EndIf
		Return 0
	EndIf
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
		Local $Field = OpusFxFieldHit($X,$Y)
		If IsArray($Field) Then								; a value box of the band fields
			If $Field[0] = 3 Then
				If Not $PrimaryPressed Or OpusFxGraphic() Then Return 0
				$OpusFxFilterBand = $Field[1]
				Return 6
			EndIf
			If $SecondaryPressed Then						; right click resets the gain
				If $Field[0] = 1 And OpusFxSetGain($Field[1],0) Then
					OpusFxRedraw()
					Return 1
				EndIf
				Return 0
			EndIf
			OpusFxBeginEdit($Window,$Field[0],$Field[1])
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

Func OpusFxHit($X,$Y)									; start a drag on the slider under the mouse
	If $Y < $OpusFxSliderTop-4 Or $Y > $OpusFxSliderTop+$OpusFxSliderHeight+2 Then Return False
	Local $Count = OpusFxBandCount(),$Half = OpusFxColumn()/2
	For $Band = 0 To $Count-1
		If Abs($X-OpusFxBandX($Band)) > $Half Then ContinueLoop
		If Not OpusFxHasGain($Band) Then Return False
		$OpusFxDrag = "gain"
		$OpusFxDragIndex = $Band
		$OpusFxDragY = $Y
		$OpusFxDragValue = OpusFxGain($Band)
		$OpusFxDragRange = $dBLimit
		Return True
	Next
	Return False
EndFunc

Func OpusFxFieldHit($X,$Y)								; [row, band] of the value box under the mouse, or 0
	If $Y < $OpusFxRowTop Or $Y >= $OpusFxRowTop+4*$OpusFxRowHeight Then Return 0
	Local $Row = Floor(($Y-$OpusFxRowTop)/$OpusFxRowHeight),$Half = OpusFxColumn()/2
	For $Band = 0 To OpusFxBandCount()-1
		If Abs($X-OpusFxBandX($Band)) > $Half Then ContinueLoop
		If $Row = 1 And Not OpusFxHasGain($Band) Then Return 0
		If $Row = 2 And Not OpusFxHasQuality($Band) Then Return 0
		Local $Field[2] = [$Row,$Band]
		Return $Field
	Next
	Return 0
EndFunc

Func OpusFxBeginEdit($Window,$Row,$Band)				; type a frequency, gain or quality in place
	OpusFxEndEdit(False)
	Local $Box = OpusFxBox($Row,$Band),$Width = Max($Box[2],56)
	Local $Current = $Row = 0 ? OpusFxFrequency($Band) : ($Row = 1 ? OpusFxGain($Band) : OpusFxQuality($Band))
	GUISwitch($Window)
	$OpusFxEdit = GUICtrlCreateInput(StringReplace($Current,".",OpusText(",",".")),OpusFxBandX($Band)-$Width/2,$Box[1],$Width,$Box[3],BitOR($ES_CENTER,$ES_AUTOHSCROLL),0)
	GUICtrlSetFont($OpusFxEdit,9)
	GUICtrlSetColor($OpusFxEdit,0xFFFFFF)
	GUICtrlSetBkColor($OpusFxEdit,0x2C2C2C)
	GUICtrlSetState($OpusFxEdit,$GUI_FOCUS)
	_SendMessage(GUICtrlGetHandle($OpusFxEdit),$EM_SETSEL,0,-1)
	$OpusFxEditRow = $Row
	$OpusFxEditBand = $Band
	$OpusFxEditEsc = Opt("GUICloseOnESC",0)				; Esc cancels the field instead of closing the window
	_WinAPI_GetAsyncKeyState(0x0D)
	_WinAPI_GetAsyncKeyState(0x1B)
EndFunc

Func OpusFxEndEdit($Keep)								; returns True when a value changed
	If Not $OpusFxEdit Then Return False
	Local $Typed = StringStripWS(StringReplace(GUICtrlRead($OpusFxEdit),",","."),8),$Band = $OpusFxEditBand,$Changed = False
	GUICtrlDelete($OpusFxEdit)
	$OpusFxEdit = 0
	Opt("GUICloseOnESC",$OpusFxEditEsc)
	_WinAPI_GetAsyncKeyState(0x0D)
	_WinAPI_GetAsyncKeyState(0x1B)
	If $Keep And StringRegExp($Typed,"^[-+]?[0-9]*\.?[0-9]+$") And $Band >= 0 And $Band < OpusFxBandCount() Then
		Local $Value = Number($Typed)
		Switch $OpusFxEditRow
			Case 0
				If $Value > 0 Then $Changed = OpusFxSetFrequency($Band,$Value,True)
			Case 1
				$Changed = OpusFxSetGain($Band,$Value)
			Case 2
				If $Value > 0 Then
					Local $Before = OpusFxQuality($Band)
					SliderQuality($Band,$Value)
					$Changed = OpusFxQuality($Band) <> $Before
				EndIf
		EndSwitch
	EndIf
	$OpusFxEditRow = -1
	$OpusFxEditBand = -1
	OpusFxRedraw()
	Return $Changed
EndFunc

Func OpusFxPickFilter($Window,$Band)					; menu of the Peace filter types under the filter box; returns True when it changed
	If $Band < 0 Or $Band >= OpusFxBandCount() Or OpusFxGraphic() Then Return False
	Local $Count = UBound($FilterTypes),$Actions[$Count+1][2]
	For $Type = 0 To $Count-1
		$Actions[$Type][0] = 1000+$Type
		$Actions[$Type][1] = $FilterTypes[$Type][0] & "   " & $Text[3200+$Type]
	Next
	$Actions[$Count][0] = 999
	$Actions[$Count][1] = $Text[3198]
	Local $Box = OpusFxBox(3,$Band),$Point = DllStructCreate($tagPOINT)
	DllStructSetData($Point,"X",$Box[0])
	DllStructSetData($Point,"Y",$Box[1]+$Box[3]+2)
	_WinAPI_ClientToScreen($Window,$Point)
	Local $Choice = OpusPopupAt(DllStructGetData($Point,"X"),DllStructGetData($Point,"Y"),$Actions)
	OpusFxGuardNow()
	If $Choice = 999 Then
		If OpusFxBandOff($Band) Then Return False
		$Equalizer[$CurrentSpeaker][5][$Band] = 1
		OpusFxFilterButton($Band,UBound($FilterImages)-1,$Text[3198])
	ElseIf $Choice >= 1000 Then
		Local $Type = $Choice-1000
		If $Type = $Equalizer[$CurrentSpeaker][4][$Band] And Not OpusFxBandOff($Band) Then Return False
		$Equalizer[$CurrentSpeaker][5][$Band] = 0
		$Equalizer[$CurrentSpeaker][4][$Band] = $Type
		If $Type = 10 Or $Type = 11 Then					; Butterworth and Linkwitz-Riley orders
			GUICtrlSetData($Qualities[$Band],Ceiling(Clamp(OpusFxQuality($Band),2,100)/2)*2)
		ElseIf $Type = 12 Or $Type = 13 Then
			GUICtrlSetData($Qualities[$Band],Ceiling(Clamp(OpusFxQuality($Band),4,100)/2)*2)
		EndIf
		OpusFxFilterButton($Band,$Type,$Text[3200+$Type])
	Else
		Return False
	EndIf
	OpusFxRedraw()
	Return True
EndFunc

Func OpusFxFilterButton($Band,$Image,$Caption)			; keep the legacy filter button in step for the advanced mode
	If $VisualImpaired Then
		GUICtrlSetData($Filters[$Band],$Caption)
	ElseIf $Skin >= 1 And Not $SkinButtons Then
		$FiltersPositions[$Band][4] = $FilterImages[$Image][0]
	ElseIf $FilterImages[$Image][2] Then
		GUICtrlSendMsg($Filters[$Band],$BM_SETIMAGE,$IMAGE_BITMAP,$FilterImages[$Image][2])
	EndIf
EndFunc

Func OpusFxDragTo($X,$Y)
	Local $Band = $OpusFxDragIndex,$Changed = False
	Switch $OpusFxDrag
		Case "gain"
			Local $Zero = OpusFxZero(),$Span = OpusFxSpan()
			$Changed = OpusFxSetGain($Band,($Zero-Clamp($Y,$Zero-$Span,$Zero+$Span))*$OpusFxDragRange/$Span)
			ToolTip(OpusFxFrequencyText(OpusFxFrequency($Band)) & ": " & OpusFxGainText(OpusFxGain($Band)) & " dB")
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

Func OpusFxShortFrequency($Frequency)				; compact frequency for the field row: 63, 250, 1k, 2,5k, 16k
	If $Frequency < 1000 Then Return OpusFxDecimal($Frequency,$Frequency < 100 ? 1 : 0)
	Return OpusFxDecimal($Frequency/1000,$Frequency < 10000 ? 2 : 1) & "k"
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

	; band editor: a gain scale, dashed slider tracks, a thin line through the thumbs with a fading fill, then the band fields
	OpusFxRoundRect($Graphics,$OpusFxBands[0],$OpusFxBands[1],$OpusFxBands[2],$OpusFxBands[3],8,$OpusFxPanelColor)
	Local $Count = OpusFxBandCount(),$Nodes[$Count+1][2],$Column = OpusFxColumn(),$Limit = $dBLimit > 0 ? $dBLimit : 12
	Local $Top = $OpusFxSliderTop,$Bottom = $OpusFxSliderTop+$OpusFxSliderHeight,$Zero = OpusFxZero(),$Span = OpusFxSpan()
	Local $ScaleX = $OpusFxBands[0]+4,$ScaleWidth = $OpusFxScale-12
	For $Step = -2 To 2											; +limit, +half, 0, -half, -limit
		Local $StepY = $Zero-$Step/2*$Span
		OpusFxText($Graphics,OpusFxGainText($Step*$Limit/2),$ScaleX,$StepY-7,$ScaleWidth,14,2,$Step = 0 ? 0x9A9A9A : 0x6A6A6A,2)
	Next
	$Pen = _GDIPlus_PenCreate(0x14FFFFFF,1)
	_GDIPlus_GraphicsDrawLine($Graphics,$OpusFxBands[0]+$OpusFxScale-4,$Zero,$OpusFxBands[0]+$OpusFxBands[2]-$OpusFxColumnMargin,$Zero,$Pen)
	_GDIPlus_PenDispose($Pen)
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
		$Nodes[$Band+1][1] = OpusFxHasGain($Band) And Not OpusFxBandOff($Band) ? $Zero-Clamp(OpusFxGain($Band)/$Limit,-1,1)*$Span : $Zero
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
	Local $Dim = _GDIPlus_BrushCreateSolid(0xFF5A5A5A)
	For $Band = 0 To $Count-1
		Local $BandX = $Nodes[$Band+1][0],$NodeY = $Nodes[$Band+1][1],$Live = OpusFxHasGain($Band) And Not OpusFxBandOff($Band)
		If $OpusFxDrag <> "" And $OpusFxDragIndex = $Band Then
			Local $FocusPath = _GDIPlus_PathCreate()
			_GDIPlus_PathAddArc($FocusPath,$BandX-16,$Top-8,32,32,180,180)
			_GDIPlus_PathAddArc($FocusPath,$BandX-16,$Bottom-24,32,32,0,180)
			_GDIPlus_PathCloseFigure($FocusPath)
			_GDIPlus_GraphicsFillPath($Graphics,$FocusPath,$Focus)
			_GDIPlus_PathDispose($FocusPath)
		EndIf
		If $Live Then _GDIPlus_GraphicsFillEllipse($Graphics,$BandX-$OpusFxThumb-4,$NodeY-$OpusFxThumb-2,2*$OpusFxThumb+8,2*$OpusFxThumb+8,$Glow)
		_GDIPlus_GraphicsFillEllipse($Graphics,$BandX-$OpusFxThumb,$NodeY-$OpusFxThumb,2*$OpusFxThumb,2*$OpusFxThumb,$Live ? $Fill : $Dim)
	Next
	_GDIPlus_BrushDispose($Dim)
	_GDIPlus_BrushDispose($Focus)
	_GDIPlus_BrushDispose($Glow)
	_GDIPlus_BrushDispose($Fill)

	; band fields, as in Peace: frequency (Hz), gain (dB), quality (Q) and filter type; a click types or picks the value
	Local $RowNames[4] = ["Hz","dB","Q",OpusText("Filtro","Filter")],$Graphic = OpusFxGraphic()
	For $Row = 0 To 3
		OpusFxText($Graphics,$RowNames[$Row],$ScaleX,$OpusFxRowTop+$Row*$OpusFxRowHeight,$ScaleWidth,$OpusFxBoxHeight,2,0x8A8A8A,2)
	Next
	For $Band = 0 To $Count-1
		Local $Off = OpusFxBandOff($Band),$Values[4]
		$Values[0] = OpusFxShortFrequency(OpusFxFrequency($Band))
		$Values[1] = OpusFxHasGain($Band) ? OpusFxGainText(OpusFxGain($Band)) : ChrW(8212)
		$Values[2] = OpusFxHasQuality($Band) ? OpusFxDecimal(OpusFxQuality($Band),2) : ChrW(8212)
		$Values[3] = $Graphic ? "GEQ" : ($Off ? "OFF" : $FilterTypes[$Equalizer[$CurrentSpeaker][4][$Band]][0])
		For $Row = 0 To 3
			Local $Box = OpusFxBox($Row,$Band),$Editable = ($Row = 0) Or ($Row = 1 And OpusFxHasGain($Band)) Or ($Row = 2 And OpusFxHasQuality($Band)) Or ($Row = 3 And Not $Graphic)
			OpusFxRoundRect($Graphics,$Box[0],$Box[1],$Box[2],$Box[3],4,$Editable ? ($Row = 3 ? 0x1D2630 : 0x1E1E1E) : 0x141414)
			Local $Color = $Off ? 0x5E5E5E : ($Editable ? ($Row = 3 ? OpusFxBlend($Accent,0xFFFFFF,0.35) : 0xD6D6D6) : 0x5E5E5E)
			OpusFxText($Graphics,$Values[$Row],$Box[0]-6,$Box[1],$Box[2]+12,$Box[3],2,$Color,1)
		Next
	Next

	_GDIPlus_GraphicsDispose($Graphics)
	Local $Handle = _GDIPlus_BitmapCreateHBITMAPFromBitmap($Bitmap)
	_GDIPlus_BitmapDispose($Bitmap)
	Local $Previous = GUICtrlSendMsg($OpusFxPic,$STM_SETIMAGE,$IMAGE_BITMAP,$Handle)
	If $Previous Then _WinAPI_DeleteObject($Previous)
	If GUICtrlSendMsg($OpusFxPic,$STM_GETIMAGE,$IMAGE_BITMAP,0) <> $Handle Then _WinAPI_DeleteObject($Handle)
EndFunc


; ---- settings window ---------------------------------------------------------------------------
; Same look as the main window: title bar, a tab list on the left (Áudio, Geral, Ajuda) and the page on the right.

Global Const $OpusSetWidth = 680,$OpusSetHeight = 540,$OpusSetContentX = 196
Global $OpusSetWindow = 0,$OpusSetPic = 0,$OpusSetTab = 0,$OpusSetHits[0][5],$OpusSetDevices[0][2],$OpusSetPresets[0],$OpusSetResult = 0,$OpusSetActivate = ""

Func OpusSetStartupLink()
	Return @StartupDir & "\" & $ShortTitle & ".lnk"
EndFunc

Func OpusSetAddHit($X,$Y,$Width,$Height,$Action)
	Local $Count = UBound($OpusSetHits)
	ReDim $OpusSetHits[$Count+1][5]
	$OpusSetHits[$Count][0] = $X
	$OpusSetHits[$Count][1] = $Y
	$OpusSetHits[$Count][2] = $Width
	$OpusSetHits[$Count][3] = $Height
	$OpusSetHits[$Count][4] = $Action
EndFunc

Func OpusSetLoadDevices()								; active output devices and the presets that can be linked to them
	ReDim $OpusSetDevices[0][2]
	For $Device = 0 To UBound($aDevices)-1
		If $aDevices[$Device][0] = "" Or $aDevices[$Device][4] <> $eRender Or BitAND($aDevices[$Device][3],$DEVICE_STATE_ACTIVE) = 0 Then ContinueLoop
		Local $Count = UBound($OpusSetDevices)
		ReDim $OpusSetDevices[$Count+1][2]
		$OpusSetDevices[$Count][0] = $Device
		$OpusSetDevices[$Count][1] = $aDevices[$Device][0]
	Next
	ReDim $OpusSetPresets[0]
	Local $Search = FileFindFirstFile($ConfigurationsPath & "*." & $FileExtension)
	If $Search = -1 Then Return
	While 1
		Local $File = FileFindNextFile($Search)
		If @error Then ExitLoop
		_ArrayAdd($OpusSetPresets,StringTrimRight($File,StringLen($FileExtension)+1))
	WEnd
	FileClose($Search)
	_ArraySort($OpusSetPresets)
EndFunc

Func OpusSetLinkedPreset($GUID)							; preset linked to an output device, or ""
	If StringLen($ActiveDevice[0][0]) = 0 Then Return ""
	For $Link = 0 To UBound($ActiveDevice)-1
		If $ActiveDevice[$Link][2] = $GUID Then Return $ActiveDevice[$Link][0]
	Next
	Return ""
EndFunc

Func OpusSetLinkPreset($Device,$GUID,$Preset)			; link a preset to an output device ("" removes the link) and save it
	If StringLen($ActiveDevice[0][0]) > 0 Then
		For $Link = UBound($ActiveDevice)-1 To 0 Step -1
			If $ActiveDevice[$Link][2] = $GUID Then _ArrayDelete($ActiveDevice,$Link)
		Next
		If UBound($ActiveDevice) = 0 Then
			ReDim $ActiveDevice[1][3]
			$ActiveDevice[0][0] = ""
		EndIf
	EndIf
	If $Preset <> "" Then
		If StringLen($ActiveDevice[0][0]) > 0 Then ReDim $ActiveDevice[UBound($ActiveDevice)+1][3]
		$ActiveDevice[UBound($ActiveDevice)-1][0] = $Preset
		$ActiveDevice[UBound($ActiveDevice)-1][1] = DeviceListString($Device)
		$ActiveDevice[UBound($ActiveDevice)-1][2] = $GUID
		If Not $Automation Then
			$Automation = True							; the link works through the automation of Peace
			IniWrite($IniFile,"General","Automation","1")
		EndIf
		If $GUID = $DefaultRenderDeviceID Then $OpusSetActivate = $Preset	; the current output gets the preset at once
	EndIf
	AutomationWriteConfigurations()
EndFunc

Func OpusSetCheckUpdate()								; look for a newer release now
	Local $File = @TempDir & "\SystemSound-release-check.json"
	If InetGet($OpusReleasesApi,$File,$INET_FORCERELOAD+$INET_FORCEBYPASS) = 0 Then
		MsgBox($MB_ICONWARNING,$ShortTitle,OpusText("N" & ChrW(227) & "o foi poss" & ChrW(237) & "vel consultar o GitHub agora.","GitHub could not be reached now."),0,$OpusSetWindow)
		Return
	EndIf
	Local $Release = OpusParseRelease($File)
	FileDelete($File)
	If Not IsArray($Release) Then Return
	If VersionHigher($Release[0],FileGetVersion(@ScriptFullPath)) <> 1 Then
		MsgBox($MB_ICONINFORMATION,$ShortTitle,OpusText("Voc" & ChrW(234) & " j" & ChrW(225) & " tem a vers" & ChrW(227) & "o mais recente (","You already have the latest version (") & FileGetVersion(@ScriptFullPath) & ").",0,$OpusSetWindow)
		Return
	EndIf
	$OpusUpdateSetupUrl = $Release[2]
	$OpusUpdatePageUrl = $Release[3]
	GUISetState(@SW_HIDE,$OpusSetWindow)
	DownloadNewVersion($Release[0],$Release[1])
	GUISetState(@SW_SHOW,$OpusSetWindow)
EndFunc

Func OpusSettings($Owner,$FactoryAction)				; modal settings window; returns the control ID to run afterwards (or 0)
	$OpusSetResult = 0
	$OpusSetActivate = ""
	$OpusSetTab = 0
	OpusSetLoadDevices()
	Local $Position = WinGetPos($Owner)
	$OpusSetWindow = GUICreate(OpusText("Configura" & ChrW(231) & ChrW(245) & "es","Settings"),$OpusSetWidth,$OpusSetHeight, _
		$Position[0]+($Position[2]-$OpusSetWidth)/2,$Position[1]+Max(0,($Position[3]-$OpusSetHeight)/2),BitOR($WS_POPUP,$WS_SYSMENU),-1,$Owner)
	GUISetBkColor($OpusFxWindowColor,$OpusSetWindow)
	DllCall("dwmapi.dll","long","DwmSetWindowAttribute","hwnd",$OpusSetWindow,"dword",33,"dword*",2,"dword",4)
	$OpusSetPic = GUICtrlCreatePic("",0,0,$OpusSetWidth,$OpusSetHeight,$SS_NOTIFY)
	OpusSetRedraw()
	GUISetState(@SW_DISABLE,$Owner)
	GUISetState(@SW_SHOW,$OpusSetWindow)
	Local $WasDown = True,$Done = False
	While Not $Done
		Local $Message = GUIGetMsg(1)
		If $Message[1] = $OpusSetWindow And $Message[0] = $GUI_EVENT_CLOSE Then ExitLoop
		Local $Cursor = GUIGetCursorInfo($OpusSetWindow)
		If Not IsArray($Cursor) Then ContinueLoop
		Local $Down = $Cursor[2] = 1
		If $Down And Not $WasDown And WinActive($OpusSetWindow) Then $Done = OpusSetClick($Cursor[0],$Cursor[1],$FactoryAction)
		$WasDown = $Down
	WEnd
	GUISetState(@SW_ENABLE,$Owner)
	GUIDelete($OpusSetWindow)
	$OpusSetWindow = 0
	WinActivate($Owner)
	OpusFxGuardNow()
	Return $OpusSetResult
EndFunc

Func OpusSetClick($X,$Y,$FactoryAction)				; returns True to close the window
	If $Y < $OpusFxTitleHeight And Not ($X >= $OpusSetWidth-45) Then
		DllCall("user32.dll","bool","ReleaseCapture")
		_SendMessage($OpusSetWindow,$WM_NCLBUTTONDOWN,2,0)
		Return False
	EndIf
	For $Hit = UBound($OpusSetHits)-1 To 0 Step -1
		If $X < $OpusSetHits[$Hit][0] Or $X > $OpusSetHits[$Hit][0]+$OpusSetHits[$Hit][2] Or $Y < $OpusSetHits[$Hit][1] Or $Y > $OpusSetHits[$Hit][1]+$OpusSetHits[$Hit][3] Then ContinueLoop
		Local $Action = StringSplit($OpusSetHits[$Hit][4],":",$STR_NOCOUNT)
		Switch $Action[0]
			Case "close"
				Return True
			Case "tab"
				$OpusSetTab = Number($Action[1])
			Case "device"
				Local $Row = Number($Action[1]),$Device = $OpusSetDevices[$Row][0],$GUID = $OpusSetDevices[$Row][1]
				Local $Choices[UBound($OpusSetPresets)+1][2]
				$Choices[0][0] = 1000
				$Choices[0][1] = OpusText("Nenhum (n" & ChrW(227) & "o trocar)","None (keep current)")
				For $Preset = 0 To UBound($OpusSetPresets)-1
					$Choices[$Preset+1][0] = 1001+$Preset
					$Choices[$Preset+1][1] = $OpusSetPresets[$Preset]
				Next
				Local $Window = WinGetPos($OpusSetWindow)
				Local $Choice = OpusPopupAt($Window[0]+$OpusSetHits[$Hit][0],$Window[1]+$OpusSetHits[$Hit][1]+$OpusSetHits[$Hit][3]+2,$Choices)
				If $Choice >= 1000 Then OpusSetLinkPreset($Device,$GUID,$Choice = 1000 ? "" : $OpusSetPresets[$Choice-1001])
			Case "factory"
				$OpusSetResult = $FactoryAction
				Return True
			Case "startup"
				If FileExists(OpusSetStartupLink()) Then
					FileDelete(OpusSetStartupLink())
				ElseIf @Compiled Then
					FileCreateShortcut(@ScriptDir & "\" & @ScriptName,OpusSetStartupLink(),@ScriptDir,'"" "start" "hide"',$ShortTitle,@ScriptDir & "\" & @ScriptName)
				EndIf
			Case "tray"
				$ShowTrayMessages = Not $ShowTrayMessages
				IniWrite($IniFile,"General","Show Tray Message",$ShowTrayMessages ? "1" : "0")
			Case "updates"
				$CheckNewerVersion = Not $CheckNewerVersion
				IniWrite($IniFile,"General","Check Newer Version",$CheckNewerVersion ? "1" : "0")
			Case "accent"
				OpusFxPickAccent($OpusSetWindow)
			Case "accentdefault"
				$OpusFxAccent = $OpusFxDefaultAccent
				IniDelete($IniFile,"General","Accent Color")
				OpusFxRedraw()
			Case "check"
				OpusSetCheckUpdate()
			Case "news"
				ShellExecute($OpusReleasesPage)
			Case "profiles"
				ShellExecute($ConfigurationsPath)
			Case "log"
				If FileExists(@MyDocumentsDir & "\" & $PeaceLog) Then ShellExecute(@MyDocumentsDir & "\" & $PeaceLog)
			Case "site"
				ShellExecute($ProgramWebsite)
		EndSwitch
		OpusSetRedraw()
		Return False
	Next
	Return False
EndFunc

Func OpusSetToggle($Graphics,$X,$Y,$On,$Accent)			; switch of 36 x 20
	Local $Path = _GDIPlus_PathCreate()
	_GDIPlus_PathAddArc($Path,$X,$Y,20,20,90,180)
	_GDIPlus_PathAddArc($Path,$X+16,$Y,20,20,270,180)
	_GDIPlus_PathCloseFigure($Path)
	Local $Brush = _GDIPlus_BrushCreateSolid($On ? 0xFF000000+$Accent : 0xFF3A3A3A)
	_GDIPlus_GraphicsFillPath($Graphics,$Path,$Brush)
	_GDIPlus_BrushDispose($Brush)
	_GDIPlus_PathDispose($Path)
	$Brush = _GDIPlus_BrushCreateSolid(0xFFFFFFFF)
	_GDIPlus_GraphicsFillEllipse($Graphics,$On ? $X+19 : $X+3,$Y+3,14,14,$Brush)
	_GDIPlus_BrushDispose($Brush)
EndFunc

Func OpusSetButton($Graphics,$Text,$X,$Y,$Width,$Action,$Filled,$Accent)	; rounded text button of 32 px
	OpusFxRoundRect($Graphics,$X,$Y,$Width,32,6,$Filled ? $Accent : 0x2B2B2B)
	OpusFxText($Graphics,$Text,$X,$Y,$Width,32,1,$Filled ? 0x101010 : 0xE8E8E8,1)
	OpusSetAddHit($X,$Y,$Width,32,$Action)
EndFunc

Func OpusSetIcon($Graphics,$Tab,$X,$Y,$Color)			; 20 px glyphs: speaker, gear, question mark
	Local $Pen = _GDIPlus_PenCreate(0xFF000000+$Color,1.8)
	_GDIPlus_PenSetLineCap($Pen,2,2,2)
	Switch $Tab
		Case 0
			Local $Speaker[7][2] = [[6,0],[$X+2,$Y+7],[$X+6,$Y+7],[$X+11,$Y+3],[$X+11,$Y+17],[$X+6,$Y+13],[$X+2,$Y+13]]
			_GDIPlus_GraphicsDrawPolygon($Graphics,$Speaker,$Pen)
			_GDIPlus_GraphicsDrawArc($Graphics,$X+9,$Y+5,8,10,-50,100,$Pen)
			_GDIPlus_GraphicsDrawArc($Graphics,$X+9,$Y+2,12,16,-50,100,$Pen)
		Case 1
			_GDIPlus_GraphicsDrawEllipse($Graphics,$X+6,$Y+6,8,8,$Pen)
			For $Tooth = 0 To 7
				Local $Angle = $Tooth*$Pi/4
				_GDIPlus_GraphicsDrawLine($Graphics,$X+10+Cos($Angle)*6.5,$Y+10+Sin($Angle)*6.5,$X+10+Cos($Angle)*9,$Y+10+Sin($Angle)*9,$Pen)
			Next
		Case Else
			_GDIPlus_GraphicsDrawEllipse($Graphics,$X+1,$Y+1,18,18,$Pen)
			OpusFxText($Graphics,"?",$X,$Y,20,20,3,$Color,1)
	EndSwitch
	_GDIPlus_PenDispose($Pen)
EndFunc

Func OpusSetRedraw()
	If $OpusSetWindow = 0 Then Return
	ReDim $OpusSetHits[0][5]
	Local $Accent = $OpusFxAccent
	Local $Bitmap = _GDIPlus_BitmapCreateFromScan0($OpusSetWidth,$OpusSetHeight)
	Local $Graphics = _GDIPlus_ImageGetGraphicsContext($Bitmap)
	_GDIPlus_GraphicsSetSmoothingMode($Graphics,$GDIP_SMOOTHINGMODE_HIGHQUALITY)
	_GDIPlus_GraphicsSetTextRenderingHint($Graphics,4)
	_GDIPlus_GraphicsClear($Graphics,0xFF000000+$OpusFxWindowColor)

	; title bar with the close button, and a divider
	OpusFxText($Graphics,OpusText("Configura" & ChrW(231) & ChrW(245) & "es","Settings"),$OpusFxCorner,0,300,$OpusFxTitleHeight,0,0xFFFFFF)
	Local $Pen = _GDIPlus_PenCreate(0xFF000000+$Accent,2)
	_GDIPlus_PenSetLineCap($Pen,2,2,2)
	Local $CloseX = $OpusSetWidth-45
	_GDIPlus_GraphicsDrawLine($Graphics,$CloseX+6,22,$CloseX+18,34,$Pen)
	_GDIPlus_GraphicsDrawLine($Graphics,$CloseX+18,22,$CloseX+6,34,$Pen)
	_GDIPlus_PenDispose($Pen)
	OpusSetAddHit($CloseX,16,24,24,"close")
	$Pen = _GDIPlus_PenCreate(0xFF000000+$OpusFxPanelColor,1)
	_GDIPlus_GraphicsDrawLine($Graphics,0,$OpusFxTitleHeight,$OpusSetWidth,$OpusFxTitleHeight,$Pen)
	_GDIPlus_GraphicsDrawLine($Graphics,$OpusSetContentX-20,$OpusFxTitleHeight,$OpusSetContentX-20,$OpusSetHeight,$Pen)
	_GDIPlus_PenDispose($Pen)

	; tabs
	Local $Tabs[3] = [OpusText(ChrW(193) & "udio","Audio"),OpusText("Geral","General"),OpusText("Ajuda","Help")]
	For $Tab = 0 To 2
		Local $TabY = 80+$Tab*60,$Selected = $Tab = $OpusSetTab
		OpusFxRoundRect($Graphics,20,$TabY,40,40,8,$Selected ? 0x353535 : 0x242424)
		OpusSetIcon($Graphics,$Tab,30,$TabY+10,$Selected ? 0xFFFFFF : 0xA0A0A0)
		OpusFxText($Graphics,$Tabs[$Tab],72,$TabY,96,40,1,$Selected ? 0xFFFFFF : 0xA0A0A0)
		OpusSetAddHit(20,$TabY,150,40,"tab:" & $Tab)
	Next

	Local $X = $OpusSetContentX,$Width = $OpusSetWidth-$OpusSetContentX-24
	OpusFxText($Graphics,$Tabs[$OpusSetTab],$X,70,$Width,24,0,0xFFFFFF)
	Switch $OpusSetTab
		Case 0		; output devices and their presets
			Local $Rows = UBound($OpusSetDevices),$PanelHeight = 64+Max(1,$Rows)*46
			OpusFxRoundRect($Graphics,$X,106,$Width,$PanelHeight,8,$OpusFxOuterColor)
			OpusFxText($Graphics,OpusText("Perfil por dispositivo de sa" & ChrW(237) & "da","Preset per output device"),$X+16,114,$Width-32,24,1,0xFFFFFF)
			OpusFxText($Graphics,OpusText("Quando a sa" & ChrW(237) & "da padr" & ChrW(227) & "o do Windows muda, o perfil do dispositivo " & ChrW(233) & " aplicado.","When the Windows default output changes, the preset of that device is applied."),$X+16,136,$Width-32,20,2,0x8A8A8A)
			If $Rows = 0 Then OpusFxText($Graphics,OpusText("Nenhum dispositivo de sa" & ChrW(237) & "da ativo.","No active output device."),$X+16,166,$Width-32,36,1,0x8A8A8A)
			For $Row = 0 To $Rows-1
				Local $RowY = 164+$Row*46,$Device = $OpusSetDevices[$Row][0],$Linked = OpusSetLinkedPreset($OpusSetDevices[$Row][1])
				Local $Current = $OpusSetDevices[$Row][1] = $DefaultRenderDeviceID
				OpusFxText($Graphics,$Row+1 & ". " & StringStripWS($aDevices[$Device][2],3),$X+16,$RowY,230,18,1,$Current ? 0xFFFFFF : 0xD0D0D0)
				OpusFxText($Graphics,StringStripWS($aDevices[$Device][1],3) & ($Current ? OpusText(" (atual)"," (current)") : ""),$X+16,$RowY+18,230,18,2,0x8A8A8A)
				Local $BoxX = $X+$Width-216
				OpusFxRoundRect($Graphics,$BoxX,$RowY+2,200,34,6,0x000000)
				OpusFxText($Graphics,$Linked = "" ? OpusText("Escolher perfil","Select preset") : $Linked,$BoxX+12,$RowY+2,160,34,1,$Linked = "" ? 0x8A8A8A : 0xFFFFFF)
				$Pen = _GDIPlus_PenCreate(0xFF000000+$Accent,1.8)
				_GDIPlus_GraphicsDrawLine($Graphics,$BoxX+178,$RowY+16,$BoxX+183,$RowY+21,$Pen)
				_GDIPlus_GraphicsDrawLine($Graphics,$BoxX+183,$RowY+21,$BoxX+188,$RowY+16,$Pen)
				_GDIPlus_PenDispose($Pen)
				OpusSetAddHit($BoxX,$RowY+2,200,34,"device:" & $Row)
			Next
			OpusSetButton($Graphics,OpusText("Restaurar perfis de f" & ChrW(225) & "brica","Reset presets to factory defaults"),$X,106+$PanelHeight+20,240,"factory",True,$Accent)
		Case 1		; general switches and the accent color
			Local $Options[3][3] = [[OpusText("Iniciar com o Windows","Launch on system startup"),FileExists(OpusSetStartupLink()),"startup"], _
				[OpusText("Mostrar notifica" & ChrW(231) & ChrW(245) & "es na bandeja","Show tray notifications"),$ShowTrayMessages,"tray"], _
				[OpusText("Procurar atualiza" & ChrW(231) & ChrW(245) & "es automaticamente","Check for updates automatically"),$CheckNewerVersion,"updates"]]
			OpusFxRoundRect($Graphics,$X,106,$Width,3*48+16,8,$OpusFxOuterColor)
			For $Option = 0 To 2
				Local $OptionY = 114+$Option*48
				OpusFxText($Graphics,$Options[$Option][0],$X+16,$OptionY,$Width-90,40,1,0xE8E8E8)
				OpusSetToggle($Graphics,$X+$Width-56,$OptionY+10,$Options[$Option][1],$Accent)
				OpusSetAddHit($X,$OptionY,$Width,40,$Options[$Option][2])
			Next
			Local $ColorY = 106+3*48+36
			OpusFxRoundRect($Graphics,$X,$ColorY,$Width,96,8,$OpusFxOuterColor)
			OpusFxText($Graphics,OpusText("Cor de destaque","Accent color"),$X+16,$ColorY+8,$Width-32,24,1,0xFFFFFF)
			OpusFxRoundRect($Graphics,$X+16,$ColorY+46,32,32,16,$Accent)
			OpusSetButton($Graphics,OpusText("Escolher...","Choose..."),$X+64,$ColorY+46,120,"accent",False,$Accent)
			OpusSetButton($Graphics,OpusText("Cor padr" & ChrW(227) & "o","Default color"),$X+196,$ColorY+46,120,"accentdefault",False,$Accent)
		Case Else	; version, updates and links
			OpusFxRoundRect($Graphics,$X,106,$Width,70,8,$OpusFxOuterColor)
			OpusFxText($Graphics,OpusText("Vers" & ChrW(227) & "o","Version"),$X+16,114,$Width-32,24,1,0x8A8A8A)
			OpusFxText($Graphics,$ShortTitle & " " & FileGetVersion(@ScriptFullPath),$X+16,138,$Width-32,26,0,0xFFFFFF)
			Local $Links[5][2] = [[OpusText("Verificar atualiza" & ChrW(231) & ChrW(245) & "es agora","Check for updates now"),"check"], _
				[OpusText("Novidades das vers" & ChrW(245) & "es","Release notes"),"news"],[OpusText("Abrir pasta de perfis","Open presets folder"),"profiles"], _
				[OpusText("Abrir arquivo de log","Open log file"),"log"],[OpusText("P" & ChrW(225) & "gina do projeto","Project page"),"site"]]
			For $Link = 0 To 4
				OpusSetButton($Graphics,$Links[$Link][0],$X,196+$Link*44,260,$Links[$Link][1],$Link = 0,$Accent)
			Next
	EndSwitch

	_GDIPlus_GraphicsDispose($Graphics)
	Local $Handle = _GDIPlus_BitmapCreateHBITMAPFromBitmap($Bitmap)
	_GDIPlus_BitmapDispose($Bitmap)
	Local $Previous = GUICtrlSendMsg($OpusSetPic,$STM_SETIMAGE,$IMAGE_BITMAP,$Handle)
	If $Previous Then _WinAPI_DeleteObject($Previous)
	If GUICtrlSendMsg($OpusSetPic,$STM_GETIMAGE,$IMAGE_BITMAP,0) <> $Handle Then _WinAPI_DeleteObject($Handle)
EndFunc

unit _214_Laya_InjMold_LCL_Frm;
// ============================================================================
//  _214_Laya_InjMold_LCL - 注塑调机 · 试模点落在哪（Lazarus / LCL）
//
//  Ported from S:\LayaPascal_Demo\_214_Laya_InjMold (VCL). The window keeps the
//  VCL geometry - a fixed size response surface on the left, a narrow panel of
//  readings on the right - but every control is declared in the .lfm.
//
//  Why this demo exists: setting an injection moulding machine is still done by
//  "run two more shots and see". Melt temperature and packing pressure pull
//  against each other: low pressure short-shoots, high pressure flashes, hot
//  melt sinks, cold melt leaves weld lines. The picture is a real reject-rate
//  response surface, and every optimiser evaluation is one shot: from the same
//  machine setting, Nelder-Mead and BOBYQA each leave a trail of dots, so the
//  cost of tuning is counted in moulds instead of argued about. One shot is
//  eight minutes of press time.
//
//  Engine: X:\Learn\Z.Learn.NLOPT (NelderMead / BOBYQA, pure Pascal).
//
//  Files next to the exe:
//      _214_Laya_InjMold_LCL_service.json / _run.log / _stats.csv
//      _214_Laya_InjMold_LCL_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest   run both optimisers, save, screenshot, exit
// ============================================================================
{$IFDEF FPC}
  {$mode objfpc}{$H+}
{$ENDIF FPC}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Math, Types, StrUtils,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Z.Learn.Type_LIB, Z.Learn.NLOPT.Types, Z.Learn.NLOPT,
  Z.Learn.NLOPT.NelderMead, Z.Learn.NLOPT.BOBYQA,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  IMG_W = 660;
  IMG_H = 470;
  PL = 66;  PT = 16;  PR = 636;  PB = 416;
  TM_MIN = 40.0;  TM_MAX = 90.0;   // melt temperature, deg C
  PH_MIN = 20.0;  PH_MAX = 70.0;   // packing pressure, MPa
  TARGET = 2.0;                    // reject target, percent
  MACH_TM = 50.0;  MACH_PH = 30.0; // where the machine stands today
  MIN_PER_SHOT = 8.0;              // one trial shot costs eight minutes

type
  // FPC has no PRGBQuad, and a 32 bit DIB is BGRA in memory anyway.
  TBgraQuad = packed record
    rgbBlue, rgbGreen, rgbRed, rgbAlpha: Byte;
  end;
  PBgraQuad = ^TBgraQuad;

  TTracePt = record
    Tm, Ph, P: Double;
  end;
  TTraceArr = array of TTracePt;

  POptCtx = ^TOptCtx;
  TOptCtx = record
    Trace: TTraceArr;
    Count: Integer;
  end;

  TLayaInjForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgSurface: TImage;
    pnlRight: TPanel;
    lblCap1: TLabel;
    lblV1: TLabel;
    lblCap2: TLabel;
    lblV2: TLabel;
    lblCap3: TLabel;
    lblV3: TLabel;
    lblCap4: TLabel;
    lblV4: TLabel;
    lblCap5: TLabel;
    lblV5: TLabel;
    btnNM: TButton;
    btnBO: TButton;
    btnBoth: TButton;
    btnMach: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnNMClick(Sender: TObject);
    procedure btnBOClick(Sender: TObject);
    procedure btnBothClick(Sender: TObject);
    procedure btnMachClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure StageMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FBase, FWork: TBitmap;
    FStartTm, FStartPh: Double;
    FTraces: array[1..2] of TTraceArr;
    FEvals: array[1..2] of Integer;
    FBestP: array[1..2] of Double;
    FBestTm: array[1..2] of Double;
    FBestPh: array[1..2] of Double;
    FHas: array[1..2] of Boolean;
    FPlayWhich, FPlayCount: Integer;
    FPlaying: Boolean;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest,
      FSelfDone, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    procedure LayoutStage;
    procedure BuildBase;
    procedure DrawStage;
    procedure DrawOverlay(DC: TCanvas);
    procedure DrawTrace(DC: TCanvas; const Which: Integer; const Upto: Integer);
    procedure UpdateKpi;
    function XOf(const Tm: Double): Integer;
    function YOf(const Ph: Double): Integer;
    function TmOf(const X: Integer): Double;
    function PhOf(const Y: Integer): Double;
    procedure RunOpt(const Which: Integer);
    function BestIdx: Integer;
    function LocalKey: string;
    function VerdictText: string;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
  end;

var
  LayaInjForm: TLayaInjForm;

implementation

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00B0602A);
  CL_NM = TColor($00B0602A);       // Nelder-Mead trail, blue
  CL_BO = TColor($00407A3C);       // BOBYQA trail, green
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020D0);

{ ------------------------------------------------------------------ model --- }

function MoldReject(const Tm, Ph: Double): Double;
var
  d1, d2, p: Double;
begin
  d1 := Tm - 64.0;
  d2 := Ph - 44.0;
  // Bowl at (64 C, 44 MPa): a quadratic surface, plus a short-shot penalty at
  // low pressure and a sink/warp penalty at high temperature.
  p := 1.05 + 0.0200 * Sqr(d1) + 0.0300 * Sqr(d2) + 0.0040 * d1 * d2;
  p := p + 2.4 * Exp(-(Ph - 20.0) / 3.0);
  p := p + 1.6 * Exp((Tm - 90.0) / 2.6);
  Result := Max(0.6, Min(26.0, p));
end;

function MoldObj(const N: Integer; const X: PLFloat; const G: PLFloat;
  const D: Pointer): Double;
// One trial shot. The context records every evaluation, so the picture can
// replay the optimiser's path shot by shot.
var
  c: POptCtx;
  p: Double;
begin
  c := D;
  p := MoldReject(X[0], X[1]);
  if c^.Count >= Length(c^.Trace) then
    SetLength(c^.Trace, c^.Count + 64);
  c^.Trace[c^.Count].Tm := X[0];
  c^.Trace[c^.Count].Ph := X[1];
  c^.Trace[c^.Count].P := p;
  Inc(c^.Count);
  Result := p;
end;

procedure RejectRGB(const P: Double; out R, G, B: Byte);
var
  t, u: Double;
begin
  t := (P - 1.0) / 9.0;
  if t < 0 then t := 0;
  if t > 1 then t := 1;
  t := Power(t, 0.55);   // stretch the low end so 1% and 2% are distinguishable
  if t < 0.34 then
    begin
      u := t / 0.34;
      R := Round(96 + (232 - 96) * u);
      G := Round(158 + (198 - 158) * u);
      B := Round(104 + (86 - 104) * u);
    end
  else if t < 0.68 then
    begin
      u := (t - 0.34) / 0.34;
      R := Round(232 + (226 - 232) * u);
      G := Round(198 + (150 - 198) * u);
      B := Round(86 + (62 - 86) * u);
    end
  else
    begin
      u := (t - 0.68) / 0.32;
      R := Round(226 + (190 - 226) * u);
      G := Round(150 + (62 - 150) * u);
      B := Round(62 + (48 - 62) * u);
    end;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaInjForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FStartTm := MACH_TM;
  FStartPh := MACH_PH;
  FPlayWhich := 0;
  FPlayCount := 0;
  FPlaying := False;
  FHas[1] := False;
  FHas[2] := False;
  FEvals[1] := 0;
  FEvals[2] := 0;
  FBestP[1] := 0;
  FBestP[2] := 0;

  BuildBase;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LayoutStage;
  UpdateKpi;
  DrawStage;
  LogLine(Format('mold       : PP 料、2 腔，机台当前模温 %.0f °C / 保压 %.0f MPa，废品率 %.2f%%，目标线 %.1f%%',
    [FStartTm, FStartPh, MoldReject(FStartTm, FStartPh), TARGET]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 40;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaInjForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  if FTimer <> nil then FTimer.Enabled := False;
  try
    try
      SaveScreenshot;
    except
      on E: Exception do LogLine('screen error: ' + E.Message);
    end;
    try
      SaveStatsCsv;
    except
      on E: Exception do LogLine('stats error: ' + E.Message);
    end;
    if (FClient <> nil) and FClient.Connected then FClient.Disconnect;
  except
    on E: Exception do LogLine('close error: ' + E.ClassName + ': ' + E.Message);
  end;
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaInjForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FBase);
  FreeAndNil(FWork);
  FreeAndNil(FLog);
end;

procedure TLayaInjForm.LayoutStage;
begin
  if (pnlStage = nil) or (imgSurface = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 172;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 100;
  pnlStage.Width := pnlRight.Left - 18;
  imgSurface.Width := Min(IMG_W, pnlStage.Width - 20);
  imgSurface.Height := Min(IMG_H, pnlStage.ClientHeight - 44);
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaInjForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutStage;
end;

{ ------------------------------------------------------------------ paint --- }

function TLayaInjForm.XOf(const Tm: Double): Integer;
begin
  Result := PL + Round((Tm - TM_MIN) / (TM_MAX - TM_MIN) * (PR - PL));
end;

function TLayaInjForm.YOf(const Ph: Double): Integer;
begin
  Result := PB - Round((Ph - PH_MIN) / (PH_MAX - PH_MIN) * (PB - PT));
end;

function TLayaInjForm.TmOf(const X: Integer): Double;
begin
  Result := TM_MIN + (X - PL) / (PR - PL) * (TM_MAX - TM_MIN);
end;

function TLayaInjForm.PhOf(const Y: Integer): Double;
begin
  Result := PH_MIN + (PB - Y) / (PB - PT) * (PH_MAX - PH_MIN);
end;

procedure TLayaInjForm.BuildBase;
var
  x, y, i: Integer;
  line: PBgraQuad;
  p, p2: Double;
  r, g, b: Byte;
  tm, ph: Double;
  crossLv: Integer;
  c: TCanvas;
begin
  FreeAndNil(FBase);
  FBase := TBitmap.Create;
  FBase.Width := IMG_W;
  FBase.Height := IMG_H;
  FBase.PixelFormat := pf32bit;
  // Only the plot rectangle is written below; the margins around it would stay
  // uninitialised (black) and read as a black band inside the white panel.
  FBase.Canvas.Brush.Color := clWhite;
  FBase.Canvas.FillRect(Rect(0, 0, IMG_W, IMG_H));

  for y := PT to PB do
    begin
      ph := PhOf(y);
      line := PBgraQuad(FBase.ScanLine[y]);
      for x := PL to PR do
        begin
          tm := TmOf(x);
          p := MoldReject(tm, ph);
          RejectRGB(p, r, g, b);
          // Iso-lines at 2% (dark green) and 5% (dark red). Both axes are
          // tested, otherwise the line breaks into dots.
          crossLv := 0;
          if x < PR then
            begin
              p2 := MoldReject(TmOf(x + 1), ph);
              if (p - TARGET) * (p2 - TARGET) <= 0 then crossLv := 1
              else if (p - 5) * (p2 - 5) <= 0 then crossLv := 2;
            end;
          if (crossLv = 0) and (y < PB) then
            begin
              p2 := MoldReject(tm, PhOf(y + 1));
              if (p - TARGET) * (p2 - TARGET) <= 0 then crossLv := 1
              else if (p - 5) * (p2 - 5) <= 0 then crossLv := 2;
            end;
          if crossLv = 1 then
            begin
              r := 40; g := 96; b := 52;
            end
          else if crossLv = 2 then
            begin
              r := 120; g := 30; b := 30;
            end;
          line[x].rgbRed := r;
          line[x].rgbGreen := g;
          line[x].rgbBlue := b;
        end;
    end;

  c := FBase.Canvas;
  c.Brush.Style := bsClear;
  c.Font.Name := 'Microsoft YaHei UI';
  c.Font.Size := 8;
  c.Font.Color := TColor($00505050);

  c.Pen.Color := TColor($00A0A4AA);
  c.Pen.Width := 1;
  c.Rectangle(PL, PT, PR + 1, PB + 1);

  for i := 0 to 5 do
    begin
      x := XOf(TM_MIN + i * 10);
      c.MoveTo(x, PB);
      c.LineTo(x, PB + 4);
      c.TextOut(x - 12, PB + 6, Format('%.0f', [TM_MIN + i * 10]));
      y := YOf(PH_MIN + i * 10);
      c.MoveTo(PL - 4, y);
      c.LineTo(PL, y);
      c.TextOut(PL - 34, y - 8, Format('%.0f', [PH_MIN + i * 10]));
    end;
  c.TextOut(PR - 56, PB + 24, '模温 °C');
  c.TextOut(8, PT + 4, '保压');
  c.TextOut(8, PT + 18, 'MPa');

  c.Font.Size := 8;
  c.Font.Color := TColor($00484848);
  c.TextOut(XOf(44), YOf(25), '短射区（压力不够）');
  c.TextOut(XOf(72), YOf(64), '飞边区（压力过高）');
  c.TextOut(XOf(42), YOf(66), '缩痕 / 熔接痕（模温低）');
  c.Font.Style := [fsBold];
  c.Font.Color := TColor($00206040);
  c.TextOut(XOf(58), YOf(52), '最佳窗口 ≤2%');
  c.Font.Style := [];
end;

procedure TLayaInjForm.DrawTrace(DC: TCanvas; const Which: Integer;
  const Upto: Integer);
var
  i, cnt, cx, cy, bx, by: Integer;
  bestP: Double;
  first: Boolean;
  col, dark: TColor;
begin
  cnt := Length(FTraces[Which]);
  if Upto < cnt then cnt := Upto;
  if cnt <= 0 then Exit;
  if Which = 1 then
    begin
      col := CL_NM;
      dark := TColor($00804010);
    end
  else
    begin
      col := CL_BO;
      dark := TColor($00285A26);
    end;

  // The best-so-far path is the line the setter would actually follow: each
  // time an evaluation improves on everything before it, join it up.
  first := True;
  bestP := 1E9;
  bx := 0;
  by := 0;
  DC.Pen.Width := 2;
  for i := 0 to cnt - 1 do
    begin
      if FTraces[Which][i].P < bestP then
        begin
          bestP := FTraces[Which][i].P;
          cx := XOf(FTraces[Which][i].Tm);
          cy := YOf(FTraces[Which][i].Ph);
          if first then
            begin
              bx := cx;
              by := cy;
              first := False;
            end
          else
            begin
              DC.Pen.Color := dark;
              DC.MoveTo(bx, by);
              DC.LineTo(cx, cy);
              bx := cx;
              by := cy;
            end;
        end;
    end;

  DC.Brush.Style := bsSolid;
  for i := 0 to cnt - 1 do
    begin
      cx := XOf(FTraces[Which][i].Tm);
      cy := YOf(FTraces[Which][i].Ph);
      DC.Brush.Color := col;
      DC.Pen.Color := clWhite;
      DC.Pen.Width := 1;
      DC.Rectangle(cx - 2, cy - 2, cx + 3, cy + 3);
    end;

  if cnt >= Length(FTraces[Which]) then
    begin
      cx := XOf(FBestTm[Which]);
      cy := YOf(FBestPh[Which]);
      DC.Brush.Style := bsClear;
      DC.Pen.Width := 2;
      DC.Pen.Color := clWhite;
      DC.Ellipse(cx - 8, cy - 8, cx + 9, cy + 9);
      DC.Pen.Color := dark;
      DC.Ellipse(cx - 7, cy - 7, cx + 8, cy + 8);
      DC.Brush.Style := bsSolid;
    end;
end;

procedure TLayaInjForm.DrawOverlay(DC: TCanvas);
var
  x, y: Integer;
  s: string;
begin
  // Machine setting cross. Labelled once only, so it does not collide with the
  // start marker when the two coincide.
  x := XOf(MACH_TM);
  y := YOf(MACH_PH);
  DC.Pen.Color := TColor($00606060);
  DC.Pen.Width := 2;
  DC.Brush.Style := bsClear;
  DC.MoveTo(x - 7, y);
  DC.LineTo(x + 8, y);
  DC.MoveTo(x, y - 7);
  DC.LineTo(x, y + 8);
  DC.Font.Name := 'Microsoft YaHei UI';
  DC.Font.Size := 8;
  DC.Font.Style := [];
  DC.Font.Color := TColor($00404040);
  if (Abs(FStartTm - MACH_TM) > 0.5) or (Abs(FStartPh - MACH_PH) > 0.5) then
    DC.TextOut(x + 10, y - 16, '机台参数');

  x := XOf(FStartTm);
  y := YOf(FStartPh);
  DC.Brush.Color := clWhite;
  DC.Pen.Color := TColor($00303030);
  DC.Pen.Width := 1;
  DC.Ellipse(x - 6, y - 6, x + 7, y + 7);
  DC.Brush.Style := bsClear;
  if (Abs(FStartTm - MACH_TM) <= 0.5) and (Abs(FStartPh - MACH_PH) <= 0.5) then
    DC.TextOut(x + 10, y + 4, Format('起点 = 机台参数 %.0f/%.0f → %.2f%%',
      [FStartTm, FStartPh, MoldReject(FStartTm, FStartPh)]))
  else
    DC.TextOut(x + 10, y + 4, Format('起点 %.0f/%.0f → %.2f%%',
      [FStartTm, FStartPh, MoldReject(FStartTm, FStartPh)]));

  if FHas[1] then
    begin
      if FPlaying and (FPlayWhich <> 1) then DrawTrace(DC, 1, Length(FTraces[1]))
      else if FPlaying then DrawTrace(DC, 1, FPlayCount)
      else DrawTrace(DC, 1, Length(FTraces[1]));
    end;
  if FHas[2] then
    begin
      if FPlaying and (FPlayWhich <> 2) then DrawTrace(DC, 2, Length(FTraces[2]))
      else if FPlaying then DrawTrace(DC, 2, FPlayCount)
      else DrawTrace(DC, 2, Length(FTraces[2]));
    end;

  DC.Brush.Style := bsSolid;
  DC.Brush.Color := TColor($00F2F4F7);
  DC.Pen.Color := TColor($00D0D4DA);
  DC.RoundRect(PR - 172, PB - 62, PR - 10, PB - 8, 8, 8);
  DC.Brush.Color := CL_NM;
  DC.Rectangle(PR - 162, PB - 52, PR - 154, PB - 44);
  DC.Font.Color := TColor($00404040);
  DC.TextOut(PR - 148, PB - 56, 'Nelder-Mead 试模点');
  DC.Brush.Color := CL_BO;
  DC.Rectangle(PR - 162, PB - 32, PR - 154, PB - 24);
  DC.TextOut(PR - 148, PB - 36, 'BOBYQA 试模点');

  if FPlaying then
    begin
      s := Format('正在试模 %d / %d', [FPlayCount, Length(FTraces[FPlayWhich])]);
      DC.Brush.Color := TColor($00E8EEF6);
      DC.Pen.Color := TColor($00B8C4D4);
      DC.RoundRect(PL + 8, PB - 34, PL + 190, PB - 8, 8, 8);
      DC.Font.Color := TColor($00A05A20);
      DC.TextOut(PL + 18, PB - 30, s);
    end;
end;

procedure TLayaInjForm.DrawStage;
begin
  if FBase = nil then Exit;
  if imgSurface = nil then Exit;
  if FWork = nil then
    begin
      FWork := TBitmap.Create;
      FWork.Width := IMG_W;
      FWork.Height := IMG_H;
      FWork.PixelFormat := pf32bit;
    end;
  FWork.Canvas.CopyRect(Rect(0, 0, IMG_W, IMG_H), FBase.Canvas,
    Rect(0, 0, IMG_W, IMG_H));
  DrawOverlay(FWork.Canvas);
  imgSurface.Picture.Assign(FWork);
end;

{ --------------------------------------------------------------- interact --- }

procedure TLayaInjForm.StageMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if (X < PL) or (X > PR) or (Y < PT) or (Y > PB) then Exit;
  FStartTm := TmOf(X);
  FStartPh := PhOf(Y);
  FHas[1] := False;
  FHas[2] := False;
  FPlaying := False;
  UpdateKpi;
  DrawStage;
  LogLine(Format('seed       : 起点改到 %.1f °C / %.1f MPa，这一组本身废品率 %.2f%%',
    [FStartTm, FStartPh, MoldReject(FStartTm, FStartPh)]));
end;

procedure TLayaInjForm.RunOpt(const Which: Integer);
var
  opt: TNloptOpt;
  x, lb, ub: TLVec;
  f: Double;
  r: TNloptResult;
  ctx: TOptCtx;
  alg: TNloptAlgorithm;
begin
  FillChar(ctx, SizeOf(ctx), 0);
  ctx.Trace := nil;
  ctx.Count := 0;
  SetLength(x, 2);
  x[0] := FStartTm;
  x[1] := FStartPh;
  SetLength(lb, 2);
  lb[0] := TM_MIN;
  lb[1] := PH_MIN;
  SetLength(ub, 2);
  ub[0] := TM_MAX;
  ub[1] := PH_MAX;

  LogLine(Format('probe      : which=%d start=%.1f/%.1f', [Which, x[0], x[1]]));
  if Which = 1 then alg := nlopt_LN_NELDERMEAD else alg := nlopt_LN_BOBYQA;
  opt := TNloptOpt.Create(alg, 2);
  try
    opt.Set_Lower_Bounds_Vec(lb);
    opt.Set_Upper_Bounds_Vec(ub);
    opt.Set_Min_Objective(@MoldObj, @ctx);
    opt.Set_Maxeval(400);
    opt.Set_Ftol_Rel(1E-7);
    opt.Set_Xtol_Rel(1E-4);
    r := opt.Optimize(x, f);
    LogLine(Format('probe      : done r=%d f=%.3f evals=%d trace=%d err=%s',
      [Ord(r), f, opt.Get_Num_Evals, ctx.Count, opt.Get_ErrMsg]));
  finally
    opt.Free;
  end;

  SetLength(ctx.Trace, ctx.Count);
  FTraces[Which] := ctx.Trace;
  FEvals[Which] := ctx.Count;
  FBestP[Which] := f;
  FBestTm[Which] := x[0];
  FBestPh[Which] := x[1];
  FHas[Which] := True;

  if Which = 1 then
    LogLine(Format('nm         : %d 模，落到 %.1f °C / %.1f MPa，废品率 %.2f%%（%s，%s）',
      [FEvals[1], FBestTm[1], FBestPh[1], FBestP[1],
       NLOPT_Result_To_String(r), IfThen(FBestP[1] <= TARGET, '达标', '未达标')]))
  else
    LogLine(Format('bobyqa     : %d 模，落到 %.1f °C / %.1f MPa，废品率 %.2f%%（%s，%s）',
      [FEvals[2], FBestTm[2], FBestPh[2], FBestP[2],
       NLOPT_Result_To_String(r), IfThen(FBestP[2] <= TARGET, '达标', '未达标')]));

  FPlayWhich := Which;
  FPlayCount := 0;
  FPlaying := True;
  UpdateKpi;
end;

procedure TLayaInjForm.btnNMClick(Sender: TObject);
begin
  RunOpt(1);
  DrawStage;
end;

procedure TLayaInjForm.btnBOClick(Sender: TObject);
begin
  RunOpt(2);
  DrawStage;
end;

procedure TLayaInjForm.btnBothClick(Sender: TObject);
begin
  RunOpt(1);
  RunOpt(2);
  FPlayWhich := 1;
  FPlayCount := 0;
  FPlaying := True;
  UpdateKpi;
  DrawStage;
end;

procedure TLayaInjForm.btnMachClick(Sender: TObject);
begin
  FStartTm := MACH_TM;
  FStartPh := MACH_PH;
  FHas[1] := False;
  FHas[2] := False;
  FPlaying := False;
  UpdateKpi;
  DrawStage;
  LogLine(Format('reset      : 回到机台参数 %.0f °C / %.0f MPa，废品率 %.2f%%',
    [FStartTm, FStartPh, MoldReject(FStartTm, FStartPh)]));
end;

{ ------------------------------------------------------------------ kpi --- }

function TLayaInjForm.BestIdx: Integer;
begin
  Result := 0;
  if FHas[1] and FHas[2] then
    begin
      if FBestP[1] <= FBestP[2] then Result := 1 else Result := 2;
    end
  else if FHas[1] then Result := 1
  else if FHas[2] then Result := 2;
end;

function TLayaInjForm.LocalKey: string;
var
  i: Integer;
  best: Double;
begin
  best := 99;
  for i := 1 to 2 do
    if FHas[i] and (FBestP[i] < best) then best := FBestP[i];
  if best > 90 then
    begin
      Result := 'manual';
      Exit;
    end;
  if best <= TARGET then
    begin
      if FHas[1] and FHas[2] then
        begin
          if FEvals[1] <= FEvals[2] then Result := 'nm' else Result := 'bobyqa';
        end
      else if FHas[1] then Result := 'nm' else Result := 'bobyqa';
    end
  else if best <= 6.0 then Result := 'manual'
  else Result := 'stop';
end;

function TLayaInjForm.VerdictText: string;
var
  i: Integer;
  best: Double;
begin
  best := 99;
  for i := 1 to 2 do
    if FHas[i] and (FBestP[i] < best) then best := FBestP[i];
  if best > 90 then
    Result := '还没试模：先放起点，再点一种算法'
  else if best <= TARGET then
    Result := Format('最好 %.2f%% ≤ 目标 %.1f%%，可以锁参数', [best, TARGET])
  else if best <= 6.0 then
    Result := Format('最好 %.2f%% 仍未到 %.1f%%：换浇口/改保压曲线再试', [best, TARGET])
  else
    Result := Format('最好也只有 %.2f%%：这台模具有问题，停机查', [best]);
end;

procedure TLayaInjForm.UpdateKpi;
var
  gap: Integer;
  q: Double;
begin
  lblV1.Caption := Format('%.0f °C / %.0f MPa → %.2f%%',
    [FStartTm, FStartPh, MoldReject(FStartTm, FStartPh)]);

  if FHas[1] then
    lblV2.Caption := Format('%d 模 → %.2f%%（%.1f 小时）',
      [FEvals[1], FBestP[1], FEvals[1] * MIN_PER_SHOT / 60])
  else
    lblV2.Caption := '未跑';

  if FHas[2] then
    lblV3.Caption := Format('%d 模 → %.2f%%（%.1f 小时）',
      [FEvals[2], FBestP[2], FEvals[2] * MIN_PER_SHOT / 60])
  else
    lblV3.Caption := '未跑';

  if FHas[1] and FHas[2] then
    begin
      gap := Abs(FEvals[1] - FEvals[2]);
      q := gap * MIN_PER_SHOT / 60;
      lblV4.Caption := Format('差 %d 模 ≈ %.1f 小时机台', [gap, q]);
    end
  else
    lblV4.Caption := '两种都跑才有对比';

  lblV5.Caption := VerdictText;
  if BestIdx = 0 then
    lblV5.Font.Color := CL_MUTE
  else if FBestP[BestIdx] <= TARGET then
    lblV5.Font.Color := CL_GOOD
  else
    lblV5.Font.Color := CL_BAD;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaInjForm.AttachService;
begin
  lblService.Caption := '服务：正在连接 ' + FConfig.Endpoint + ' …';
  FreeAndNil(FClient);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  if not FAttachTried then
    begin
      FAttachTried := True;
      FreeAndNil(FManager);
      FManager := TLayaServiceManager.Create(FConfig);
    end;
end;

procedure TLayaInjForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := '';
  ok := False;
  try
    if FClient.Connect then
      ok := True
    else if FManager <> nil then
      ok := FManager.Attach(msg) and FClient.Connect;
  except
    ok := False;
  end;
  FServiceReady := ok;
  if msg = '' then msg := 'no message';
  FLayaWhy := string(msg);
end;

procedure TLayaInjForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      LogLine('attach ok  : ' + FLayaWhy);
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
    end
  else
    begin
      LogLine('attach failed: ' + FLayaWhy);
      lblService.Caption := '服务：连接失败（' + FLayaWhy + '）';
    end;
end;

procedure TLayaInjForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaInjForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机定论：' + VerdictText;
      Exit;
    end;

  state := Format(
    'Injection moulding, PP, 2 cavity. Two knobs: melt temperature 40-90 C and ' +
    'packing pressure 20-70 MPa. Start point %.0f C / %.0f MPa gives %.2f%% rejects, ' +
    'target is %.1f%%. Nelder-Mead took %d shots to %.2f%%, BOBYQA took %d shots to %.2f%%. ' +
    'Both land on the same corner of the window; the only difference is how many ' +
    'test shots it costs. Question: whose result should the setter take to the ' +
    'machine first? Answer nm or bobyqa.',
    [FStartTm, FStartPh, MoldReject(FStartTm, FStartPh), TARGET,
     FEvals[1], FBestP[1], FEvals[2], FBestP[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition',
    'Decide which parameter set the setter should try first.');
  LayaChoiceOption(FQuestions.O['disposition'], 'nm', 'Take the Nelder-Mead parameter set');
  LayaChoiceOption(FQuestions.O['disposition'], 'bobyqa', 'Take the BOBYQA parameter set');

  LogLine(Format('advice     : local=%s', [LocalKey]));
  lblAdvice.Caption := '（laya 正在看两种算法的试模代价…）';
  TLayaBusy.Show(Self, '正在判先试哪组…', '模型看废品率与试模次数');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaInjForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaInjForm.AdviceDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key, local: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := '';
  p := 0;
  if FBatch.Ok and (FBatch.Count > 0) then
    begin
      res := FBatch.Item(0);
      if res.Ok then
        begin
          a := res.Answer('disposition');
          key := LowerCase(Trim(string(a.Choice)));
          p := a.ProbOf(key);
          FLayaPick := key;
          FTopProb := p;
          LogLine(Format('laya       : 候选 %s（%.2f）', [key, p]));
        end
      else
        LogLine('laya       : 判定失败 res.Ok=False');
    end
  else
    LogLine('laya       : 判定失败 ' + FLayaWhy);

  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机定论：' + VerdictText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '一致 → 就按这一组上机，首件留样。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以试模次数和废品率为准。' + LineEnding +
      '省下来的是机台时间，不是模型的信心。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaInjForm.SaveStatsCsv;
var
  sl: TStringList;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('start_tm_c|%.1f', [FStartTm]));
    sl.Add(Format('start_ph_mpa|%.1f', [FStartPh]));
    sl.Add(Format('start_reject_pct|%.3f', [MoldReject(FStartTm, FStartPh)]));
    sl.Add(Format('target_pct|%.1f', [TARGET]));
    sl.Add(Format('nm_shots|%d', [FEvals[1]]));
    sl.Add(Format('nm_best_pct|%.3f', [FBestP[1]]));
    sl.Add(Format('nm_tm_c|%.1f', [FBestTm[1]]));
    sl.Add(Format('nm_ph_mpa|%.1f', [FBestPh[1]]));
    sl.Add(Format('bobyqa_shots|%d', [FEvals[2]]));
    sl.Add(Format('bobyqa_best_pct|%.3f', [FBestP[2]]));
    sl.Add(Format('bobyqa_tm_c|%.1f', [FBestTm[2]]));
    sl.Add(Format('bobyqa_ph_mpa|%.1f', [FBestPh[2]]));
    sl.Add(Format('shot_gap|%d', [Abs(FEvals[1] - FEvals[2])]));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaInjForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ChangeFileExt(Application.ExeName, '') + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaInjForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaInjForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FPlaying then
    begin
      Inc(FPlayCount, 3);
      if FPlayCount >= Length(FTraces[FPlayWhich]) then
        begin
          FPlayCount := Length(FTraces[FPlayWhich]);
          FPlaying := False;
        end;
      DrawStage;
    end;

  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      RunOpt(1);
      RunOpt(2);
      FPlaying := False;
      UpdateKpi;
      DrawStage;
      Update;
      Application.ProcessMessages;
      LogLine(Format('selftest   : NM %d 模 → %.2f%%，BOBYQA %d 模 → %.2f%%，%s',
        [FEvals[1], FBestP[1], FEvals[2], FBestP[2], VerdictText]));
      LayaAuditLayout(Self, FBaseName, 1100);
      SaveScreenshot;
      SaveStatsCsv;
      Close;
    end;
end;

end.

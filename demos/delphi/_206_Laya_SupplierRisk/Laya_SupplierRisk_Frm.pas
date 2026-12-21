unit Laya_SupplierRisk_Frm;
// ============================================================================
//  _206_Laya_SupplierRisk - 供应商风险矩阵 · 钱花在哪、风险压在哪
//
//  Why this demo exists: a purchasing director has two lists that never sit on
//  the same page - annual spend per supplier, and how sick that supplier is.
//  Put them on one plane and the portfolio divides itself into four rooms:
//  strategic (big money, stable), bottleneck (little money, big risk),
//  leverage (big money, big risk) and routine. Click a bubble and the window
//  says what to do; laya reads the same numbers and proposes an action, the
//  local rule decides.
//
//  Files next to the exe:
//      _206_Laya_SupplierRisk_service.json
//      _206_Laya_SupplierRisk_data.csv  supplier|category|spend_k|risk|critical|single
//      _206_Laya_SupplierRisk_run.log
//      _206_Laya_SupplierRisk_stats.csv
//      _206_Laya_SupplierRisk_screen.png
//
//  Command line: -selftest  pick top supplier, screenshot, close
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Vcl.ComCtrls,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

type
  TSup = record
    Name, Cat: string;
    Spend, Risk: Double;
    Crit, Single: Integer;
  end;

  TLayaSupForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure MatrixMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  private
    FBaseName: string;
    FSup: array of TSup;
    FSel: Integer;
    FX, FY, FR: array of Integer;
    FMedSpend: Double;
    FMaxSpend: Double;
    FHighShare, FCR3: Double;
    FSingleCnt, FPending: Integer;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    pnlHeader, pnlLeft, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath: TLabel;
    lblMatCap, lblLegend, lblBarCap: TLabel;
    imgMatrix, imgBars: TImage;
    lblHighCap, lblHigh, lblSingleCap, lblSingle, lblCr3Cap, lblCr3, lblPendCap, lblPend: TLabel;
    btnConnect, btnAdvice: TButton;
    lblCard, lblAdvice: TLabel;
    mmoLog: TMemo;
    lblService: TLabel;
    procedure BuildUi;
    procedure LoadData;
    procedure Recalc;
    procedure DrawMatrix;
    procedure DrawBars;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    function TotalSpend: Double;
    function Quadrant(i: Integer): Integer;
    function QuadText(q: Integer): string;
    function LocalAction(i: Integer): string;
    function ActionText(const A: string): string;
    procedure ShowCard;
  end;

var
  LayaSupForm: TLayaSupForm;

implementation

{$R *.dfm}

const
  RISK_LINE = 60.0;
  CL_BG = $00F7F7F7;
  CL_INK = $00303030;
  CL_MUTE = $00807070;
  CL_AXIS = $00B0A090;
  CL_ACC = $00B05A00;
  CL_BAD = $002020D0;
  CL_GOOD = $00407A3C;
  CL_WARN = $003070E8;
  QUAD_COL: array[0..3] of TColor = ($00F2F8F0, $00EEF6EE, $00F8F2EC, $00FBF0F0);

{ ------------------------------------------------------------------ form --- }

procedure TLayaSupForm.FormCreate(Sender: TObject);
var
  i, best: Integer;
  pt: TPoint;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FStartTick := GetTickCount;
  FSel := 0;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '供应商风险矩阵 · 采购额 × 风险（VCL）';
  ClientWidth := 1240;
  ClientHeight := 880;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  BuildUi;

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  LoadData;

  FRunner := TLayaRunner.Create;
  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FLog.Write_(Format('data       : %d suppliers', [Length(FSup)]));

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  Recalc;

  // start on the biggest spender: that is where the money is
  best := 0;
  for i := 1 to High(FSup) do
    if FSup[i].Spend > FSup[best].Spend then best := i;
  FSel := best;
  DrawMatrix;
  ShowCard;
  LogLine(Format('portfolio  : %d suppliers, spend %.0f 万, high-risk share %.1f%%, CR3 %.1f%%',
    [Length(FSup), TotalSpend, FHighShare * 100, FCR3 * 100]));

  // debug anchor for the GUI driver: where the selected bubble sits in the form
  pt := imgMatrix.ClientToScreen(Point(0, 0));
  pt := Self.ScreenToClient(pt);
  LogLine(Format('anchor     : matrix client=%d,%d sel=%d,%d r=%d',
    [pt.X, pt.Y, FX[FSel], FY[FSel], FR[FSel]]));
end;

function TLayaSupForm.TotalSpend: Double;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(FSup) do Result := Result + FSup[i].Spend;
end;

procedure TLayaSupForm.LoadData;
var
  fn, line: string;
  sl: TStringList;
  i: Integer;
  f: TArray<string>;
begin
  SetLength(FSup, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';
  if not FileExists(fn) then Exit;
  sl := TStringList.Create;
  try
    sl.LoadFromFile(fn, TEncoding.UTF8);
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        if (line = '') or (line[1] = '#') then Continue;
        f := line.Split(['|']);
        if Length(f) < 6 then Continue;
        if SameText(Trim(f[0]), 'supplier') then Continue;
        SetLength(FSup, Length(FSup) + 1);
        with FSup[High(FSup)] do
          begin
            Name := Trim(f[0]);
            Cat := Trim(f[1]);
            Spend := StrToFloatDef(StringReplace(Trim(f[2]), ',', '.', []), 0);
            Risk := StrToFloatDef(StringReplace(Trim(f[3]), ',', '.', []), 0);
            Crit := StrToIntDef(Trim(f[4]), 3);
            Single := StrToIntDef(Trim(f[5]), 0);
          end;
      end;
  finally
    sl.Free;
  end;
  SetLength(FX, Length(FSup));
  SetLength(FY, Length(FSup));
  SetLength(FR, Length(FSup));
end;

procedure TLayaSupForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 96;
      BevelOuter := bvNone; Color := $00F2F4F7; ParentBackground := False;
    end;
  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8;
      Caption := '供应商风险矩阵（年采购额 × 风险分）';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 42; Width := 1200; Height := 20; AutoSize := False;
      Caption := '用途：采购额和风险分从来不在同一张表上。把 40 家供应商放到一个平面上，哪几家"花大钱还出事"一眼就点得出来。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 66; Width := 1200; Height := 20; AutoSize := False;
      Caption := '操作路径：① 点任意气泡 → 右边出这家供应商的档案与本机处置口径 → ② 点【让 laya 出处置建议】，看模型候选与规则是否一致';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 168; BevelOuter := bvNone;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1210; Height := 112;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 126; Width := 1200; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlLeft := TPanel.Create(Self);
  with pnlLeft do
    begin
      Parent := Self; Align := alLeft; Width := 900; BevelOuter := bvNone; Color := CL_BG;
    end;
  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Align := alClient; BevelOuter := bvNone; Color := CL_BG;
    end;

  lblMatCap := TLabel.Create(Self);
  with lblMatCap do
    begin
      Parent := pnlLeft; Left := 14; Top := 22; Width := 860; Height := 18; AutoSize := False;
      Caption := '横轴=年采购额（万元），纵轴=风险分（质量+交付+财务），气泡大小=关键度，红边=单一供应源';
      Font.Size := 9; Font.Color := CL_INK;
    end;
  imgMatrix := TImage.Create(Self);
  with imgMatrix do
    begin
      Parent := pnlLeft; Left := 12; Top := 42; Width := 876; Height := 424;
      OnMouseDown := MatrixMouseDown;
    end;
  lblLegend := TLabel.Create(Self);
  with lblLegend do
    begin
      Parent := pnlLeft; Left := 14; Top := 472; Width := 870; Height := 40; AutoSize := False;
      Caption := '四间屋子：左下=常规（钱少、事少）  左上=瓶颈（钱少、事大，最难换）  ' +
        '右下=战略（钱多、稳）  右上=杠杆（钱多、事大，先动它）';
      Font.Size := 9; Font.Color := CL_MUTE; WordWrap := True;
    end;
  lblBarCap := TLabel.Create(Self);
  with lblBarCap do
    begin
      Parent := pnlLeft; Left := 14; Top := 508; Width := 860; Height := 18; AutoSize := False;
      Caption := '四个象限的采购额（万元）';
      Font.Size := 9; Font.Color := CL_INK;
    end;
  imgBars := TImage.Create(Self);
  with imgBars do
    begin
      Parent := pnlLeft; Left := 12; Top := 528; Width := 876; Height := 84;
    end;

  lblHighCap := TLabel.Create(Self);
  with lblHighCap do
    begin
      Parent := pnlRight; Left := 18; Top := 22; Width := 200; Height := 18;
      Caption := '高风险支出占比'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblHigh := TLabel.Create(Self);
  with lblHigh do
    begin
      Parent := pnlRight; Left := 18; Top := 38; Width := 300; Height := 30;
      Caption := '--'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := CL_BAD;
    end;
  lblSingleCap := TLabel.Create(Self);
  with lblSingleCap do
    begin
      Parent := pnlRight; Left := 18; Top := 74; Width := 150; Height := 18;
      Caption := '单一供应源'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblSingle := TLabel.Create(Self);
  with lblSingle do
    begin
      Parent := pnlRight; Left := 18; Top := 90; Width := 150; Height := 26;
      Caption := '--'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblCr3Cap := TLabel.Create(Self);
  with lblCr3Cap do
    begin
      Parent := pnlRight; Left := 170; Top := 74; Width := 150; Height := 18;
      Caption := '前三家集中度'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblCr3 := TLabel.Create(Self);
  with lblCr3 do
    begin
      Parent := pnlRight; Left := 170; Top := 90; Width := 150; Height := 26;
      Caption := '--'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPendCap := TLabel.Create(Self);
  with lblPendCap do
    begin
      Parent := pnlRight; Left := 18; Top := 124; Width := 300; Height := 18;
      Caption := '需要处置（风险≥60）'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPend := TLabel.Create(Self);
  with lblPend do
    begin
      Parent := pnlRight; Left := 18; Top := 140; Width := 300; Height := 26;
      Caption := '--'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_WARN;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 18; Top := 178; Width := 150; Height := 32;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 178; Top := 178; Width := 176; Height := 32;
      Caption := '让 laya 出处置'; OnClick := btnAdviceClick;
    end;

  lblCard := TLabel.Create(Self);
  with lblCard do
    begin
      Parent := pnlRight; Left := 18; Top := 220; Width := 336; Height := 122; AutoSize := False;
      Caption := '（点左边的气泡）'; Font.Size := 9; Font.Color := CL_INK; WordWrap := True;
    end;
  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 18; Top := 350; Width := 336; Height := 170; AutoSize := False;
      Caption := '（点【让 laya 出处置】：模型读这家的指标给候选动作，本机按象限与单源与否定论）';
      Font.Size := 9; Font.Color := CL_INK; WordWrap := True;
    end;
end;

procedure TLayaSupForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    try
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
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
  if FSelfTest then
    begin
      Application.Terminate;
      PostQuitMessage(0);
    end;
end;

procedure TLayaSupForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  if FClient <> nil then FreeAndNil(FClient);
  if FManager <> nil then FreeAndNil(FManager);
  FreeAndNil(FStates);
  if FQuestions <> nil then FreeAndNil(FQuestions);
  if FLog <> nil then FreeAndNil(FLog);
end;

procedure TLayaSupForm.FormResize(Sender: TObject);
begin
  if Length(FSup) > 0 then
    begin
      DrawMatrix;
      DrawBars;
    end;
end;

procedure TLayaSupForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ ----------------------------------------------------------------- maths --- }

function TLayaSupForm.Quadrant(i: Integer): Integer;
begin
  if FSup[i].Spend >= FMedSpend then
    if FSup[i].Risk >= RISK_LINE then Result := 3 else Result := 2
  else
    if FSup[i].Risk >= RISK_LINE then Result := 1 else Result := 0;
end;

function TLayaSupForm.QuadText(q: Integer): string;
begin
  case q of
    0: Result := '常规';
    1: Result := '瓶颈';
    2: Result := '战略';
    3: Result := '杠杆';
  else
    Result := '?';
  end;
end;

function TLayaSupForm.LocalAction(i: Integer): string;
begin
  if (FSup[i].Single = 1) and (FSup[i].Risk >= RISK_LINE) then Exit('dual');
  if FSup[i].Single = 1 then Exit('qualify');
  if FSup[i].Risk >= 75 then Exit('replace');
  if FSup[i].Risk >= RISK_LINE then Exit('negotiate');
  Result := 'hold';
end;

function TLayaSupForm.ActionText(const A: string): string;
begin
  if A = 'dual' then Result := '立刻开发第二供应源'
  else if A = 'qualify' then Result := '一年内备份源、先做资格验证'
  else if A = 'replace' then Result := '招标替换或份额转移'
  else if A = 'negotiate' then Result := '约谈整改 + 价格与份额谈判'
  else Result := '维持，按季度复盘';
end;

procedure TLayaSupForm.Recalc;
var
  i, hi, single, pend: Integer;
  tot: Double;
  a: array of Double;
  j: Integer;
  v: Double;
begin
  tot := 0; hi := 0; single := 0; pend := 0;
  FMaxSpend := 0;
  for i := 0 to High(FSup) do
    begin
      tot := tot + FSup[i].Spend;
      if FSup[i].Risk >= RISK_LINE then
        begin
          hi := hi + 1;
          pend := pend + 1;
        end;
      if FSup[i].Single = 1 then Inc(single);
      if FSup[i].Spend > FMaxSpend then FMaxSpend := FSup[i].Spend;
    end;
  FSingleCnt := single;
  FPending := pend;
  SetLength(a, Length(FSup));
  for i := 0 to High(FSup) do a[i] := FSup[i].Spend;
  for i := 1 to High(a) do
    begin
      v := a[i]; j := i - 1;
      while (j >= 0) and (a[j] > v) do
        begin
          a[j + 1] := a[j]; Dec(j);
        end;
      a[j + 1] := v;
    end;
  if Length(a) > 0 then FMedSpend := a[Length(a) div 2];
  if tot > 0 then FCR3 := 0;
  // CR3 from the three largest
  if Length(a) >= 3 then
    begin
      // reuse sorted array: top three are the last three
      FCR3 := (a[High(a)] + a[High(a) - 1] + a[High(a) - 2]) / Max(1, tot);
    end;
  if tot > 0 then
    begin
      // high-risk spend share by money, not by count
      FHighShare := 0;
      for i := 0 to High(FSup) do
        if FSup[i].Risk >= RISK_LINE then FHighShare := FHighShare + FSup[i].Spend;
      FHighShare := FHighShare / tot;
    end;
  DrawBars;
  UpdateKpi;
end;

procedure TLayaSupForm.UpdateKpi;
begin
  lblHigh.Caption := Format('%.1f%%', [FHighShare * 100]);
  lblSingle.Caption := Format('%d 家', [FSingleCnt]);
  lblCr3.Caption := Format('%.1f%%', [FCR3 * 100]);
  lblPend.Caption := Format('%d 家', [FPending]);
end;

{ ----------------------------------------------------------------- charts -- }

procedure TLayaSupForm.DrawMatrix;
var
  bmp: TBitmap;
  w, h, x0, y0, pw, ph, i, px, py, r: Integer;
  sp, rk: Double;
  mx: Double;
begin
  if (imgMatrix = nil) or (imgMatrix.Width < 100) then Exit;
  if Length(FSup) = 0 then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgMatrix.Width;
    bmp.Height := imgMatrix.Height;
    w := bmp.Width; h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;

    x0 := 56; y0 := 16; pw := w - 76; ph := h - 46;
    mx := FMaxSpend * 1.08;
    if mx < 1 then mx := 1;

    // quadrant tinting
    px := x0 + Round(FMedSpend / mx * pw);
    py := y0 + Round((1 - RISK_LINE / 100) * ph);
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := QUAD_COL[0];
    bmp.Canvas.FillRect(Rect(x0, py, px, y0 + ph));
    bmp.Canvas.Brush.Color := QUAD_COL[1];
    bmp.Canvas.FillRect(Rect(x0, y0, px, py));
    bmp.Canvas.Brush.Color := QUAD_COL[2];
    bmp.Canvas.FillRect(Rect(px, py, x0 + pw, y0 + ph));
    bmp.Canvas.Brush.Color := QUAD_COL[3];
    bmp.Canvas.FillRect(Rect(px, y0, x0 + pw, py));
    bmp.Canvas.Brush.Style := bsClear;

    // axes + grid
    bmp.Canvas.Pen.Color := CL_AXIS;
    bmp.Canvas.MoveTo(x0, y0); bmp.Canvas.LineTo(x0, y0 + ph);
    bmp.Canvas.MoveTo(x0, y0 + ph); bmp.Canvas.LineTo(x0 + pw, y0 + ph);
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    for i := 0 to 5 do
      begin
        py := y0 + ph - i * ph div 5;
        bmp.Canvas.Pen.Color := $00E8E8E8;
        bmp.Canvas.MoveTo(x0, py); bmp.Canvas.LineTo(x0 + pw, py);
        bmp.Canvas.TextOut(16, py - 8, Format('%d', [i * 20]));
      end;
    for i := 0 to 4 do
      begin
        px := x0 + i * pw div 4;
        bmp.Canvas.Pen.Color := $00E8E8E8;
        bmp.Canvas.MoveTo(px, y0); bmp.Canvas.LineTo(px, y0 + ph);
        bmp.Canvas.TextOut(px - 10, y0 + ph + 4, Format('%.0f', [mx * i / 4]));
      end;

    // the two decision lines
    bmp.Canvas.Pen.Color := $00909090;
    bmp.Canvas.Pen.Style := psDash;
    px := x0 + Round(FMedSpend / mx * pw);
    bmp.Canvas.MoveTo(px, y0); bmp.Canvas.LineTo(px, y0 + ph);
    py := y0 + Round((1 - RISK_LINE / 100) * ph);
    bmp.Canvas.MoveTo(x0, py); bmp.Canvas.LineTo(x0 + pw, py);
    bmp.Canvas.Pen.Style := psSolid;

    // bubbles (draw the selected one last so it sits on top)
    for i := 0 to High(FSup) do
      begin
        if i = FSel then Continue;
        sp := FSup[i].Spend; rk := FSup[i].Risk;
        FX[i] := x0 + Round(sp / mx * pw);
        FY[i] := y0 + Round((1 - rk / 100) * ph);
        FR[i] := 5 + FSup[i].Crit * 2;
        bmp.Canvas.Brush.Style := bsSolid;
        if FSup[i].Single = 1 then
          bmp.Canvas.Brush.Color := $00C8C8F2
        else
          bmp.Canvas.Brush.Color := $00E8E0D0;
        bmp.Canvas.Pen.Color := IfThen(FSup[i].Single = 1, CL_BAD, $00A0A0A0);
        bmp.Canvas.Ellipse(FX[i] - FR[i], FY[i] - FR[i], FX[i] + FR[i], FY[i] + FR[i]);
      end;
    i := FSel;
    if (i >= 0) and (i <= High(FSup)) then
      begin
        sp := FSup[i].Spend; rk := FSup[i].Risk;
        FX[i] := x0 + Round(sp / mx * pw);
        FY[i] := y0 + Round((1 - rk / 100) * ph);
        FR[i] := 5 + FSup[i].Crit * 2;
        bmp.Canvas.Brush.Style := bsSolid;
        bmp.Canvas.Brush.Color := $00A0C8F0;
        bmp.Canvas.Pen.Color := CL_ACC;
        bmp.Canvas.Pen.Width := 2;
        bmp.Canvas.Ellipse(FX[i] - FR[i], FY[i] - FR[i], FX[i] + FR[i], FY[i] + FR[i]);
        bmp.Canvas.Pen.Width := 1;
      end;
    bmp.Canvas.Brush.Style := bsClear;

    // quadrant names
    bmp.Canvas.Font.Size := 9;
    bmp.Canvas.Font.Color := $00B0B0B0;
    bmp.Canvas.TextOut(x0 + 10, y0 + ph - 22, '常规');
    bmp.Canvas.TextOut(x0 + 10, y0 + 6, '瓶颈');
    bmp.Canvas.TextOut(x0 + pw - 60, y0 + ph - 22, '战略');
    bmp.Canvas.TextOut(x0 + pw - 60, y0 + 6, '杠杆');

    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    bmp.Canvas.TextOut(x0 + pw div 2 - 50, h - 16, '年采购额（万元）');
    bmp.Canvas.TextOut(4, 4, '风险分');
    imgMatrix.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaSupForm.DrawBars;
var
  bmp: TBitmap;
  w, h, q, i, bx, bw, by, bh: Integer;
  val: array[0..3] of Double;
  mx: Double;
begin
  if (imgBars = nil) or (imgBars.Width < 100) then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgBars.Width;
    bmp.Height := imgBars.Height;
    w := bmp.Width; h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;
    for q := 0 to 3 do val[q] := 0;
    for i := 0 to High(FSup) do
      val[Quadrant(i)] := val[Quadrant(i)] + FSup[i].Spend;
    mx := Max(Max(val[0], val[1]), Max(val[2], val[3]));
    if mx < 1 then mx := 1;
    bx := 70; bw := w - 170; bh := 13;
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Size := 8;
    for q := 0 to 3 do
      begin
        by := 4 + q * 20;
        bmp.Canvas.Font.Color := CL_INK;
        bmp.Canvas.TextOut(6, by, QuadText(q));
        bmp.Canvas.Brush.Style := bsSolid;
        bmp.Canvas.Brush.Color := $0080A0C8;
        bmp.Canvas.FillRect(Rect(bx, by, bx + Round(bw * val[q] / mx), by + bh));
        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.TextOut(bx + Round(bw * val[q] / mx) + 6, by, Format('%.0f', [val[q]]));
      end;
    imgBars.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaSupForm.ShowCard;
var
  i: Integer;
begin
  i := FSel;
  if (i < 0) or (i > High(FSup)) then Exit;
  lblCard.Caption := Format(
    '%s  ·  %s' + sLineBreak +
    '年采购额 %.0f 万元  风险 %.0f 分  关键度 %d/5' + sLineBreak +
    '单一供应源：%s' + sLineBreak +
    '所在象限：%s' + sLineBreak +
    '本机处置：%s',
    [FSup[i].Name, FSup[i].Cat, FSup[i].Spend, FSup[i].Risk, FSup[i].Crit,
     IfThen(FSup[i].Single = 1, '是', '否'),
     QuadText(Quadrant(i)),
     ActionText(LocalAction(i))]);
end;

procedure TLayaSupForm.MatrixMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, best: Integer;
  d, bd: Integer;
begin
  best := -1; bd := MaxInt;
  for i := 0 to High(FSup) do
    begin
      d := Round(Sqrt(Sqr(X - FX[i]) + Sqr(Y - FY[i])));
      if (d <= FR[i] + 6) and (d < bd) then
        begin
          bd := d; best := i;
        end;
    end;
  if best < 0 then Exit;
  FSel := best;
  DrawMatrix;
  ShowCard;
  LogLine(Format('select     : %s spend=%.0f risk=%.0f single=%d -> %s',
    [FSup[best].Name, FSup[best].Spend, FSup[best].Risk, FSup[best].Single,
     LocalAction(best)]));
end;

procedure TLayaSupForm.TimerTick(Sender: TObject);
var
  i, best: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      best := 0;
      for i := 1 to High(FSup) do
        if FSup[i].Spend > FSup[best].Spend then best := i;
      FSel := best;
      DrawMatrix;
      ShowCard;
      SaveStatsCsv;
      Close;
    end;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaSupForm.AttachService;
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

procedure TLayaSupForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
  except
    ok := False;
  end;
  FServiceReady := ok;
  if msg = '' then msg := 'no message';
  FLayaWhy := string(msg);
end;

procedure TLayaSupForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      LogLine('attach ok: ' + FLayaWhy);
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
    end
  else
    begin
      LogLine('attach failed: ' + FLayaWhy);
      lblService.Caption := '服务：连接失败（' + FLayaWhy + '）';
    end;
end;

procedure TLayaSupForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaSupForm.btnAdviceClick(Sender: TObject);
var
  i: Integer;
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  i := FSel;
  if (i < 0) or (i > High(FSup)) then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。矩阵和口径都是本机算的，' +
        '本机结论：' + ActionText(LocalAction(i));
      Exit;
    end;
  state := Format(
    'Supplier portfolio, %d suppliers, total annual spend %.0f (10k CNY). ' +
    'High-risk spend share %.1f%%, top-3 concentration %.1f%%, %d single-source suppliers. ' +
    'Selected supplier %s, category %s: annual spend %.0f, risk score %.0f out of 100, ' +
    'criticality %d of 5, single source %s, quadrant %s (spend vs median %.0f, risk line 60). ' +
    'Options: dual means develop a second source now; qualify means keep it but qualify a backup ' +
    'within a year; replace means tender it out or move the volume; negotiate means demand ' +
    'corrective action and renegotiate price and share; hold means keep and review quarterly. ' +
    'What should the buyer do with this supplier?',
    [Length(FSup), TotalSpend, FHighShare * 100, FCR3 * 100, FSingleCnt,
     FSup[i].Name, FSup[i].Cat, FSup[i].Spend, FSup[i].Risk, FSup[i].Crit,
     IfThen(FSup[i].Single = 1, 'yes', 'no'), QuadText(Quadrant(i)), FMedSpend]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'policy',
    'Pick the sourcing action for this supplier. Weigh spend, risk, criticality and ' +
    'single-source exposure, not the wording.');
  LayaChoiceOption(FQuestions.O['policy'], 'dual', 'Develop a second source now');
  LayaChoiceOption(FQuestions.O['policy'], 'qualify', 'Keep it, qualify a backup within a year');
  LayaChoiceOption(FQuestions.O['policy'], 'replace', 'Tender out or move the volume');
  LayaChoiceOption(FQuestions.O['policy'], 'negotiate', 'Corrective action plus price/share negotiation');
  LayaChoiceOption(FQuestions.O['policy'], 'hold', 'Keep and review quarterly');

  LogLine(Format('advice     : %s spend=%.0f risk=%.0f single=%d quad=%s',
    [FSup[i].Name, FSup[i].Spend, FSup[i].Risk, FSup[i].Single, QuadText(Quadrant(i))]));
  lblAdvice.Caption := '（laya 正在读这家供应商…）';
  TLayaBusy.Show(Self, '正在起草处置…', '模型读指标，给一个候选动作');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaSupForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaSupForm.AdviceDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key, local: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FBatch.Ok and (FBatch.Count > 0) then
    begin
      res := FBatch.Item(0);
      if res.Ok then
        begin
          a := res.Answer('policy');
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

  local := LocalAction(FSel);
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机规则：' + ActionText(local) +
        Format('（风险 %.0f，单源 %s）', [FSup[FSel].Risk,
         IfThen(FSup[FSel].Single = 1, '是', '否')]);
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := Format(
      'laya 候选：%s（%.0f%%）' + sLineBreak +
      '本机口径：%s' + sLineBreak +
      '两者一致 → 按这个动作派单。',
      [ActionText(key), p * 100, ActionText(local)])
  else
    lblAdvice.Caption := Format(
      'laya 候选：%s（%.0f%%）' + sLineBreak +
      '本机口径：%s（风险 %.0f，单源 %s）' + sLineBreak +
      '不吻合 → 以规则为准。' + sLineBreak +
      '单源与风险分是硬约束，措辞不改变断供概率。',
      [ActionText(key), p * 100, ActionText(local), FSup[FSel].Risk,
       IfThen(FSup[FSel].Single = 1, '是', '否')]);
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ------------------------------------------------------------------ files -- }

procedure TLayaSupForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('suppliers|%d', [Length(FSup)]));
    sl.Add(Format('total_spend_k|%.0f', [TotalSpend]));
    sl.Add(Format('high_risk_share_pct|%.1f', [FHighShare * 100]));
    sl.Add(Format('cr3_pct|%.1f', [FCR3 * 100]));
    sl.Add(Format('single_source|%d', [FSingleCnt]));
    sl.Add(Format('pending|%d', [FPending]));
    sl.Add(Format('selected|%s', [FSup[FSel].Name]));
    sl.Add(Format('selected_spend|%.0f', [FSup[FSel].Spend]));
    sl.Add(Format('selected_risk|%.0f', [FSup[FSel].Risk]));
    sl.Add('selected_quadrant|' + QuadText(Quadrant(FSel)));
    sl.Add('local_action|' + LocalAction(FSel));
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

end.

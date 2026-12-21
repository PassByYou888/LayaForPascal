unit Laya_ClinicQueue_Frm;
// ============================================================================
//  _205_Laya_ClinicQueue - 门诊候诊沙盘 · 四个医生还是五个
//
//  Why this demo exists: "waiting time is too long" is not a staffing argument.
//  This window replays one real walk-in day (100 patients, 08:00-16:00) through
//  a queue with 4, 5 or 6 doctors, draws every consultation as a bar on a
//  doctor-day Gantt, and puts the waiting distribution next to it. Change the
//  doctor count and the whole day reflows. laya reads the three outcomes and
//  proposes add / hold / reduce; the local rule applies the 85%-in-30-minutes
//  service target and has the final say.
//
//  Files next to the exe:
//      _205_Laya_ClinicQueue_service.json
//      _205_Laya_ClinicQueue_data.csv   patient|arrival_min|acuity|service_min
//      _205_Laya_ClinicQueue_run.log
//      _205_Laya_ClinicQueue_stats.csv
//      _205_Laya_ClinicQueue_screen.png
//
//  Command line: -selftest  simulate, screenshot, close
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
  TPatient = record
    Id: string;
    Arrive, Service, Start, Wait: Double;
    Acuity, Doctor: Integer;
  end;

  TLayaClinicForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnDocsClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  private
    FBaseName: string;
    FPatients: array of TPatient;
    FWork: array of TPatient;      // the simulated day
    FDocCount: Integer;
    FAvgWait, FMaxWait, FPct30, FUtil: Double;
    FPct30ByDoc: array[2..8] of Double;
    FAvgWaitByDoc: array[2..8] of Double;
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
    lblGanttCap, lblHistCap, lblNote: TLabel;
    imgGantt, imgHist: TImage;
    btn4, btn5, btn6: TButton;
    lblDocCap, lblDoc, lblWaitCap, lblWait, lblPctCap, lblPct, lblMaxCap, lblMax,
      lblUtilCap, lblUtil: TLabel;
    btnConnect, btnAdvice: TButton;
    lblAdvice: TLabel;
    lstCmp: TListBox;
    mmoLog: TMemo;
    lblService: TLabel;
    procedure BuildUi;
    procedure LoadData;
    procedure Simulate(nDoc: Integer; var Out_: TArray<TPatient>;
      out AvgWait, MaxWait, Pct30, Util: Double);
    procedure Rerun(nDoc: Integer);
    procedure DrawGantt;
    procedure DrawHist;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    function LocalVerdict: string;
    function VerdictText(const V: string): string;
  end;

var
  LayaClinicForm: TLayaClinicForm;

implementation

{$R *.dfm}

const
  DAY_MIN = 480;
  TARGET30 = 0.85;
  CL_BG = $00F7F7F7;
  CL_INK = $00303030;
  CL_MUTE = $00807070;
  CL_AXIS = $00B0A090;
  CL_ACC = $00B05A00;
  CL_GOOD = $00407A3C;
  CL_WARN = $003070E8;
  CL_BAD = $002020D0;
  ACU_COL: array[1..3] of TColor = ($002020D0, $003070E8, $00407A3C);

{ ------------------------------------------------------------------ form --- }

procedure TLayaClinicForm.FormCreate(Sender: TObject);
var
  k: Integer;
  a, b, c, u: Double;
  tmp: array of TPatient;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FDocCount := 5;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '门诊候诊沙盘 · 四个医生还是五个（VCL）';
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
  FLog.Write_(Format('data       : %d patients, mean service %.1f min',
    [Length(FPatients), 0.0]));

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  // pre-run 2..7 doctors for the comparison strip
  for k := 2 to 7 do
    begin
      Simulate(k, tmp, a, b, c, u);
      FPct30ByDoc[k] := c;
      FAvgWaitByDoc[k] := a;
    end;
  Rerun(5);
  LogLine('sim        : 100 patients, 08:00-16:00, target 85% within 30 min');
end;

procedure TLayaClinicForm.LoadData;
var
  fn, line: string;
  sl: TStringList;
  i: Integer;
  f: TArray<string>;
begin
  SetLength(FPatients, 0);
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
        if Length(f) < 4 then Continue;
        if SameText(Trim(f[0]), 'patient') then Continue;
        SetLength(FPatients, Length(FPatients) + 1);
        with FPatients[High(FPatients)] do
          begin
            Id := Trim(f[0]);
            Arrive := StrToFloatDef(StringReplace(Trim(f[1]), ',', '.', []), 0);
            Acuity := StrToIntDef(Trim(f[2]), 2);
            Service := StrToFloatDef(StringReplace(Trim(f[3]), ',', '.', []), 15);
          end;
      end;
  finally
    sl.Free;
  end;
end;

procedure TLayaClinicForm.BuildUi;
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
      Caption := '门诊候诊沙盘（一天 100 个号的排班试验）';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 42; Width := 1200; Height := 20; AutoSize := False;
      Caption := '用途："候诊太久"不是结论，是排队论的输入。这一屏把同一个门诊日放进 4 / 5 / 6 个医生的诊室，看每个号几点被叫进去。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 66; Width := 1200; Height := 20; AutoSize := False;
      Caption := '操作路径：① 点【4/5/6 位医生】重排这一天 → ② 看甘特图和等待分布怎么变 → ③ 点【让 laya 定编制】，模型给候选，本机按"85% 半小时内接诊"定论';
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
      Parent := Self; Align := alLeft; Width := 880; BevelOuter := bvNone; Color := CL_BG;
    end;
  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Align := alClient; BevelOuter := bvNone; Color := CL_BG;
    end;

  lblGanttCap := TLabel.Create(Self);
  with lblGanttCap do
    begin
      Parent := pnlLeft; Left := 14; Top := 22; Width := 820; Height := 18; AutoSize := False;
      Caption := '诊室时间轴（08:00–16:00，一行一位医生；红=急、橙=中、绿=轻）';
      Font.Size := 9; Font.Color := CL_INK;
    end;
  imgGantt := TImage.Create(Self);
  with imgGantt do
    begin
      Parent := pnlLeft; Left := 12; Top := 42; Width := 852; Height := 276;
    end;

  lblHistCap := TLabel.Create(Self);
  with lblHistCap do
    begin
      Parent := pnlLeft; Left := 14; Top := 326; Width := 820; Height := 18; AutoSize := False;
      Caption := '候诊时长分布（分钟；红虚线=30 分钟承诺线）';
      Font.Size := 9; Font.Color := CL_INK;
    end;
  imgHist := TImage.Create(Self);
  with imgHist do
    begin
      Parent := pnlLeft; Left := 12; Top := 346; Width := 852; Height := 150;
    end;
  lblNote := TLabel.Create(Self);
  with lblNote do
    begin
      Parent := pnlLeft; Left := 14; Top := 502; Width := 840; Height := 40; AutoSize := False;
      Caption := '模拟口径：100 个号 08:00–16:00 陆续到达，每位 6–45 分钟，取最早空出来的诊室；不含检查、复诊和午休。' +
        '数字只用来比较编制，不用来承诺某一天。';
      Font.Size := 8; Font.Color := CL_MUTE; WordWrap := True;
    end;

  btn4 := TButton.Create(Self);
  with btn4 do
    begin
      Parent := pnlLeft; Left := 12; Top := 552; Width := 120; Height := 30;
      Caption := '4 位医生'; OnClick := btnDocsClick; Tag := 4;
    end;
  btn5 := TButton.Create(Self);
  with btn5 do
    begin
      Parent := pnlLeft; Left := 140; Top := 552; Width := 120; Height := 30;
      Caption := '5 位医生'; OnClick := btnDocsClick; Tag := 5;
    end;
  btn6 := TButton.Create(Self);
  with btn6 do
    begin
      Parent := pnlLeft; Left := 268; Top := 552; Width := 120; Height := 30;
      Caption := '6 位医生'; OnClick := btnDocsClick; Tag := 6;
    end;

  lblDocCap := TLabel.Create(Self);
  with lblDocCap do
    begin
      Parent := pnlRight; Left := 18; Top := 22; Width := 200; Height := 18;
      Caption := '当前编制'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblDoc := TLabel.Create(Self);
  with lblDoc do
    begin
      Parent := pnlRight; Left := 18; Top := 38; Width := 300; Height := 28;
      Caption := '--'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblWaitCap := TLabel.Create(Self);
  with lblWaitCap do
    begin
      Parent := pnlRight; Left := 18; Top := 74; Width := 200; Height := 18;
      Caption := '平均等待'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblWait := TLabel.Create(Self);
  with lblWait do
    begin
      Parent := pnlRight; Left := 18; Top := 90; Width := 300; Height := 28;
      Caption := '--'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;
  lblPctCap := TLabel.Create(Self);
  with lblPctCap do
    begin
      Parent := pnlRight; Left := 18; Top := 126; Width := 260; Height := 18;
      Caption := '30 分钟内接诊'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPct := TLabel.Create(Self);
  with lblPct do
    begin
      Parent := pnlRight; Left := 18; Top := 142; Width := 300; Height := 28;
      Caption := '--'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_GOOD;
    end;
  lblMaxCap := TLabel.Create(Self);
  with lblMaxCap do
    begin
      Parent := pnlRight; Left := 18; Top := 176; Width := 150; Height := 18;
      Caption := '最长等待'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblMax := TLabel.Create(Self);
  with lblMax do
    begin
      Parent := pnlRight; Left := 18; Top := 192; Width := 150; Height := 26;
      Caption := '--'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblUtilCap := TLabel.Create(Self);
  with lblUtilCap do
    begin
      Parent := pnlRight; Left := 180; Top := 176; Width := 150; Height := 18;
      Caption := '医生利用率'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblUtil := TLabel.Create(Self);
  with lblUtil do
    begin
      Parent := pnlRight; Left := 180; Top := 192; Width := 150; Height := 26;
      Caption := '--'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 18; Top := 228; Width := 150; Height := 32;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 178; Top := 228; Width := 176; Height := 32;
      Caption := '让 laya 定编制'; OnClick := btnAdviceClick;
    end;
  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 18; Top := 270; Width := 330; Height := 96; AutoSize := False;
      Caption := '（点上面按钮：模型读三个编制的成绩给候选，本机按 85% 目标定论）';
      Font.Size := 9; Font.Color := CL_INK; WordWrap := True;
    end;
  lstCmp := TListBox.Create(Self);
  with lstCmp do
    begin
      Parent := pnlRight; Left := 18; Top := 374; Width := 336; Height := 150;
      Anchors := [akLeft, akTop, akRight];
      ItemHeight := 20; Font.Name := 'Consolas'; Font.Size := 9; IntegralHeight := False;
    end;
end;

procedure TLayaClinicForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaClinicForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  if FClient <> nil then FreeAndNil(FClient);
  if FManager <> nil then FreeAndNil(FManager);
  FreeAndNil(FStates);
  if FQuestions <> nil then FreeAndNil(FQuestions);
  if FLog <> nil then FreeAndNil(FLog);
end;

procedure TLayaClinicForm.FormResize(Sender: TObject);
begin
  if Length(FWork) > 0 then
    begin
      DrawGantt;
      DrawHist;
    end;
end;

procedure TLayaClinicForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ ------------------------------------------------------------- simulation -- }

procedure TLayaClinicForm.Simulate(nDoc: Integer; var Out_: TArray<TPatient>;
  out AvgWait, MaxWait, Pct30, Util: Double);
var
  free: array of Double;
  d, i, best: Integer;
  tEnd, srv: Double;
begin
  SetLength(free, nDoc);
  for d := 0 to nDoc - 1 do free[d] := 0;
  SetLength(Out_, Length(FPatients));
  tEnd := 0; srv := 0;
  for i := 0 to High(FPatients) do
    begin
      Out_[i] := FPatients[i];
      best := 0;
      for d := 1 to nDoc - 1 do
        if free[d] < free[best] then best := d;
      if free[best] < Out_[i].Arrive then
        Out_[i].Start := Out_[i].Arrive
      else
        Out_[i].Start := free[best];
      Out_[i].Wait := Out_[i].Start - Out_[i].Arrive;
      Out_[i].Doctor := best;
      free[best] := Out_[i].Start + Out_[i].Service;
      if free[best] > tEnd then tEnd := free[best];
      srv := srv + Out_[i].Service;
    end;

  AvgWait := 0; MaxWait := 0; Pct30 := 0;
  if Length(Out_) > 0 then
    begin
      for i := 0 to High(Out_) do
        begin
          AvgWait := AvgWait + Out_[i].Wait;
          if Out_[i].Wait > MaxWait then MaxWait := Out_[i].Wait;
          if Out_[i].Wait <= 30 then Pct30 := Pct30 + 1;
        end;
      AvgWait := AvgWait / Length(Out_);
      Pct30 := Pct30 / Length(Out_);
    end;
  if nDoc * DAY_MIN > 0 then Util := srv / (nDoc * DAY_MIN) else Util := 0;
end;

procedure TLayaClinicForm.Rerun(nDoc: Integer);
var
  a, b, c, u: Double;
begin
  FDocCount := nDoc;
  Simulate(nDoc, FWork, a, b, c, u);
  FAvgWait := a; FMaxWait := b; FPct30 := c; FUtil := u;
  DrawGantt;
  DrawHist;
  UpdateKpi;
  LogLine(Format('sim        : %d doctors, avg wait %.1f, within 30 min %.0f%%, max %.0f, util %.0f%%',
    [nDoc, a, c * 100, b, u * 100]));
end;

procedure TLayaClinicForm.btnDocsClick(Sender: TObject);
begin
  Rerun((Sender as TButton).Tag);
end;

{ ----------------------------------------------------------------- charts -- }

procedure TLayaClinicForm.DrawGantt;
var
  bmp: TBitmap;
  w, h, x0, y0, pw, rh, d, i, px, py, pw1: Integer;
  t, t1: Double;
begin
  if (imgGantt = nil) or (imgGantt.Width < 100) then Exit;
  if Length(FWork) = 0 then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgGantt.Width;
    bmp.Height := imgGantt.Height;
    w := bmp.Width; h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;

    x0 := 70; y0 := 22; pw := w - 90;
    rh := (h - y0 - 26) div FDocCount;
    if rh > 40 then rh := 40;

    // hour grid
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Size := 8;
    for i := 0 to 8 do
      begin
        px := x0 + i * pw div 8;
        bmp.Canvas.Pen.Color := IfThen(i = 0, CL_AXIS, $00E8E8E8);
        bmp.Canvas.MoveTo(px, y0 - 6);
        bmp.Canvas.LineTo(px, y0 + rh * FDocCount);
        bmp.Canvas.Font.Color := CL_MUTE;
        bmp.Canvas.TextOut(px - 12, y0 + rh * FDocCount + 4, Format('%d:00', [8 + i]));
      end;

    for d := 0 to FDocCount - 1 do
      begin
        py := y0 + d * rh;
        bmp.Canvas.Font.Color := CL_INK;
        bmp.Canvas.TextOut(10, py + rh div 2 - 8, Format('诊室 %d', [d + 1]));
      end;

    // consultations
    for i := 0 to High(FWork) do
      begin
        d := FWork[i].Doctor;
        if (d < 0) or (d >= FDocCount) then Continue;
        px := x0 + Round(FWork[i].Start / DAY_MIN * pw);
        t1 := FWork[i].Start + FWork[i].Service;
        if t1 > DAY_MIN then t1 := DAY_MIN;
        pw1 := x0 + Round(t1 / DAY_MIN * pw) - px;
        if pw1 < 2 then pw1 := 2;
        py := y0 + d * rh + 4;
        bmp.Canvas.Brush.Style := bsSolid;
        bmp.Canvas.Brush.Color := ACU_COL[EnsureRange(FWork[i].Acuity, 1, 3)];
        bmp.Canvas.FillRect(Rect(px, py, px + pw1, py + rh - 8));
        bmp.Canvas.Brush.Style := bsClear;
      end;

    // waiting stripes on the axis: a tick per patient who waited
    bmp.Canvas.Pen.Color := $00C0C0C0;
    for i := 0 to High(FWork) do
      if FWork[i].Wait > 30 then
        begin
          px := x0 + Round(FWork[i].Arrive / DAY_MIN * pw);
          bmp.Canvas.MoveTo(px, y0 - 6);
          bmp.Canvas.LineTo(px, y0 - 1);
        end;

    imgGantt.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaClinicForm.DrawHist;
var
  bmp: TBitmap;
  w, h, x0, y0, pw, ph, i, b, bw, bh, maxv: Integer;
  buckets: array[0..11] of Integer;
  wh: Double;
  px30: Integer;
begin
  if (imgHist = nil) or (imgHist.Width < 100) then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgHist.Width;
    bmp.Height := imgHist.Height;
    w := bmp.Width; h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;

    for i := 0 to 11 do buckets[i] := 0;
    maxv := 1;
    for i := 0 to High(FWork) do
      begin
        wh := FWork[i].Wait;
        b := Trunc(wh / 5);
        if wh >= 60 then b := 11;
        if b < 0 then b := 0;
        if b > 11 then b := 11;
        Inc(buckets[b]);
        if buckets[b] > maxv then maxv := buckets[b];
      end;

    x0 := 48; y0 := h - 24; pw := w - 66; ph := h - 42;
    bmp.Canvas.Pen.Color := CL_AXIS;
    bmp.Canvas.MoveTo(x0, y0); bmp.Canvas.LineTo(x0 + pw, y0);

    bw := pw div 12;
    for i := 0 to 11 do
      begin
        bh := Round(buckets[i] / maxv * ph * 0.92);
        bmp.Canvas.Brush.Style := bsSolid;
        if i <= 5 then
          bmp.Canvas.Brush.Color := $00689A5C
        else
          bmp.Canvas.Brush.Color := $003070E8;
        bmp.Canvas.FillRect(Rect(x0 + i * bw + 3, y0 - bh, x0 + i * bw + bw - 3, y0));
        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
        bmp.Canvas.Font.Size := 7;
        bmp.Canvas.Font.Color := CL_MUTE;
        if buckets[i] > 0 then
          bmp.Canvas.TextOut(x0 + i * bw + bw div 2 - 6, y0 - bh - 12, IntToStr(buckets[i]));
        if (i mod 2 = 0) then
          begin
            if i = 11 then
              bmp.Canvas.TextOut(x0 + i * bw - 4, y0 + 3, '60+')
            else
              bmp.Canvas.TextOut(x0 + i * bw, y0 + 3, Format('%d', [i * 5]));
          end;
      end;

    // the 30-minute promise line
    px30 := x0 + Round(30 / 60 * pw);
    bmp.Canvas.Pen.Color := CL_BAD;
    bmp.Canvas.Pen.Style := psDash;
    bmp.Canvas.MoveTo(px30, 6);
    bmp.Canvas.LineTo(px30, y0);
    bmp.Canvas.Pen.Style := psSolid;
    bmp.Canvas.Font.Color := CL_BAD;
    bmp.Canvas.TextOut(px30 + 4, y0 - ph - 6, '30 分钟承诺线');

    imgHist.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaClinicForm.UpdateKpi;
var
  k: Integer;
begin
  lblDoc.Caption := Format('%d 位医生', [FDocCount]);
  lblWait.Caption := Format('%.1f 分钟', [FAvgWait]);
  lblPct.Caption := Format('%.0f%%', [FPct30 * 100]);
  if FPct30 >= TARGET30 then lblPct.Font.Color := CL_GOOD else lblPct.Font.Color := CL_BAD;
  lblMax.Caption := Format('%.0f 分', [FMaxWait]);
  lblUtil.Caption := Format('%.0f%%', [FUtil * 100]);
  lstCmp.Items.BeginUpdate;
  try
    lstCmp.Items.Clear;
    for k := 2 to 7 do
      lstCmp.Items.Add(Format('%d 位  平均 %4.1f 分  达标 %3.0f%%%s',
        [k, FAvgWaitByDoc[k], FPct30ByDoc[k] * 100,
         IfThen(k = FDocCount, '  ← 当前', '')]));
  finally
    lstCmp.Items.EndUpdate;
  end;
end;

procedure TLayaClinicForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      Rerun(5);
      SaveStatsCsv;
      Close;
    end;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaClinicForm.AttachService;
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

procedure TLayaClinicForm.AttachWork;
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

procedure TLayaClinicForm.AttachDone;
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

procedure TLayaClinicForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

function TLayaClinicForm.LocalVerdict: string;
var
  up, dn: Double;
begin
  if FPct30 < TARGET30 then
    begin
      if FDocCount < 7 then
        begin
          up := FPct30ByDoc[FDocCount + 1];
          if up > FPct30 + 0.08 then Exit('add');
        end;
      Exit('hold');
    end;
  if FPct30 >= 0.95 then
    begin
      if FDocCount > 2 then
        begin
          dn := FPct30ByDoc[FDocCount - 1];
          if dn >= TARGET30 then Exit('reduce');
        end;
    end;
  Result := 'hold';
end;

function TLayaClinicForm.VerdictText(const V: string): string;
begin
  if V = 'add' then Result := '加一位医生'
  else if V = 'reduce' then Result := '减一位医生'
  else Result := '维持现编制';
end;

procedure TLayaClinicForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。仿真和图表都是本机算的，' +
        '但编制建议要模型读成绩。本机结论：' + VerdictText(LocalVerdict);
      Exit;
    end;
  state := Format(
    'Outpatient clinic, one walk-in day 08:00-16:00, 100 patients, mean consultation 18 minutes. ' +
    'With %d doctors: average wait %.1f minutes, %.0f%% of patients seen within 30 minutes, ' +
    'longest wait %.0f minutes, doctor utilisation %.0f%%. ' +
    'With %d doctors: %.0f%% within 30 minutes, average wait %.1f. ' +
    'With %d doctors: %.0f%% within 30 minutes, average wait %.1f. ' +
    'The service target is 85%% of patients seen within 30 minutes. ' +
    'Options: add one doctor, hold the current roster, or reduce one doctor.',
    [FDocCount, FAvgWait, FPct30 * 100, FMaxWait, FUtil * 100,
     Min(7, FDocCount + 1), FPct30ByDoc[Min(7, FDocCount + 1)] * 100,
     FAvgWaitByDoc[Min(7, FDocCount + 1)],
     Max(2, FDocCount - 1), FPct30ByDoc[Max(2, FDocCount - 1)] * 100,
     FAvgWaitByDoc[Max(2, FDocCount - 1)]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'policy',
    'Pick the staffing decision that meets the 85% within 30 minutes target without ' +
    'over-staffing the day. Read the numbers, not the tone.');
  LayaChoiceOption(FQuestions.O['policy'], 'add', 'Add one doctor');
  LayaChoiceOption(FQuestions.O['policy'], 'hold', 'Keep the current roster');
  LayaChoiceOption(FQuestions.O['policy'], 'reduce', 'Reduce one doctor');

  LogLine(Format('advice     : docs=%d pct30=%.3f avg=%.1f', [FDocCount, FPct30, FAvgWait]));
  lblAdvice.Caption := '（laya 正在读三个编制的成绩…）';
  TLayaBusy.Show(Self, '正在算编制…', '模型读成绩，给一个候选');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaClinicForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaClinicForm.AdviceDone;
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

  local := LocalVerdict;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机规则：' + VerdictText(local) +
        Format('（达标率 %.0f%%，目标 %.0f%%）', [FPct30 * 100, TARGET30 * 100]);
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := Format(
      'laya 候选：%s %.0f%%' + sLineBreak +
      '本机规则：%s' + sLineBreak +
      '→ 两者一致，按这个编制报。',
      [VerdictText(key), p * 100, VerdictText(local)])
  else
    lblAdvice.Caption := Format(
      'laya 候选：%s %.0f%%' + sLineBreak +
      '本机规则：%s（达标率 %.0f%%）' + sLineBreak +
      '→ 不吻合（模型只给 %.0f%%）。以规则为准：%s。' + sLineBreak +
      '85% 半小时是服务承诺，模型的措辞不改变排队。',
      [VerdictText(key), p * 100, VerdictText(local), FPct30 * 100, p * 100,
       VerdictText(local)]);
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ------------------------------------------------------------------ files -- }

procedure TLayaClinicForm.SaveStatsCsv;
var
  sl: TStringList;
  k: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('patients|%d', [Length(FPatients)]));
    sl.Add(Format('doctors|%d', [FDocCount]));
    sl.Add(Format('avg_wait_min|%.1f', [FAvgWait]));
    sl.Add(Format('max_wait_min|%.1f', [FMaxWait]));
    sl.Add(Format('within_30_pct|%.1f', [FPct30 * 100]));
    sl.Add(Format('utilisation_pct|%.1f', [FUtil * 100]));
    sl.Add('doc|avg_wait|within30');
    for k := 2 to 7 do
      sl.Add(Format('%d|%.1f|%.1f', [k, FAvgWaitByDoc[k], FPct30ByDoc[k] * 100]));
    sl.Add('target_pct|85');
    sl.Add('local_verdict|' + LocalVerdict);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

end.

unit Laya_CreditScore_Frm;
// ============================================================================
//  _202_Laya_CreditScorecard - 信贷审批台 · 评分卡阈值与坏账的取舍
//
//  Why this demo exists: a scorecard is useless until somebody chooses the
//  cut-off. Move it up and you reject good customers; move it down and the bad
//  debt eats the margin. This window makes that trade-off physical: one slider,
//  three live pictures (score distribution, ROC, profit curve) and four numbers
//  a credit manager actually reports. Everything numeric is local Pascal;
//  laya only reads the metrics and drafts a policy candidate, which the local
//  rule then confirms or overrules - the same division of labour as _200.
//
//  Files next to the exe:
//      _202_Laya_CreditScorecard_service.json
//      _202_Laya_CreditScorecard_data.csv   app|income_k|dti|delinq|score|default
//      _202_Laya_CreditScorecard_run.log
//      _202_Laya_CreditScorecard_stats.csv
//      _202_Laya_CreditScorecard_screen.png
//
//  Command line: -selftest  recompute, screenshot, close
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
  Laya.Async, Laya.Vcl.Bridge,
  Laya.Stat;

type
  TCreditRow = record
    App: string;
    Income, Dti, Delinq: Double;
    Score: Integer;
    Bad: Boolean;
  end;

  TLayaCreditForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure tbCutChange(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
  private
    FBaseName: string;
    FRows: array of TCreditRow;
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
    // metrics of the current cut-off
    FApprove, FBadInApprove, FProfitK, FAuc, FKs: Double;
    FBinsGood, FBinsBad: array[0..21] of Integer;
    FProfitCurve: array[0..110] of Double;
    FRocX, FRocY: array[0..110] of Double;
    // controls
    pnlHeader, pnlLeft, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath: TLabel;
    lblHistCap, lblRocCap, lblProfitCap: TLabel;
    imgHist, imgRoc, imgProfit: TImage;
    lblCutCap, lblCutValue: TLabel;
    tbCut: TTrackBar;
    lblApproveCap, lblApprove, lblBadCap, lblBad, lblProfitCap2, lblProfit,
      lblAucCap, lblAuc, lblAdvice: TLabel;
    btnAdvice, btnConnect: TButton;
    mmoLog: TMemo;
    lblService: TLabel;
    sbMain: TStatusBar;
    procedure BuildUi;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure RecalcAll;
    procedure DrawHist;
    procedure DrawRoc;
    procedure DrawProfit;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    function TotalBad: Integer;
    function ProfitAt(const Cut: Integer): Double;
    function LocalVerdict: string;
    function VerdictText(const V: string): string;
  end;

var
  LayaCreditForm: TLayaCreditForm;

implementation

{$R *.dfm}

const
  SCORE_MIN = 300;
  SCORE_MAX = 850;
  BIN_W = 25;
  COST_GOOD = 1200.0;    // yuan earned on a good loan
  COST_BAD = 8000.0;     // yuan lost on a default
  CL_BG = $00F7F7F7;
  CL_CARD = clWhite;
  CL_INK = $00303030;
  CL_MUTE = $00807070;
  CL_GOOD = $00327D32;
  CL_BAD = $002828C6;
  CL_AXIS = $00B0A090;

function FmtPct(V: Double): string;
begin
  Result := Format('%.1f%%', [V * 100]);
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaCreditForm.FormCreate(Sender: TObject);
var
  fn, line: string;
  sl: TStringList;
  i: Integer;
  f: TArray<string>;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FTopProb := 0;
  FLayaWhy := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '信贷审批台 · 评分卡阈值与坏账的取舍（VCL）';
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

  FRunner := TLayaRunner.Create;
  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  SetLength(FRows, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';
  if FileExists(fn) then
    begin
      sl := TStringList.Create;
      try
        sl.LoadFromFile(fn, TEncoding.UTF8);
        for i := 0 to sl.Count - 1 do
          begin
            line := Trim(sl[i]);
            if (line = '') or (line[1] = '#') then
              Continue;
            f := line.Split(['|']);
            if Length(f) < 6 then
              Continue;
            if SameText(Trim(f[0]), 'app') then
              Continue;
            SetLength(FRows, Length(FRows) + 1);
            with FRows[High(FRows)] do
              begin
                App := Trim(f[0]);
                Income := StrToFloatDef(StringReplace(Trim(f[1]), ',', '.', []), 0);
                Dti := StrToFloatDef(StringReplace(Trim(f[2]), ',', '.', []), 0);
                Delinq := StrToFloatDef(StringReplace(Trim(f[3]), ',', '.', []), 0);
                Score := Trunc(StrToFloatDef(Trim(f[4]), 600));
                Bad := Trim(f[5]) = '1';
              end;
          end;
      finally
        sl.Free;
      end;
    end;
  FLog.Write_(Format('data       : %d 位申请人 from %s_data.csv', [Length(FRows), FBaseName]));

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  RecalcAll;
  LogLine(Format('scorecard  : n=%d bad=%d AUC=%.3f KS=%.3f',
    [Length(FRows), TotalBad, FAuc, FKs]));
  if sbMain <> nil then
    sbMain.SimpleText := '拖动阈值看取舍：当前 cutoff = ' + IntToStr(tbCut.Position);
end;

procedure TLayaCreditForm.BuildUi;
var
  p: TPanel;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self;
      Align := alTop;
      Height := 96;
      BevelOuter := bvNone;
      Color := $00F2F4F7;
      ParentBackground := False;
    end;
  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader;
      Left := 16; Top := 8;
      Caption := '信贷审批台（评分卡 × 阈值取舍）';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader;
      Left := 16; Top := 42; Width := 1200; Height := 20; AutoSize := False;
      Caption := '用途：同一个评分卡，阈值放高就少坏账、多拒好客户；放低就多放款、多吃坏账。这一个窗口把这条曲线摊开给你选。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader;
      Left := 16; Top := 66; Width := 1200; Height := 20; AutoSize := False;
      Caption := '操作路径：① 拖动右侧阈值滑杆 → 三张图与四个指标即时变化 → ② 点【让 laya 写审批建议】，看模型候选与本机规则是否一致';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self;
      Align := alBottom;
      Height := 190;
      BevelOuter := bvNone;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom;
      Left := 12; Top := 128; Width := 1200; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom;
      Left := 12; Top := 8; Width := 1210; Height := 112;
      Anchors := [akLeft, akTop, akRight];
      ReadOnly := True;
      ScrollBars := ssBoth;
      WordWrap := False;
      Font.Name := 'Consolas';
      Font.Size := 9;
    end;

  pnlLeft := TPanel.Create(Self);
  with pnlLeft do
    begin
      Parent := Self;
      Align := alLeft;
      Width := 820;
      BevelOuter := bvNone;
      Color := CL_BG;
    end;
  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self;
      Align := alClient;
      BevelOuter := bvNone;
      Color := CL_BG;
    end;

  lblHistCap := TLabel.Create(Self);
  with lblHistCap do
    begin
      Parent := pnlLeft;
      Left := 12; Top := 8; Width := 500; Height := 22; AutoSize := False;
      Caption := '评分分布（绿=按时还款，红=坏账；竖线是当前阈值）';
      Font.Size := 9; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  imgHist := TImage.Create(Self);
  with imgHist do
    begin
      Parent := pnlLeft;
      Left := 12; Top := 32; Width := 796; Height := 300;
      Stretch := True;
    end;

  lblRocCap := TLabel.Create(Self);
  with lblRocCap do
    begin
      Parent := pnlLeft;
      Left := 12; Top := 340; Width := 380; Height := 20; AutoSize := False;
      Caption := 'ROC（这条卡把好人和坏人分得有多开）';
      Font.Size := 9; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  imgRoc := TImage.Create(Self);
  with imgRoc do
    begin
      Parent := pnlLeft;
      Left := 12; Top := 362; Width := 390; Height := 220;
      Stretch := True;
    end;

  lblProfitCap := TLabel.Create(Self);
  with lblProfitCap do
    begin
      Parent := pnlLeft;
      Left := 414; Top := 340; Width := 390; Height := 20; AutoSize := False;
      Caption := '每千人收益随阈值的变化（圆点是当前位置）';
      Font.Size := 9; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  imgProfit := TImage.Create(Self);
  with imgProfit do
    begin
      Parent := pnlLeft;
      Left := 414; Top := 362; Width := 394; Height := 220;
      Stretch := True;
    end;

  lblCutCap := TLabel.Create(Self);
  with lblCutCap do
    begin
      Parent := pnlRight;
      Left := 16; Top := 14; Width := 380; Height := 20; AutoSize := False;
      Caption := '审批阈值（分数 ≥ 阈值才放款）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblCutValue := TLabel.Create(Self);
  with lblCutValue do
    begin
      Parent := pnlRight;
      Left := 16; Top := 34; Width := 380; Height := 46; AutoSize := False;
      Caption := '640';
      Font.Size := 30; Font.Style := [fsBold]; Font.Color := $00B05A00;
    end;
  tbCut := TTrackBar.Create(Self);
  with tbCut do
    begin
      Parent := pnlRight;
      Left := 16; Top := 84; Width := 380; Height := 40;
      Min := SCORE_MIN; Max := SCORE_MAX; Position := 600;
      Frequency := 25; TickStyle := tsNone;
      OnChange := tbCutChange;
    end;

  lblApproveCap := TLabel.Create(Self);
  with lblApproveCap do
    begin
      Parent := pnlRight; Left := 16; Top := 138; Width := 180; Height := 20;
      Caption := '通过率'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblApprove := TLabel.Create(Self);
  with lblApprove do
    begin
      Parent := pnlRight; Left := 150; Top := 130; Width := 240; Height := 34;
      Caption := '--'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := CL_GOOD;
    end;

  lblBadCap := TLabel.Create(Self);
  with lblBadCap do
    begin
      Parent := pnlRight; Left := 16; Top := 180; Width := 180; Height := 20;
      Caption := '放款里坏账率'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblBad := TLabel.Create(Self);
  with lblBad do
    begin
      Parent := pnlRight; Left := 150; Top := 172; Width := 240; Height := 34;
      Caption := '--'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := CL_BAD;
    end;

  lblProfitCap2 := TLabel.Create(Self);
  with lblProfitCap2 do
    begin
      Parent := pnlRight; Left := 16; Top := 222; Width := 180; Height := 20;
      Caption := '每千人收益（万元）'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblProfit := TLabel.Create(Self);
  with lblProfit do
    begin
      Parent := pnlRight; Left := 150; Top := 214; Width := 240; Height := 34;
      Caption := '--'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $00B05A00;
    end;

  lblAucCap := TLabel.Create(Self);
  with lblAucCap do
    begin
      Parent := pnlRight; Left := 16; Top := 264; Width := 180; Height := 20;
      Caption := '区分度 AUC / KS'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblAuc := TLabel.Create(Self);
  with lblAuc do
    begin
      Parent := pnlRight; Left := 150; Top := 258; Width := 240; Height := 30;
      Caption := '--'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 306; Width := 170; Height := 32;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 196; Top := 306; Width := 200; Height := 32;
      Caption := '让 laya 写审批建议'; OnClick := btnAdviceClick;
    end;
  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight;
      Left := 16; Top := 350; Width := 380; Height := 250; AutoSize := False;
      Caption := '（点上面的按钮，模型读这组指标，给一个候选政策；本机规则有最终否决权）';
      Font.Size := 10; Font.Color := CL_INK; WordWrap := True;
    end;

  // no status bar: the one-line hint duplicates lblService and the panel edge
  // kept painting a stray blue rule over the log
  sbMain := nil;
end;

procedure TLayaCreditForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then
    Exit;
  FClosing := True;
  try
    try
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
    except
      on E: Exception do
        LogLine('screen error: ' + E.Message);
    end;
    try
      SaveStatsCsv;
    except
      on E: Exception do
        LogLine('stats error: ' + E.Message);
    end;
    if (FClient <> nil) and FClient.Connected then
      FClient.Disconnect;
  except
    on E: Exception do
      LogLine('close error: ' + E.ClassName + ': ' + E.Message);
  end;
  if FSelfTest then
    begin
      Application.Terminate;
      PostQuitMessage(0);
    end;
end;

procedure TLayaCreditForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  if FClient <> nil then FreeAndNil(FClient);
  if FManager <> nil then FreeAndNil(FManager);
  FreeAndNil(FStates);
  if FQuestions <> nil then FreeAndNil(FQuestions);
  if FLog <> nil then FreeAndNil(FLog);
end;

procedure TLayaCreditForm.FormResize(Sender: TObject);
begin
  if sbMain <> nil then
    sbMain.SetBounds(0, ClientHeight - sbMain.Height, ClientWidth, sbMain.Height);
  if Length(FRows) > 0 then
    begin
      DrawHist;
      DrawRoc;
      DrawProfit;
    end;
end;

procedure TLayaCreditForm.LogLine(const S: string);
begin
  if FLog <> nil then
    FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaCreditForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      tbCut.Position := 650;
      RecalcAll;
      SaveStatsCsv;
      Close;
    end;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaCreditForm.AttachService;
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

procedure TLayaCreditForm.AttachWork;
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
  if msg = '' then
    msg := 'no message';
  FLayaWhy := string(msg);
end;

procedure TLayaCreditForm.AttachDone;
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

procedure TLayaCreditForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then
    Exit;
  if FAttachPending then
    Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

{ ----------------------------------------------------------------- maths --- }

function TLayaCreditForm.TotalBad: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(FRows) do
    if FRows[i].Bad then Inc(Result);
end;

function TLayaCreditForm.ProfitAt(const Cut: Integer): Double;
var
  k: Integer;
begin
  k := (Cut - SCORE_MIN) div 5;
  if k < 0 then k := 0;
  if k > 110 then k := 110;
  Result := FProfitCurve[k];
end;

function TLayaCreditForm.LocalVerdict: string;
var
  p0, pUp, pDn: Double;
begin
  // The rule reads the slope of the profit curve, not a slogan: if moving the
  // cut-off 25 points either way buys at least 0.2 万 per 1000 applicants, that
  // is the direction; otherwise the current cut-off is already at the plateau.
  p0 := ProfitAt(tbCut.Position);
  pUp := ProfitAt(Min(SCORE_MAX, tbCut.Position + 25));
  pDn := ProfitAt(Max(SCORE_MIN, tbCut.Position - 25));
  if pUp > p0 + 0.2 then
    Result := 'tighten'
  else if pDn > p0 + 0.2 then
    Result := 'loosen'
  else
    Result := 'hold';
end;

function TLayaCreditForm.VerdictText(const V: string): string;
begin
  if V = 'tighten' then Result := '收紧（提高阈值）'
  else if V = 'loosen' then Result := '放宽（降低阈值）'
  else Result := '维持当前阈值';
end;

procedure TLayaCreditForm.RecalcAll;
var
  i, b, cut, k: Integer;
  s: TDoubleArray;
  bad: TBoolArray;
  nGoodApp, nBadApp, nGoodRej, nBadRej: Integer;
  totalGood, totalBad: Integer;
begin
  if Length(FRows) = 0 then
    Exit;
  for b := 0 to 21 do
    begin
      FBinsGood[b] := 0;
      FBinsBad[b] := 0;
    end;
  SetLength(s, Length(FRows));
  SetLength(bad, Length(FRows));
  for i := 0 to High(FRows) do
    begin
      s[i] := FRows[i].Score;
      bad[i] := FRows[i].Bad;
      b := (FRows[i].Score - SCORE_MIN) div BIN_W;
      if b < 0 then b := 0;
      if b > 21 then b := 21;
      if FRows[i].Bad then Inc(FBinsBad[b]) else Inc(FBinsGood[b]);
    end;
  // The score runs the other way round from a risk probability: high score is
  // good. StatAUC expects "higher means the event", so invert it.
  FAuc := 1 - StatAUC(s, bad);
  FKs := StatKS(s, bad);

  cut := tbCut.Position;
  nGoodApp := 0; nBadApp := 0; nGoodRej := 0; nBadRej := 0;
  for i := 0 to High(FRows) do
    if FRows[i].Score >= cut then
      begin
        if FRows[i].Bad then Inc(nBadApp) else Inc(nGoodApp);
      end
    else
      begin
        if FRows[i].Bad then Inc(nBadRej) else Inc(nGoodRej);
      end;
  FApprove := (nGoodApp + nBadApp) / Length(FRows);
  if nGoodApp + nBadApp = 0 then
    FBadInApprove := 0
  else
    FBadInApprove := nBadApp / (nGoodApp + nBadApp);
  FProfitK := (nGoodApp * COST_GOOD - nBadApp * COST_BAD) / Length(FRows) * 1000.0 / 10000.0;

  // profit sweep for the curve, cut from 300 to 850 step 5
  for k := 0 to 110 do
    begin
      cut := SCORE_MIN + k * 5;
      nGoodApp := 0; nBadApp := 0;
      for i := 0 to High(FRows) do
        if FRows[i].Score >= cut then
          if FRows[i].Bad then Inc(nBadApp) else Inc(nGoodApp);
      FProfitCurve[k] := (nGoodApp * COST_GOOD - nBadApp * COST_BAD) / Length(FRows) * 1000.0 / 10000.0;
    end;

  // ROC points: the decision is "reject below the cut-off", so the curve walks
  // from no rejection (300) to rejecting everybody (850).
  totalBad := 0;
  totalGood := 0;
  for i := 0 to High(FRows) do
    if FRows[i].Bad then Inc(totalBad) else Inc(totalGood);
  for k := 0 to 110 do
    begin
      cut := SCORE_MIN + k * 5;
      nGoodRej := 0; nBadRej := 0;
      for i := 0 to High(FRows) do
        if FRows[i].Score < cut then
          begin
            if FRows[i].Bad then Inc(nBadRej) else Inc(nGoodRej);
          end;
      if totalBad > 0 then FRocY[k] := nBadRej / totalBad else FRocY[k] := 0;
      if totalGood > 0 then FRocX[k] := nGoodRej / totalGood else FRocX[k] := 0;
    end;

  UpdateKpi;
  DrawHist;
  DrawRoc;
  DrawProfit;
end;

procedure TLayaCreditForm.UpdateKpi;
begin
  lblCutValue.Caption := IntToStr(tbCut.Position);
  lblApprove.Caption := FmtPct(FApprove);
  lblBad.Caption := FmtPct(FBadInApprove);
  lblProfit.Caption := Format('%.1f', [FProfitK]);
  lblAuc.Caption := Format('AUC %.3f   KS %.3f', [FAuc, FKs]);
  if FBadInApprove > 0.10 then
    lblBad.Font.Color := CL_BAD
  else
    lblBad.Font.Color := CL_GOOD;
end;

procedure TLayaCreditForm.tbCutChange(Sender: TObject);
begin
  if Length(FRows) = 0 then
    Exit;
  RecalcAll;
  if sbMain <> nil then
  sbMain.SimpleText := Format('阈值 %d：通过 %s，坏账 %s，每千人收益 %.1f 万元',
    [tbCut.Position, FmtPct(FApprove), FmtPct(FBadInApprove), FProfitK]);
end;

{ ----------------------------------------------------------------- charts -- }

procedure TLayaCreditForm.DrawHist;
var
  bmp: TBitmap;
  w, h, i, maxv, x0, y0, plotW, plotH, bw, x, gh, bh: Integer;
  cut: Integer;
begin
  if (imgHist = nil) or (imgHist.Width < 80) then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgHist.Width;
    bmp.Height := imgHist.Height;
    w := bmp.Width; h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;
    x0 := 48; y0 := h - 30; plotW := w - 70; plotH := h - 55;

    maxv := 1;
    for i := 0 to 21 do
      if FBinsGood[i] + FBinsBad[i] > maxv then maxv := FBinsGood[i] + FBinsBad[i];

    bmp.Canvas.Pen.Color := CL_AXIS;
    bmp.Canvas.MoveTo(x0, y0); bmp.Canvas.LineTo(x0 + plotW, y0);
    bmp.Canvas.MoveTo(x0, y0); bmp.Canvas.LineTo(x0, y0 - plotH);

    // y grid
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    for i := 0 to 4 do
      begin
        bh := y0 - plotH * i div 4;
        bmp.Canvas.Pen.Color := $00E6E6E6;
        bmp.Canvas.MoveTo(x0 + 1, bh); bmp.Canvas.LineTo(x0 + plotW, bh);
        bmp.Canvas.TextOut(4, bh - 8, IntToStr(maxv * i div 4));
      end;

    bw := plotW div 22;
    bmp.Canvas.Brush.Style := bsSolid;
    for i := 0 to 21 do
      begin
        bmp.Canvas.Brush.Style := bsSolid;
        gh := FBinsGood[i] * plotH div maxv;
        bh := FBinsBad[i] * plotH div maxv;
        if bw < 3 then bw := 3;
        x := x0 + i * plotW div 22;
        bmp.Canvas.Brush.Color := CL_GOOD;
        bmp.Canvas.FillRect(Rect(x + 1, y0 - gh, x + bw - 1, y0));
        bmp.Canvas.Brush.Color := CL_BAD;
        bmp.Canvas.FillRect(Rect(x + 1, y0 - gh - bh, x + bw - 1, y0 - gh));
        if (i mod 4) = 0 then
          begin
            bmp.Canvas.Brush.Style := bsClear;
            bmp.Canvas.Font.Color := CL_MUTE;
            bmp.Canvas.TextOut(x - 6, y0 + 6, IntToStr(SCORE_MIN + i * BIN_W));
          end;
      end;

    bmp.Canvas.Brush.Style := bsClear;
    // cutoff line
    cut := tbCut.Position;
    x := x0 + (cut - SCORE_MIN) * plotW div (SCORE_MAX - SCORE_MIN);
    bmp.Canvas.Pen.Color := $00B05A00;
    bmp.Canvas.Pen.Width := 2;
    bmp.Canvas.MoveTo(x, y0); bmp.Canvas.LineTo(x, y0 - plotH);
    bmp.Canvas.Pen.Width := 1;
    bmp.Canvas.Font.Color := $00B05A00;
    bmp.Canvas.Font.Style := [fsBold];
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(Min(x + 2, w - 64), y0 - plotH + 1, Min(x + 62, w - 2), y0 - plotH + 18));
    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.TextOut(Min(x + 4, w - 60), y0 - plotH + 2, 'cut ' + IntToStr(cut));
    bmp.Canvas.Font.Style := [];

    bmp.Canvas.Font.Color := CL_MUTE;
    bmp.Canvas.TextOut(x0 + plotW div 2 - 20, h - 18, '评分');
    bmp.Canvas.TextOut(4, 4, '人数');
    imgHist.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaCreditForm.DrawRoc;
var
  bmp: TBitmap;
  w, h, x0, y0, pw, ph, k, px, py: Integer;
begin
  if (imgRoc = nil) or (imgRoc.Width < 80) then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgRoc.Width;
    bmp.Height := imgRoc.Height;
    w := bmp.Width; h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;
    x0 := 42; y0 := h - 30; pw := w - 62; ph := h - 52;

    bmp.Canvas.Pen.Color := CL_AXIS;
    bmp.Canvas.MoveTo(x0, y0); bmp.Canvas.LineTo(x0 + pw, y0);
    bmp.Canvas.MoveTo(x0, y0); bmp.Canvas.LineTo(x0, y0 - ph);

    bmp.Canvas.Pen.Color := $00D0D0D0;
    bmp.Canvas.MoveTo(x0, y0); bmp.Canvas.LineTo(x0 + pw, y0 - ph);
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    bmp.Canvas.TextOut(x0 + pw - 60, y0 - 16, '随机猜测');
    bmp.Canvas.TextOut(x0 + pw div 2 - 20, h - 18, '误拒好客户');
    bmp.Canvas.TextOut(2, 6, '抓到的坏账');

    bmp.Canvas.Pen.Color := $00B05A00;
    bmp.Canvas.Pen.Width := 2;
    for k := 0 to 110 do
      begin
        px := x0 + Round(FRocX[k] * pw);
        py := y0 - Round(FRocY[k] * ph);
        if k = 0 then bmp.Canvas.MoveTo(px, py) else bmp.Canvas.LineTo(px, py);
      end;
    bmp.Canvas.Pen.Width := 1;

    // current cut marker
    k := (tbCut.Position - SCORE_MIN) div 5;
    if (k >= 0) and (k <= 110) then
      begin
        px := x0 + Round(FRocX[k] * pw);
        py := y0 - Round(FRocY[k] * ph);
        bmp.Canvas.Brush.Style := bsSolid;
        bmp.Canvas.Brush.Color := CL_BAD;
        bmp.Canvas.Ellipse(px - 4, py - 4, px + 4, py + 4);
        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.Font.Color := CL_BAD;
        bmp.Canvas.TextOut(Min(px + 6, w - 70), Max(py - 16, 2),
          Format('TPR %.0f%%', [FRocY[k] * 100]));
      end;
    bmp.Canvas.Font.Color := CL_MUTE;
    bmp.Canvas.TextOut(w - 96, 6, Format('AUC %.3f', [FAuc]));
    imgRoc.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaCreditForm.DrawProfit;
var
  bmp: TBitmap;
  w, h, x0, y0, pw, ph, k, px, py, mn, mx: Integer;
  vmin, vmax, v: Double;
begin
  if (imgProfit = nil) or (imgProfit.Width < 80) then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgProfit.Width;
    bmp.Height := imgProfit.Height;
    w := bmp.Width; h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;
    x0 := 52; y0 := h - 30; pw := w - 72; ph := h - 52;

    vmin := FProfitCurve[0];
    vmax := FProfitCurve[0];
    for k := 1 to 110 do
      begin
        if FProfitCurve[k] < vmin then vmin := FProfitCurve[k];
        if FProfitCurve[k] > vmax then vmax := FProfitCurve[k];
      end;
    if vmax - vmin < 1 then vmax := vmin + 1;

    bmp.Canvas.Pen.Color := CL_AXIS;
    bmp.Canvas.MoveTo(x0, y0); bmp.Canvas.LineTo(x0 + pw, y0);
    bmp.Canvas.MoveTo(x0, y0); bmp.Canvas.LineTo(x0, y0 - ph);

    // zero line when the curve crosses it
    if (vmin < 0) and (vmax > 0) then
      begin
        py := y0 - Round((0 - vmin) / (vmax - vmin) * ph);
        bmp.Canvas.Pen.Color := $00C0C0C0;
        bmp.Canvas.MoveTo(x0, py); bmp.Canvas.LineTo(x0 + pw, py);
        bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
        bmp.Canvas.Font.Size := 8;
        bmp.Canvas.Font.Color := CL_MUTE;
        bmp.Canvas.TextOut(6, py - 8, '0');
      end;

    bmp.Canvas.Pen.Color := $00B05A00;
    bmp.Canvas.Pen.Width := 2;
    for k := 0 to 110 do
      begin
        v := FProfitCurve[k];
        px := x0 + k * pw div 110;
        py := y0 - Round((v - vmin) / (vmax - vmin) * ph);
        if k = 0 then bmp.Canvas.MoveTo(px, py) else bmp.Canvas.LineTo(px, py);
      end;
    bmp.Canvas.Pen.Width := 1;

    k := (tbCut.Position - SCORE_MIN) div 5;
    if (k >= 0) and (k <= 110) then
      begin
        px := x0 + k * pw div 110;
        py := y0 - Round((FProfitCurve[k] - vmin) / (vmax - vmin) * ph);
        bmp.Canvas.Brush.Style := bsSolid;
        bmp.Canvas.Brush.Color := $00B05A00;
        bmp.Canvas.Ellipse(px - 5, py - 5, px + 5, py + 5);
        bmp.Canvas.Brush.Style := bsClear;
      end;

    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    bmp.Canvas.TextOut(2, 6, Format('%.0f 万', [vmax]));
    bmp.Canvas.TextOut(2, y0 - 14, Format('%.0f', [vmin]));
    bmp.Canvas.TextOut(x0 + pw div 2 - 20, h - 18, '阈值');
    imgProfit.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

{ ------------------------------------------------------------------ laya --- }

procedure TLayaCreditForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  dti, inc, dq: Double;
  i: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then
    Exit;
  if FAttachPending then
    Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。数值计算不受影响，' +
        '但这条建议要模型读指标。';
      Exit;
    end;
  inc := 0; dti := 0; dq := 0;
  for i := 0 to High(FRows) do
    begin
      inc := inc + FRows[i].Income;
      dti := dti + FRows[i].Dti;
      dq := dq + FRows[i].Delinq;
    end;
  if Length(FRows) > 0 then
    begin
      inc := inc / Length(FRows);
      dti := dti / Length(FRows);
      dq := dq / Length(FRows);
    end;
  state := Format(
    'Credit scorecard, %d applicants, %.1f%% bad overall. Average income %.1f k, ' +
    'average debt-to-income %.3f, average delinquencies %.2f. ' +
    'At cutoff %d the approval rate is %.1f%% and the bad rate among approved is %.1f%%. ' +
    'Expected profit is %.1f ten-thousand yuan per 1000 applicants. AUC %.3f, KS %.3f. ' +
    'Portfolio guardrails: the cut-off is chosen on profit, not on a bad-rate slogan. ' +
    'Raising the cut-off by 25 points adds %.1f ten-thousand yuan per 1000 applicants, ' +
    'lowering it by 25 points adds %.1f. Tighten when raising buys at least 0.2, ' +
    'loosen when lowering buys at least 0.2, otherwise hold. Which policy does this cut-off call for?',
    [Length(FRows), (TotalBad / Max(1, Length(FRows))) * 100, inc, dti, dq,
     tbCut.Position, FApprove * 100, FBadInApprove * 100, FProfitK, FAuc, FKs,
     ProfitAt(Min(SCORE_MAX, tbCut.Position + 25)) - FProfitK,
     ProfitAt(Max(SCORE_MIN, tbCut.Position - 25)) - FProfitK]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'policy',
    'Pick the portfolio policy the guardrails point to. Tighten means raise the cut-off, ' +
    'loosen means lower it, hold means leave it. Read the numbers, not the wording.');
  LayaChoiceOption(FQuestions.O['policy'], 'tighten', 'Raise the cut-off, reject more applicants');
  LayaChoiceOption(FQuestions.O['policy'], 'hold', 'Keep the current cut-off');
  LayaChoiceOption(FQuestions.O['policy'], 'loosen', 'Lower the cut-off, approve more applicants');

  LogLine(Format('laya       : cutoff=%d approve=%.3f bad=%.3f profit=%.1f',
    [tbCut.Position, FApprove, FBadInApprove, FProfitK]));
  lblAdvice.Caption := '（laya 正在读这组指标…）';
  TLayaBusy.Show(Self, '正在起草…', '模型读指标，给一个候选政策');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaCreditForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do
      FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaCreditForm.AdviceDone;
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
        '（坏账率 ' + FmtPct(FBadInApprove) + '，通过率 ' + FmtPct(FApprove) + '）';
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := Format(
      'laya 候选：%s %.0f%%' + sLineBreak +
      '本机规则：%s' + sLineBreak +
      '→ 两者一致，按这个方向调阈值。',
      [VerdictText(key), p * 100, VerdictText(local)])
  else
    lblAdvice.Caption := Format(
      'laya 候选：%s %.0f%%' + sLineBreak +
      '本机规则：%s' + sLineBreak +
      '→ 不吻合（模型只给 %.0f%%）。以规则为准：%s。' + sLineBreak +
      '阈值门槛是硬约束，模型的措辞不改变坏账账。',
      [VerdictText(key), p * 100, VerdictText(local), p * 100, VerdictText(local)]);
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ------------------------------------------------------------------ files -- }

procedure TLayaCreditForm.SaveStatsCsv;
var
  sl: TStringList;
  i, nb: Integer;
begin
  sl := TStringList.Create;
  try
    nb := 0;
    for i := 0 to High(FRows) do
      if FRows[i].Bad then Inc(nb);
    sl.Add('metric|value');
    sl.Add(Format('n|%d', [Length(FRows)]));
    sl.Add(Format('bad_total|%d', [nb]));
    sl.Add(Format('cutoff|%d', [tbCut.Position]));
    sl.Add(Format('approve_pct|%.2f', [FApprove * 100]));
    sl.Add(Format('bad_in_approve_pct|%.2f', [FBadInApprove * 100]));
    sl.Add(Format('profit_per_1000k|%.2f', [FProfitK]));
    sl.Add(Format('auc|%.4f', [FAuc]));
    sl.Add(Format('ks|%.4f', [FKs]));
    sl.Add('local_verdict|' + LocalVerdict);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

end.

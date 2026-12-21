unit Laya_AqlSampling_Frm;
// ============================================================================
//  _194_Laya_AqlSampling - incoming inspection is a negotiation, not a test.
//
//  Every sampling plan is a trade: sample more and you pay inspection cost,
//  sample less and you accept bad lots. The only honest way to argue about it
//  is the operating characteristic curve - the probability of accepting a lot
//  as a function of how bad the lot really is - plus the two risks that curve
//  implies at the quality levels the two sides actually care about:
//      alpha  producer's risk, 1 - Pa(AQL)
//      beta   consumer's risk, Pa(LTPD)
//
//  So this window is parameter driven. Change the lot size, the sample or the
//  acceptance number and the curve family, the AOQ curve and the plan table all
//  recompute 300 ms later, with no run button in the way.
//
//  Where laya is used is deliberately different from the earlier demos: it is
//  asked to pull the defect count out of the inspector's handwritten note
//  ("外观 3 件划伤" -> 3), and that extracted number is compared with the count
//  the clerk keyed into the sheet. Extraction, not classification - a mismatch
//  is an argument for re-keying the row, never for changing a plan.
//
//  Files, all next to the exe:
//      _194_Laya_AqlSampling_service.json   endpoint
//      _194_Laya_AqlSampling_data.csv       lot|N|n|Ac|defects|remark
//      _194_Laya_AqlSampling_run.log        event log
//      _194_Laya_AqlSampling_stats.csv      plan table and OC grid
//      _194_Laya_AqlSampling_screen.png     screenshot on close
//
//  Command line: -selftest  attach, compute, screenshot, close
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Vcl.ComCtrls,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge,
  Laya.Stat, Laya.Chart;

type
  { One archived lot: what the plan was, what it found, and what the inspector
    scribbled next to it. }
  TAqlRow = record
    Lot: string;
    LotSize, SampSize, AccNum, Defects: Integer;
    Remark: string;
  end;

  { A candidate single-sampling plan and the risks it carries. }
  TAqlPlan = record
    SampSize, AccNum: Integer;
    Alpha, Beta, Aoql: Double;
    Pass: Boolean;
  end;

  TLayaAqlForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    lblTableCaption: TLabel;
    mmoTable: TMemo;
    lblLogCaption: TLabel;
    mmoLog: TMemo;
    pnlLeft: TPanel;
    lblParamCaption: TLabel;
    lblLot: TLabel;
    edLot: TEdit;
    lblSamp: TLabel;
    edSamp: TEdit;
    lblAcc: TLabel;
    edAcc: TEdit;
    lblAql: TLabel;
    edAql: TEdit;
    lblLtpd: TLabel;
    edLtpd: TEdit;
    lblRisk: TLabel;
    lblDataCaption: TLabel;
    mmoData: TMemo;
    lblService: TLabel;
    btnConnect: TButton;
    btnRun: TButton;
    pnlRight: TPanel;
    lblMainCaption: TLabel;
    imgMain: TImage;
    lblMainNote: TLabel;
    lblSecondCaption: TLabel;
    imgSecond: TImage;
    lblSecondNote: TLabel;
    sbMain: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
    procedure ParamChanged(Sender: TObject);
  private
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FBaseName: string;
    FTimer: TTimer;
    FSelfTest: Boolean;
    FServiceReady: Boolean;
    FAttachTried: Boolean;
    FShotTick: Integer;
    FStartTick: Cardinal;
    FRunDoneTick: Cardinal;
    FRunner: TLayaRunner;
    FRows: array of TAqlRow;
    FRendered: Boolean;
    FLoading: Boolean;
    FPending: Boolean;
    FPendingTick: Cardinal;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: Cardinal;
    FBatch: TLayaBatchResult;
    FStates: TStringList;
    FQuestions: TZ_JsonObject;
    // plan parameters
    FLotSize, FSampSize, FAccNum: Integer;
    FAql, FLtpd: Double;
    // results
    FBuilt: Boolean;
    FAlpha, FBeta, FAoql, FAoqlP: Double;
    FPaAql, FPaLtpd: Double;
    FGridP, FPaCur, FAoqCur: TDoubleArray;
    FPlans: array of TAqlPlan;
    FMinSamp, FMinAcc: Integer;
    FMinAlpha, FMinBeta: Double;
    FMinFound: Boolean;
    // laya extraction
    FRemarkIdx: array of Integer;
    FLayaAsked, FLayaAgree, FLayaMiss: Integer;
    FLayaCount: array of Integer;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadRows;
    procedure LoadParams;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure Recompute;
    procedure RunLaya;
    procedure EvalWork;
    procedure EvalDone;
    procedure RenderAll;
    procedure DrawOc;
    procedure DrawAoq;
    procedure FillTable;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
    procedure UpdateBusy;
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaAqlForm: TLayaAqlForm;

implementation

{$R *.dfm}

const
  SELFTEST_RUN_DELAY = 2400;
  SELFTEST_SETTLE = 1800;
  ATTACH_GIVE_UP_MS = 3000;
  DEBOUNCE_MS = 300;
  CAND_SAMP: array [0 .. 3] of Integer = (50, 80, 125, 200);

{ ------------------------------------------------------------------ maths --- }

{ log C(n, k), stable for the sizes a sampling plan ever uses }
function LnChoose(Total, Take: Integer): Double;
begin
  if (Take < 0) or (Take > Total) then
    Exit(-1E300);
  Result := StatLogGamma(Total + 1) - StatLogGamma(Take + 1) - StatLogGamma(Total - Take + 1);
end;

{ P(X <= Acc) for X ~ Binomial(Samp, P) }
function BinomCdf(Samp, Acc: Integer; P: Double): Double;
var
  k: Integer;
  T: Double;
begin
  if Acc >= Samp then
    Exit(1);
  if P <= 0 then
    Exit(1);
  if P >= 1 then
    Exit(0);
  Result := 0;
  for k := 0 to Acc do
    begin
      T := Exp(LnChoose(Samp, k) + k * Ln(P) + (Samp - k) * Ln(1 - P));
      Result := Result + T;
    end;
  if Result > 1 then
    Result := 1;
end;

{ P(X <= Acc) for X ~ Hypergeometric(Lot, D, Samp), D = round(Lot*P).
  Kept in log space: C(Lot, Samp) is far outside Double range at Lot = 2000. }
function HyperCdf(Lot, Samp, Acc: Integer; P: Double): Double;
var
  D, k, kLo, kHi: Integer;
  LnDen, LnT, MaxLn: Double;
  Terms: array of Double;
  i, m: Integer;
begin
  D := Round(Lot * P);
  if D < 0 then
    D := 0;
  if D > Lot then
    D := Lot;
  LnDen := LnChoose(Lot, Samp);
  kLo := Max(0, Samp - (Lot - D));
  kHi := Min(Acc, Min(Samp, D));
  if kHi < kLo then
    Exit(0);
  m := kHi - kLo + 1;
  SetLength(Terms, m);
  MaxLn := -1E300;
  for i := 0 to m - 1 do
    begin
      k := kLo + i;
      LnT := LnChoose(D, k) + LnChoose(Lot - D, Samp - k) - LnDen;
      Terms[i] := LnT;
      if LnT > MaxLn then
        MaxLn := LnT;
    end;
  Result := 0;
  for i := 0 to m - 1 do
    Result := Result + Exp(Terms[i] - MaxLn);
  Result := Result * Exp(MaxLn);
  if Result > 1 then
    Result := 1;
  if Result < 0 then
    Result := 0;
end;

{ Acceptance probability of the plan at true lot fraction P. Binomial when the
  lot is large against the sample, hypergeometric when it is not: on a small lot
  taking 20 of 200 is not a rare event and the two answers diverge. }
function ReceiveProb(Lot, Samp, Acc: Integer; P: Double): Double;
begin
  if (Samp <= 0) or (Samp >= Lot) then
    Exit(IfThen(P * Lot <= Acc, 1.0, 0.0));
  if Lot <= 10 * Samp then
    Result := HyperCdf(Lot, Samp, Acc, P)
  else
    Result := BinomCdf(Samp, Acc, P);
end;

{ AOQ: fraction defective in what actually ships. Accepted lots carry their p
  through (less the sample already inspected), rejected lots are screened and
  contribute nothing. }
function AoqAt(Lot, Samp, Acc: Integer; P: Double): Double;
begin
  Result := P * ReceiveProb(Lot, Samp, Acc, P) * (Lot - Samp) / Lot;
end;

{ Smallest single-sampling plan that honours both risks, searched rather than
  guessed: n in steps of 5 up to 800, Ac 0..20. This is the number an inspector
  actually wants - "how many do I have to look at". }
procedure FindMinPlan(Lot: Integer; Aql, Ltpd: Double;
  out Samp, Acc: Integer; out Alpha, Beta: Double; out Found: Boolean);
var
  ns, ac: Integer;
  pa, pb: Double;
begin
  Samp := 0;
  Acc := 0;
  Alpha := 1;
  Beta := 1;
  Found := False;
  ns := 10;
  while ns <= Min(800, Lot) do
    begin
      for ac := 0 to 20 do
        begin
          if ac > ns then
            Break;
          pa := ReceiveProb(Lot, ns, ac, Aql);
          pb := ReceiveProb(Lot, ns, ac, Ltpd);
          if (1 - pa <= 0.05) and (pb <= 0.10) then
            begin
              Samp := ns;
              Acc := ac;
              Alpha := 1 - pa;
              Beta := pb;
              Found := True;
              Exit;
            end;
        end;
      Inc(ns, 5);
    end;
end;

{ ------------------------------------------------------------------ plumbing - }

procedure TLayaAqlForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FRendered := False;
  FBuilt := False;
  FPending := False;
  FLoading := True;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  mmoLog.Lines.Clear;
  mmoTable.Lines.Clear;
  lblMainNote.Caption := '尚未计算：改参数会自动重算，也可以点【重新计算方案】。';
  lblSecondNote.Caption := '';
  lblRisk.Caption := '风险：待计算';

  LoadRows;
  ShowHint := False;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName +
    '_service.json');
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  FRunner := TLayaRunner.Create;

  FStartTick := GetTickCount;
  FShotTick := 0;
  FRunDoneTick := 0;
  btnRun.Enabled := True;
  btnConnect.Enabled := False;

  LoadParams;
  FLoading := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 200;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  SetStatus('正在检查 laya 服务…');
  Recompute;
end;

{ Archive of past lots. Format:
    lot|N|n|Ac|defects|remark }
procedure TLayaAqlForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i: Integer;
  line: string;
  f: TArray<string>;
  p: Integer;

  function Field(Index: Integer): string;
  begin
    if Index <= High(f) then
      Result := Trim(f[Index])
    else
      Result := '';
  end;

begin
  SetLength(FRows, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';

  if not FileExists(fn) then
    begin
      FLog.Write_('data       : missing ' + ExtractFileName(fn));
      mmoData.Lines.Add('缺少数据文件：' + ExtractFileName(fn));
      Exit;
    end;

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
        p := Length(FRows);
        SetLength(FRows, p + 1);
        FRows[p].Lot := Field(0);
        FRows[p].LotSize := StrToIntDef(Field(1), 0);
        FRows[p].SampSize := StrToIntDef(Field(2), 0);
        FRows[p].AccNum := StrToIntDef(Field(3), 0);
        FRows[p].Defects := StrToIntDef(Field(4), -1);
        FRows[p].Remark := Field(5);
      end;
  finally
    sl.Free;
  end;

  FLog.Write_(Format('data       : %d lots from %s', [Length(FRows), ExtractFileName(fn)]));

  mmoData.Lines.Clear;
  mmoData.Lines.Add(Format('共 %d 批历史记录（含检验员手写备注）', [Length(FRows)]));
  mmoData.Lines.Add('');
  for i := 0 to High(FRows) do
    mmoData.Lines.Add(Format('%s N=%d n=%d Ac=%d 登记=%d %s',
      [FRows[i].Lot, FRows[i].LotSize, FRows[i].SampSize, FRows[i].AccNum,
       FRows[i].Defects, FRows[i].Remark]));
end;

procedure TLayaAqlForm.LoadParams;

  procedure Seed(ed: TEdit; const S: string);
  begin
    ed.Text := S;
    ed.OnChange := ParamChanged;
  end;

begin
  FLoading := True;
  Seed(edLot, '2000');
  Seed(edSamp, '80');
  Seed(edAcc, '2');
  Seed(edAql, '1.0');
  Seed(edLtpd, '5.0');
  FLoading := False;
end;

procedure TLayaAqlForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.Perform(EM_LINESCROLL, 0, mmoLog.Lines.Count);
end;

procedure TLayaAqlForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaAqlForm.UpdateBusy;
begin
  btnRun.Enabled := not FRunner.Busy;
  btnConnect.Enabled := not FRunner.Busy;
end;

procedure TLayaAqlForm.AttachService;
begin
  if (FRunner <> nil) and FRunner.Busy then
    Exit;
  FAttachTried := True;
  btnConnect.Enabled := False;
  SetStatus('正在连接 laya 服务…');

  if not FClient.Connect then
    begin
      LogLine('connect failed: ' + FClient.LastError.Text);
      SetStatus('连接失败');
      lblService.Caption := '服务：连不上 —— ' + FClient.LastError.Text;
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      Exit;
    end;

  FAttachTick := GetTickCount;
  TLayaBusy.Show(Self, '正在连接 laya 服务…',
    '正在确认 ' + FConfig.Endpoint + '（不等待应答，连接立刻返回）');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaAqlForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaAqlForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      SetStatus('未连接');
      lblService.Caption :=
        '服务：未连接 —— 请先启动 laya（在 laya 目录运行 laya.cmd 或 python laya.py），再点【连接服务】';
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      UpdateBusy;
      Exit;
    end;
  LogLine(Format('attach ok in %d ms: %s', [GetTickCount - FAttachTick, FAttachMsg.Text]));
  FServiceReady := True;
  btnConnect.Caption := '重新连接';
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  SetStatus('服务就绪：改参数会自动重算');
  UpdateBusy;
end;

procedure TLayaAqlForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      FClient.Disconnect;
      FServiceReady := False;
    end;
  AttachService;
end;

procedure TLayaAqlForm.btnRunClick(Sender: TObject);
begin
  FPending := False;
  Recompute;
end;

{ Every keystroke in a parameter box only schedules one recompute; the timer
  fires it 300 ms after the last change, so typing 8000 does not draw four
  curve families on the way. }
procedure TLayaAqlForm.ParamChanged(Sender: TObject);
begin
  if FLoading then
    Exit;
  FPending := True;
  FPendingTick := GetTickCount;
end;

{ ---------------------------------------------------------------- computing - }

procedure TLayaAqlForm.Recompute;
var
  i, k, c, steps: Integer;
  best: Integer;
  pl: TAqlPlan;
  pMax: Double;
begin
  FLotSize := StrToIntDef(Trim(edLot.Text), 2000);
  FSampSize := StrToIntDef(Trim(edSamp.Text), 80);
  FAccNum := StrToIntDef(Trim(edAcc.Text), 2);
  FAql := StrToFloatDef(StringReplace(Trim(edAql.Text), ',', '.', []), 1.0) / 100;
  FLtpd := StrToFloatDef(StringReplace(Trim(edLtpd.Text), ',', '.', []), 5.0) / 100;

  if FLotSize < 10 then
    FLotSize := 10;
  if FSampSize < 1 then
    FSampSize := 1;
  if FSampSize > FLotSize then
    FSampSize := FLotSize;
  if FAccNum < 0 then
    FAccNum := 0;
  if FAccNum > FSampSize then
    FAccNum := FSampSize;
  if FAql <= 0 then
    FAql := 0.001;
  if FLtpd <= FAql then
    FLtpd := FAql * 2;

  FLoading := True;
  edLot.Text := IntToStr(FLotSize);
  edSamp.Text := IntToStr(FSampSize);
  edAcc.Text := IntToStr(FAccNum);
  FLoading := False;

  FPaAql := ReceiveProb(FLotSize, FSampSize, FAccNum, FAql);
  FPaLtpd := ReceiveProb(FLotSize, FSampSize, FAccNum, FLtpd);
  FAlpha := 1 - FPaAql;
  FBeta := FPaLtpd;

  { OC / AOQ grid over 0 .. max(2*LTPD, 6%) }
  pMax := Max(FLtpd * 2, 0.06);
  steps := 120;
  SetLength(FGridP, steps + 1);
  SetLength(FPaCur, steps + 1);
  SetLength(FAoqCur, steps + 1);
  FAoql := 0;
  FAoqlP := 0;
  for i := 0 to steps do
    begin
      FGridP[i] := pMax * i / steps;
      FPaCur[i] := ReceiveProb(FLotSize, FSampSize, FAccNum, FGridP[i]);
      FAoqCur[i] := AoqAt(FLotSize, FSampSize, FAccNum, FGridP[i]);
      if FAoqCur[i] > FAoql then
        begin
          FAoql := FAoqCur[i];
          FAoqlP := FGridP[i];
        end;
    end;

  { candidate plans on the same AQL / LTPD: four sample sizes, Ac 0..3 }
  SetLength(FPlans, 0);
  for k := 0 to High(CAND_SAMP) do
    for c := 0 to 3 do
      begin
        if (CAND_SAMP[k] > FLotSize) or (c > CAND_SAMP[k]) then
          Continue;
        pl.SampSize := CAND_SAMP[k];
        pl.AccNum := c;
        pl.Alpha := 1 - ReceiveProb(FLotSize, pl.SampSize, pl.AccNum, FAql);
        pl.Beta := ReceiveProb(FLotSize, pl.SampSize, pl.AccNum, FLtpd);
        pl.Aoql := 0;
        for i := 0 to steps do
          pl.Aoql := Max(pl.Aoql, AoqAt(FLotSize, pl.SampSize, pl.AccNum, FGridP[i]));
        pl.Pass := (pl.Alpha <= 0.05) and (pl.Beta <= 0.10);
        i := Length(FPlans);
        SetLength(FPlans, i + 1);
        FPlans[i] := pl;
      end;

  { and the smallest plan that could ever honour both, searched over n/Ac }
  FindMinPlan(FLotSize, FAql, FLtpd, FMinSamp, FMinAcc, FMinAlpha, FMinBeta, FMinFound);

  { the cheapest plan within the candidate set }
  best := -1;
  for i := 0 to High(FPlans) do
    if FPlans[i].Pass then
      if (best < 0) or (FPlans[i].SampSize < FPlans[best].SampSize) then
        best := i;

  FBuilt := True;
  FillTable;
  RenderAll;
  SaveStatsCsv;
  LogLine(Format('plan N=%d n=%d Ac=%d Pa(AQL)=%.4f alpha=%.2f%% Pa(LTPD)=%.4f beta=%.2f%% AOQL=%.2f%%',
    [FLotSize, FSampSize, FAccNum, FPaAql, FAlpha * 100, FPaLtpd, FBeta * 100, FAoql * 100]));
  if best >= 0 then
    LogLine(Format('推荐方案 n=%d Ac=%d（alpha %.1f%%, beta %.1f%%）',
      [FPlans[best].SampSize, FPlans[best].AccNum, FPlans[best].Alpha * 100, FPlans[best].Beta * 100]))
  else
    LogLine('候选集里没有同时达标的方案（n 到 200 为止）');
  if FMinFound then
    LogLine(Format('最小可行方案 n=%d Ac=%d（alpha %.1f%%, beta %.1f%%）——按这两个风险目标反解出来的',
      [FMinSamp, FMinAcc, FMinAlpha * 100, FMinBeta * 100]))
  else
    LogLine('最小可行方案：n 到 800 也达不到 alpha<=5% 且 beta<=10%，只能放宽目标或改全检');

  SetStatus(Format('已重算 n=%d Ac=%d：alpha %.1f%%，beta %.1f%%，AOQL %.2f%%',
    [FSampSize, FAccNum, FAlpha * 100, FBeta * 100, FAoql * 100]));
end;

{ ---------------------------------------------------------------- laya part - }

{ The inspector's note is natural language; laya pulls the count out of it.
  Distinct notes only - the same sentence typed twelve times is one question. }
procedure TLayaAqlForm.RunLaya;
var
  i: Integer;
  seen: TStringList;
  idx: Integer;
begin
  if Length(FRows) = 0 then
    Exit;
  if (FRunner <> nil) and FRunner.Busy then
    Exit;
  if not FServiceReady then
    begin
      FRunDoneTick := GetTickCount;
      Exit;
    end;

  SetLength(FRemarkIdx, 0);
  seen := TStringList.Create;
  FStates := TStringList.Create;
  try
    seen.Sorted := True;
    seen.Duplicates := dupIgnore;
    for i := 0 to High(FRows) do
      if Trim(FRows[i].Remark) <> '' then
        if seen.IndexOf(Trim(FRows[i].Remark)) < 0 then
          begin
            seen.Add(Trim(FRows[i].Remark));
            idx := Length(FRemarkIdx);
            SetLength(FRemarkIdx, idx + 1);
            FRemarkIdx[idx] := i;
            FStates.Add(Trim(FRows[i].Remark));
          end;
  finally
    seen.Free;
  end;

  if FStates.Count = 0 then
    begin
      FreeAndNil(FStates);
      FRunDoneTick := GetTickCount;
      Exit;
    end;

  LogLine(Format('laya       : %d rows, %d distinct notes to extract',
    [Length(FRows), FStates.Count]));
  TLayaBusy.Show(Self, '正在计算…', '方案与曲线已给出；正在用 laya 从检验员备注里抽不合格件数');
  FRunner.Start(EvalWork, EvalDone);
end;

procedure TLayaAqlForm.EvalWork;
begin
  FQuestions := TZ_JsonObject.Create;
  try
    LayaAddNoul(FQuestions, 'count',
      '从检验备注里找出不合格件数，只填数字（`count`）；没有提到件数就填 -1。');
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 8, 'record');
  finally
    FreeAndNil(FQuestions);
  end;
end;

procedure TLayaAqlForm.EvalDone;
var
  i, c: Integer;
  a: TLayaAnswer;
  res: TLayaResult;
  rowIdx: Integer;
begin
  TLayaBusy.Hide(Self);
  FreeAndNil(FStates);

  SetLength(FLayaCount, Length(FRows));
  for i := 0 to High(FRows) do
    FLayaCount[i] := -2;
  FLayaAsked := 0;
  FLayaAgree := 0;
  FLayaMiss := 0;

  if FBatch.Ok then
    for i := 0 to FBatch.Count - 1 do
      begin
        if i > High(FRemarkIdx) then
          Break;
        res := FBatch.Item(i);
        if not res.Ok then
          Continue;
        a := res.Answer('count');
        if not a.HasNoul then
          Continue;
        c := Trunc(a.Noul);
        rowIdx := FRemarkIdx[i];
        FLayaCount[rowIdx] := c;
        Inc(FLayaAsked);
        if FRows[rowIdx].Defects = c then
          Inc(FLayaAgree)
        else
          Inc(FLayaMiss);
      end;

  LogLine(Format('laya       : batch ok=%s count=%d', [BoolToStr(FBatch.Ok, True), FBatch.Count]));
  LogLine(Format('laya vs clerk: asked %d agree %d differ %d',
    [FLayaAsked, FLayaAgree, FLayaMiss]));
  LogLine('laya vs clerk: 备注是自然语言，抽出数与登记的差异属于"该返工重录"的信号，不影响抽样方案本身');
  FillTable;
  if FSelfTest then
    FRunDoneTick := GetTickCount;
  UpdateBusy;
  SetStatus(Format('完成 alpha %.1f%% beta %.1f%%；laya 抽取一致 %d/%d',
    [FAlpha * 100, FBeta * 100, FLayaAgree, FLayaAsked]));
end;

{ ------------------------------------------------------------------ drawing - }

procedure TLayaAqlForm.RenderAll;
begin
  FRendered := True;
  DrawOc;
  DrawAoq;
end;

procedure TLayaAqlForm.DrawOc;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i, c: Integer;
  P, XMax: Double;
begin
  if (imgMain.Width < 32) or (imgMain.Height < 24) then
    Exit;
  Th := LayaDrawTheme;
  XMax := Max(FLtpd * 2, 0.06);

  SetLength(S, 4);
  for c := 0 to 3 do
    begin
      LayaSeriesStart(S[c], Format('Ac=%d', [c]), lcLine, LayaChartPalette(c));
      for i := 0 to 40 do
        begin
          P := XMax * i / 40;
          LayaSeriesAdd(S[c], P * 100, ReceiveProb(FLotSize, FSampSize, c, P));
        end;
    end;

  Opt := LayaChartDefaults;
  Opt.Title := 'P(accept) vs lot % defective, n=' + IntToStr(FSampSize);
  Opt.XCaption := 'lot % defective';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := XMax * 100;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := 1.05;
  Opt.XDecimals := 1;
  Opt.YDecimals := 2;
  Opt.TickCount := 5;
  Opt.PadLeft := 48;
  Opt.PadBottom := 32;
  SetLength(Opt.Marks, 2);
  Opt.Marks[0] := LayaMarkV(FAql * 100, RColor(120, 200, 140, 255));
  Opt.Marks[1] := LayaMarkV(FLtpd * 100, RColor(210, 96, 96, 255));

  R := LayaChartRender(S, imgMain.Width, imgMain.Height, Opt, Th);
  try
    LayaDrawRaster(imgMain.Canvas, R, Rect(0, 0, imgMain.Width, imgMain.Height));
  finally
    R.Free;
  end;
  imgMain.Invalidate;

  lblMainNote.Caption := Format(
    'N=%d n=%d Ac=%d：AQL %.1f%% 处接收 %.1f%%（alpha %.1f%%），LTPD %.1f%% 处接收 %.1f%%（beta %.1f%%）。绿线 AQL、红线 LTPD。',
    [FLotSize, FSampSize, FAccNum, FAql * 100, FPaAql * 100, FAlpha * 100,
     FLtpd * 100, FPaLtpd * 100, FBeta * 100]);
end;

procedure TLayaAqlForm.DrawAoq;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i: Integer;
  YMax: Double;
begin
  if (imgSecond.Width < 32) or (imgSecond.Height < 24) then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 1);
  LayaSeriesStart(S[0], 'AOQ', lcLine, LayaChartPalette(3));
  YMax := 0;
  for i := 0 to High(FAoqCur) do
    begin
      LayaSeriesAdd(S[0], FGridP[i] * 100, FAoqCur[i] * 100);
      YMax := Max(YMax, FAoqCur[i] * 100);
    end;
  YMax := Max(YMax * 1.35, 0.05);

  Opt := LayaChartDefaults;
  Opt.Title := 'AOQ curve, peak = AOQL';
  Opt.XCaption := 'lot % defective';
  Opt.ShowLegend := False;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := FGridP[High(FGridP)] * 100;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := YMax;
  Opt.XDecimals := 1;
  Opt.YDecimals := 2;
  Opt.TickCount := 4;
  Opt.PadLeft := 48;
  Opt.PadBottom := 26;
  SetLength(Opt.Marks, 2);
  Opt.Marks[0] := LayaMarkH(FAoql * 100, RColor(232, 180, 96, 255));
  Opt.Marks[1] := LayaMarkV(FAoqlP * 100, RColor(150, 150, 160, 255));

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaDrawRaster(imgSecond.Canvas, R, Rect(0, 0, imgSecond.Width, imgSecond.Height));
  finally
    R.Free;
  end;
  imgSecond.Invalidate;

  lblSecondNote.Caption := Format(
    'AOQL %.2f%% 出现在批不合格率 %.1f%% 处：放行出去的最差平均质量。合同写 AOQL 比只写 AQL 更难糊弄。',
    [FAoql * 100, FAoqlP * 100]);
end;

procedure TLayaAqlForm.FillTable;
var
  i, shown: Integer;
  verdict: string;
  sl: TStringList;
  best: Integer;
begin
  best := -1;
  for i := 0 to High(FPlans) do
    if FPlans[i].Pass then
      if (best < 0) or (FPlans[i].SampSize < FPlans[best].SampSize) then
        best := i;

  sl := TStringList.Create;
  try
    { answer first: the reversed-out plan is what the reader came for }
    if FMinFound then
      sl.Add(Format('反解最小方案：n=%d Ac=%d（alpha %.2f%%，beta %.2f%%）——n 以 5 递增搜到 800 的第一个双达标点',
        [FMinSamp, FMinAcc, FMinAlpha * 100, FMinBeta * 100]))
    else
      sl.Add('反解最小方案：n 到 800 也达不到双目标，只能放宽风险或改全检');
    sl.Add(Format('当前 n=%d Ac=%d  alpha %.2f%%  beta %.2f%%  AOQL %.2f%%   | laya 备注一致 %d/%d',
      [FSampSize, FAccNum, FAlpha * 100, FBeta * 100, FAoql * 100,
       FLayaAgree, FLayaAsked]));
    sl.Add('plan    n   Ac    alpha%    beta%   AOQL%  verdict');
    sl.Add('--------------------------------------------------------');
    verdict := '';
  shown := 0;
    for i := 0 to High(FPlans) do
      begin
        if shown >= 4 then
          Break;
        if FPlans[i].Pass then
          verdict := IfThen(i = best, 'BEST', 'OK')
        else
          verdict := 'FAIL';
        sl.Add(Format('P%-2d %5d %4d %9.2f %8.2f %7.3f  %s',
          [i + 1, FPlans[i].SampSize, FPlans[i].AccNum, FPlans[i].Alpha * 100,
           FPlans[i].Beta * 100, FPlans[i].Aoql * 100, verdict]));
        Inc(shown);
      end;
    if Length(FPlans) > 4 then
      sl.Add(Format('（其余 %d 个候选见 _stats.csv）', [Length(FPlans) - 4]));
    mmoTable.Lines.Assign(sl);
  finally
    sl.Free;
  end;

  if FMinFound then
    lblRisk.Caption := Format('风险  alpha %.1f%%  beta %.1f%%%s最小可行 n=%d Ac=%d',
      [FAlpha * 100, FBeta * 100, sLineBreak, FMinSamp, FMinAcc])
  else
    lblRisk.Caption := Format('风险  alpha %.1f%%  beta %.1f%%%s800 内无可行方案',
      [FAlpha * 100, FBeta * 100, sLineBreak]);
  if best >= 0 then
    lblRisk.Caption := lblRisk.Caption + Format('%s候选集内 %d/%d 可用',
      [sLineBreak, FPlans[best].SampSize, FPlans[best].AccNum]);
end;
{ ----------------------------------------------------------------- reporting - }

procedure TLayaAqlForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i: Integer;
begin
  if not FBuilt then
    Exit;
  fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# current plan');
    sl.Add('lot,samp,ac,pa_aql,alpha,pa_ltpd,beta,aoql,aoql_p');
    sl.Add(Format('%d,%d,%d,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f',
      [FLotSize, FSampSize, FAccNum, FPaAql, FAlpha, FPaLtpd, FBeta, FAoql, FAoqlP]));
    sl.Add('');
    sl.Add('# plans');
    sl.Add('samp,ac,alpha,beta,aoql,pass');
    for i := 0 to High(FPlans) do
      sl.Add(Format('%d,%d,%.6f,%.6f,%.6f,%d',
        [FPlans[i].SampSize, FPlans[i].AccNum, FPlans[i].Alpha, FPlans[i].Beta,
         FPlans[i].Aoql, Ord(FPlans[i].Pass)]));
    sl.Add('');
    sl.Add('# curve');
    sl.Add('p,pa,aoq');
    for i := 0 to High(FGridP) do
      sl.Add(Format('%.6f,%.6f,%.6f', [FGridP[i], FPaCur[i], FAoqCur[i]]));
    sl.SaveToFile(fn, TEncoding.UTF8);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaAqlForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaAqlForm.TimerTick(Sender: TObject);
var
  elapsed: Cardinal;
begin
  FRunner.Tick;
  elapsed := GetTickCount - FStartTick;

  if (not FAttachTried) and (elapsed >= 250) then
    AttachService;

  { the 300 ms window that makes an edit feel instant without being twitchy }
  if FPending and (not FRunner.Busy) and (GetTickCount - FPendingTick >= DEBOUNCE_MS) then
    begin
      FPending := False;
      Recompute;
    end;

  if not FSelfTest then
    Exit;

  if (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) then
    begin
      FShotTick := 1;
      LogLine('selftest: computing plan, then extracting notes');
      Recompute;
      RunLaya;
      Exit;
    end;

  if (FShotTick = 1) and (not FRunner.Busy) then
    begin
      if FRunDoneTick = 0 then
        FRunDoneTick := GetTickCount;
      FShotTick := 2;
    end;

  if (FShotTick = 2) and (GetTickCount - FRunDoneTick >= SELFTEST_SETTLE) then
    begin
      FShotTick := 3;
      LogLine('selftest: closing');
      Close;
      Exit;
    end;
end;

procedure TLayaAqlForm.FormResize(Sender: TObject);
begin
  if FRendered then
    RenderAll;
end;

procedure TLayaAqlForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  FLog.Section('shutdown');
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine('close: waiting for the running job');
      FRunner.WaitIdle(15000);
    end;
  TLayaBusy.Hide(Self);
  if FBuilt then
    SaveStatsCsv;
  SaveScreenshot;
  if (FClient <> nil) and (FClient.Connected or FAttachTried) then
    FClient.Disconnect;
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    begin
      Application.Terminate;
      Halt(0);
    end;
end;

procedure TLayaAqlForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then
    FreeAndNil(FTimer);
  if FRunner <> nil then
    FreeAndNil(FRunner);
  if FClient <> nil then
    FreeAndNil(FClient);
  if FManager <> nil then
    FreeAndNil(FManager);
  if FLog <> nil then
    FreeAndNil(FLog);
end;

end.

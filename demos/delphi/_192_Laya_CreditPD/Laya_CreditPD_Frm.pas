unit Laya_CreditPD_Frm;
// ============================================================================
//  _192_Laya_CreditPD - a retail scorecard under quarterly monitoring, the way
//  a model risk team reports it: discrimination, calibration, stability, and
//  what the cut-off does to money.
//
//  Five hundred accounts with the model PD, the bureau score, days past due,
//  the realised default flag and the account manager's free-text remark. The
//  window computes AUC, KS and Gini on the score, a PSI between the first and
//  second half of the book (development vs monitoring), a Hosmer-Lemeshow test
//  on the PD, and a decile calibration table.
//
//  laya's job is the part no scorecard can do: read the account manager's remark
//  and decide whether it describes genuine hardship ("factory closed, phones
//  dead for two weeks") as opposed to a routine note. That call feeds an overlay
//  experiment - lift the PD of the flagged accounts and see how much more of the
//  bad book the cut-off catches. The overlay is reported, never applied silently.
//
//  Files, all next to the exe:
//      _192_Laya_CreditPD_service.json   endpoint
//      _192_Laya_CreditPD_data.csv       account|pd|score|dpd|default|hardship|note
//      _192_Laya_CreditPD_run.log        event log
//      _192_Laya_CreditPD_stats.csv      metrics and deciles
//      _192_Laya_CreditPD_screen.png     screenshot on close
//
//  Command line: -selftest  attach, analyse, screenshot, close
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
  TCreditRow = record
    Account: Integer;
    PD: Double;
    Score: Double;
    DPD: Integer;
    Default_: Integer;
    Hardship: Integer;
    Note: string;
  end;

  TDecile = record
    PredMean: Double;
    ObsRate: Double;
    N: Integer;
    Bad: Integer;
    ScoreLo, ScoreHi: Double;
  end;

  TLayaCreditForm = class(TForm)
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
    FRows: array of TCreditRow;
    FRendered: Boolean;
    FState, FQuestions: TZ_JsonObject;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: Cardinal;
    FBatch: TLayaBatchResult;
    FStates: TStringList;
    FBuilt: Boolean;
    FAUC, FKS, FGini, FAUC_PD: Double;
    FPSI: Double;
    FHLChi2, FHLP: Double;
    FDeciles: array of TDecile;
    FRocX, FRocY: TDoubleArray;
    FBadTotal: Integer;
    FRecallBase, FRecallOverlay: Double;
    FCutoff: Double;
    FBestCut, FBestProfit, FBestApprove, FBestBadRate: Double;
    FLayaFlag: array of Integer;
    FLayaAsked, FLayaAgree, FLayaTP, FLayaFP, FLayaFN: Integer;
    FRemarkIndex: array of Integer;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadRows;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure RunStats;
    procedure RunLaya;
    procedure EvalWork;
    procedure EvalDone;
    procedure Analyse;
    procedure RenderAll;
    procedure DrawRoc;
    procedure DrawCalibration;
    procedure FillTable;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
    procedure UpdateBusy;
    function CaptureRecall(const Lift: Boolean): Double;
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaCreditForm: TLayaCreditForm;

implementation

{$R *.dfm}

const
  SELFTEST_RUN_DELAY = 2200;
  SELFTEST_SETTLE = 1600;
  ATTACH_GIVE_UP_MS = 3000;
  PD_CUTOFF = 0.30;
  OVERLAY_PD = 0.45;

procedure TLayaCreditForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FRendered := False;
  FBuilt := False;
  FCutoff := PD_CUTOFF;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  mmoLog.Lines.Clear;
  mmoTable.Lines.Clear;
  lblMainNote.Caption := '尚未运行：连接服务后点【运行监控】。';
  lblSecondNote.Caption := '';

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
  btnRun.Enabled := False;
  btnConnect.Enabled := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 250;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  SetStatus('正在检查 laya 服务…');
end;

{ Format: account|pd|score|dpd|default|hardship|note }
procedure TLayaCreditForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i, p: Integer;
  line: string;
  f: TArray<string>;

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
    sl.LoadFromFile(fn);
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
        FRows[p].Account := StrToIntDef(Field(0), p + 1);
        FRows[p].PD := StrToFloatDef(Field(1), 0);
        FRows[p].Score := StrToFloatDef(Field(2), 0);
        FRows[p].DPD := StrToIntDef(Field(3), 0);
        FRows[p].Default_ := StrToIntDef(Field(4), 0);
        FRows[p].Hardship := StrToIntDef(Field(5), 0);
        FRows[p].Note := Field(6);
      end;
  finally
    sl.Free;
  end;

  FBadTotal := 0;
  for i := 0 to High(FRows) do
    Inc(FBadTotal, Ord(FRows[i].Default_ = 1));

  FLog.Write_(Format('data       : %d accounts, %d defaults from %s',
    [Length(FRows), FBadTotal, ExtractFileName(fn)]));

  mmoData.Lines.Clear;
  mmoData.Lines.Add(Format('共 %d 户，实际违约 %d 户（%.1f%%）',
    [Length(FRows), FBadTotal, FBadTotal / Max(Length(FRows), 1) * 100]));
  for i := 0 to High(FRows) do
    begin
      if i >= 400 then
        begin
          mmoData.Lines.Add('… 其余 ' + IntToStr(Length(FRows) - 400) + ' 户见 csv');
          Break;
        end;
      mmoData.Lines.Add(Format('%3d PD%.3f 分%3.0f 逾期%2d %s%s',
        [FRows[i].Account, FRows[i].PD, FRows[i].Score, FRows[i].DPD,
        IfThen(FRows[i].Default_ = 1, '违约', '正常'),
        IfThen(FRows[i].Hardship = 1, ' [困难]', '')]));
    end;
end;

procedure TLayaCreditForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.Perform(EM_LINESCROLL, 0, mmoLog.Lines.Count);
end;

procedure TLayaCreditForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaCreditForm.UpdateBusy;
begin
  btnRun.Enabled := FServiceReady and (not FRunner.Busy);
  btnConnect.Enabled := not FRunner.Busy;
end;

procedure TLayaCreditForm.AttachService;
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

procedure TLayaCreditForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaCreditForm.AttachDone;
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
      Exit;
    end;
  LogLine(Format('attach ok in %d ms: %s', [GetTickCount - FAttachTick, FAttachMsg.Text]));
  FServiceReady := True;
  btnConnect.Enabled := True;
  btnConnect.Caption := '重新连接';
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  SetStatus('服务就绪，可以运行监控');
  UpdateBusy;
end;

procedure TLayaCreditForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      FClient.Disconnect;
      FServiceReady := False;
      btnRun.Enabled := False;
    end;
  AttachService;
end;

procedure TLayaCreditForm.btnRunClick(Sender: TObject);
begin
  if Length(FRows) = 0 then
    begin
      SetStatus('数据为空：请检查 ' + FBaseName + '_data.csv');
      Exit;
    end;
  RunStats;
  RunLaya;
end;

{ --------------------------------------------------------------- statistics - }

function TLayaCreditForm.CaptureRecall(const Lift: Boolean): Double;
var
  i, caught: Integer;
  P: Double;
begin
  caught := 0;
  for i := 0 to High(FRows) do
    begin
      if FRows[i].Default_ <> 1 then
        Continue;
      P := FRows[i].PD;
      if Lift and (i <= High(FLayaFlag)) and (FLayaFlag[i] = 1) then
        P := Max(P, OVERLAY_PD);
      if P >= FCutoff then
        Inc(caught);
    end;
  Result := caught / Max(FBadTotal, 1);
end;

procedure TLayaCreditForm.Analyse;
var
  i, j, k, n, per, idx: Integer;
  Score: TDoubleArray;
  PD: TDoubleArray;
  Bad: TBoolArray;
  Sorted: TIntArray;
  Tmp: Double;
  Base, Actual: TDoubleArray;
  half: Integer;
  RankIdx: TIntArray;
begin
  n := Length(FRows);
  if n < 30 then
    Exit;

  SetLength(Score, n);
  SetLength(PD, n);
  SetLength(Bad, n);
  for i := 0 to n - 1 do
    begin
      // The bureau score runs 500-850 with higher = safer, while AUC and KS are
      // defined on "higher value = more risk". Negate once here and every
      // ranking metric below reads the right way round.
      Score[i] := -FRows[i].Score;
      PD[i] := FRows[i].PD;
      Bad[i] := FRows[i].Default_ = 1;
    end;

  FAUC := StatAUC(Score, Bad);
  FAUC_PD := StatAUC(PD, Bad);
  FGini := 2 * FAUC - 1;
  FKS := StatKS(Score, Bad);

  // PSI: first half of the book vs second half, ten score bins.
  half := n div 2;
  SetLength(Base, half);
  SetLength(Actual, n - half);
  for i := 0 to half - 1 do
    Base[i] := Score[i];
  for i := half to n - 1 do
    Actual[i - half] := Score[i];
  FPSI := StatPSI(Base, Actual, 10);

  StatHosmerLemeshow(PD, Bad, 10, FHLChi2, FHLP);

  // ROC from the score, sorted high to low; FPR on the x axis, TPR on the y.
  SetLength(Sorted, n);
  for i := 0 to n - 1 do
    Sorted[i] := i;
  for i := 1 to n - 1 do
    begin
      tmp := Score[Sorted[i]];
      idx := Sorted[i];
      j := i - 1;
      while (j >= 0) and (Score[Sorted[j]] < Tmp) do
        begin
          Sorted[j + 1] := Sorted[j];
          Dec(j);
        end;
      Sorted[j + 1] := idx;
    end;
  SetLength(FRocX, 0);
  SetLength(FRocY, 0);
  SetLength(FRocX, 1);
  SetLength(FRocY, 1);
  FRocX[0] := 0;
  FRocY[0] := 0;
  var TP: Integer := 0;
  var FP_: Integer := 0;
  var Goods: Integer := n - FBadTotal;
  for i := 0 to n - 1 do
    begin
      if Bad[Sorted[i]] then
        Inc(TP)
      else
        Inc(FP_);
      if (i mod 2 = 0) or (i = n - 1) then
        begin
          k := Length(FRocX);
          SetLength(FRocX, k + 1);
          SetLength(FRocY, k + 1);
          FRocX[k] := FP_ / Max(Goods, 1);
          FRocY[k] := TP / Max(FBadTotal, 1);
        end;
    end;

  // PD deciles: equal-count bins after a stable sort on PD.
  per := n div 10;
  if per < 1 then
    Exit;
  SetLength(RankIdx, n);
  for i := 0 to n - 1 do
    RankIdx[i] := i;
  for i := 1 to n - 1 do
    begin
      tmp := PD[RankIdx[i]];
      idx := RankIdx[i];
      j := i - 1;
      while (j >= 0) and (PD[RankIdx[j]] > tmp) do
        begin
          RankIdx[j + 1] := RankIdx[j];
          Dec(j);
        end;
      RankIdx[j + 1] := idx;
    end;

  SetLength(FDeciles, 10);
  for k := 0 to 9 do
    begin
      FDeciles[k].N := 0;
      FDeciles[k].Bad := 0;
      FDeciles[k].PredMean := 0;
      FDeciles[k].ObsRate := 0;
      for i := k * per to Min((k + 1) * per, n) - 1 do
        begin
          Inc(FDeciles[k].N);
          Inc(FDeciles[k].Bad, Ord(Bad[RankIdx[i]]));
          FDeciles[k].PredMean := FDeciles[k].PredMean + PD[RankIdx[i]];
        end;
      if FDeciles[k].N > 0 then
        begin
          FDeciles[k].PredMean := FDeciles[k].PredMean / FDeciles[k].N;
          FDeciles[k].ObsRate := FDeciles[k].Bad / FDeciles[k].N;
        end;
    end;

  FRecallBase := CaptureRecall(False);

  // Profit scan: approve everyone below the cut-off, one unit of margin per good
  // account against five units of loss per bad one. The best cut-off is the one
  // maximising that sum, which is what a pricing committee actually argues about.
  FBestCut := 1;
  FBestProfit := -1E18;
  FBestApprove := 0;
  FBestBadRate := 0;
  var Cut: Double := 0.02;
  while Cut <= 0.95 do
    begin
      var Profit: Double := 0;
      var Appr, BadAppr: Integer;
      Appr := 0;
      BadAppr := 0;
      for i := 0 to n - 1 do
        if FRows[i].PD < Cut then
          begin
            Inc(Appr);
            if FRows[i].Default_ = 1 then
              begin
                Profit := Profit - 5;
                Inc(BadAppr);
              end
            else
              Profit := Profit + 1;
          end;
      if Profit > FBestProfit then
        begin
          FBestProfit := Profit;
          FBestCut := Cut;
          FBestApprove := Appr / n;
          FBestBadRate := BadAppr / Max(Appr, 1);
        end;
      Cut := Cut + 0.02;
    end;

  FBuilt := True;
end;

procedure TLayaCreditForm.RunStats;
begin
  try
    Analyse;
  except
    on E: Exception do
      begin
        LogLine('stats error: ' + E.ClassName + ': ' + E.Message);
        SetStatus('统计失败：' + E.Message);
        Exit;
      end;
  end;
  if not FBuilt then
    begin
      SetStatus('统计失败：数据不足');
      Exit;
    end;
  RenderAll;
  SetStatus(Format('统计完成：AUC %.3f，KS %.3f，PSI %.3f，HL p=%.3f',
    [FAUC, FKS, FPSI, FHLP]));

  if (not FServiceReady) and FSelfTest then
    begin
      FRunDoneTick := GetTickCount;
      FShotTick := 2;
    end;
end;

procedure TLayaCreditForm.RunLaya;
var
  i, p: Integer;
  uniq: TStringList;
begin
  if (not FServiceReady) or FRunner.Busy then
    Exit;

  uniq := TStringList.Create;
  try
    uniq.CaseSensitive := False;
    SetLength(FRemarkIndex, Length(FRows));
    for i := 0 to High(FRows) do
      begin
        p := uniq.IndexOf(FRows[i].Note);
        if p < 0 then
          p := uniq.Add(FRows[i].Note);
        FRemarkIndex[i] := p;
      end;

    FQuestions := TZ_JsonObject.Create;
    LayaAddNoul(FQuestions, 'hardship',
      'Does `record` (an account manager remark about one borrower) describe genuine financial hardship such as a closed factory, lost job, unpaid wages or an unreachable borrower, rather than a routine note?');
    FStates := TStringList.Create;
    for i := 0 to uniq.Count - 1 do
      FStates.Add(uniq[i]);
    LogLine(Format('laya       : %d accounts, %d distinct remarks to ask',
      [Length(FRows), uniq.Count]));
  finally
    uniq.Free;
  end;

  TLayaBusy.Show(Self, '正在计算…', '正在判读客户经理备注里的实质困难（指标已先行给出）');
  FRunner.Start(EvalWork, EvalDone);
  UpdateBusy;
end;

procedure TLayaCreditForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 8, 'record');
end;

procedure TLayaCreditForm.EvalDone;
var
  i, idx: Integer;
  a: TLayaAnswer;
  res: TLayaResult;
  uniq: array of Integer;
begin
  TLayaBusy.Hide(Self);
  FreeAndNil(FStates);
  FreeAndNil(FQuestions);

  SetLength(FLayaFlag, Length(FRows));
  for i := 0 to High(FRows) do
    FLayaFlag[i] := -1;
  FLayaAsked := 0;
  FLayaAgree := 0;
  FLayaTP := 0;
  FLayaFP := 0;
  FLayaFN := 0;

  try
    LogLine(Format('batch: ok=%s count=%d in %d ms', [BoolToStr(FBatch.Ok, True),
      FBatch.Count, FRunner.LastElapsedMS]));
    if FBatch.Ok then
      begin
        SetLength(uniq, FBatch.Count);
        for i := 0 to High(uniq) do
          uniq[i] := -1;
        for i := 0 to FBatch.Count - 1 do
          begin
            res := FBatch.Item(i);
            if not res.Ok then
              Continue;
            a := res.Answer('hardship');
            if not a.HasNoul then
              Continue;
            uniq[i] := IfThen(a.Noul >= 0.5, 1, 0);
          end;
        for i := 0 to High(FRows) do
          begin
            idx := FRemarkIndex[i];
            if (idx >= 0) and (idx <= High(uniq)) and (uniq[idx] >= 0) then
              begin
                FLayaFlag[i] := uniq[idx];
                Inc(FLayaAsked);
                if FLayaFlag[i] = FRows[i].Hardship then
                  Inc(FLayaAgree);
                if (FLayaFlag[i] = 1) and (FRows[i].Hardship = 1) then
                  Inc(FLayaTP);
                if (FLayaFlag[i] = 1) and (FRows[i].Hardship = 0) then
                  Inc(FLayaFP);
                if (FLayaFlag[i] = 0) and (FRows[i].Hardship = 1) then
                  Inc(FLayaFN);
              end;
          end;
      end;

    if FLayaAsked > 0 then
      LogLine(Format('laya vs human hardship: %d/%d agree (hit %d, false-alarm %d, miss %d)',
        [FLayaAgree, FLayaAsked, FLayaTP, FLayaFP, FLayaFN]));

    FRecallOverlay := CaptureRecall(True);
    if FLayaAsked > 0 then
      LogLine(Format('overlay: recall %.3f -> %.3f', [FRecallBase, FRecallOverlay]));

    FillTable;
    if FLayaAsked > 0 then
      SetStatus(Format('完成：AUC %.3f，PSI %.3f；laya 困难判读 %d/%d 一致，拒贷捕获率 %.0f%%→%.0f%%',
        [FAUC, FPSI, FLayaAgree, FLayaAsked, FRecallBase * 100, FRecallOverlay * 100]))
    else
      SetStatus(Format('统计完成：AUC %.3f，KS %.3f，PSI %.3f', [FAUC, FKS, FPSI]));

    if FSelfTest then
      begin
        FRunDoneTick := GetTickCount;
        FShotTick := 2;
      end;
  except
    on E: Exception do
      LogLine('eval error: ' + E.Message);
  end;
  UpdateBusy;
end;

{ ------------------------------------------------------------------ drawing - }

procedure TLayaCreditForm.RenderAll;
begin
  FRendered := True;
  DrawRoc;
  DrawCalibration;
end;

procedure TLayaCreditForm.DrawRoc;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i: Integer;
begin
  if (imgMain.Width < 32) or (imgMain.Height < 24) then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 2);
  LayaSeriesStart(S[0], 'score', lcLine, LayaChartPalette(0));
  for i := 0 to High(FRocX) do
    LayaSeriesAdd(S[0], FRocX[i], FRocY[i]);
  LayaSeriesStart(S[1], 'random', lcLine, RColor(120, 128, 140, 255));
  LayaSeriesAdd(S[1], 0, 0);
  LayaSeriesAdd(S[1], 1, 1);

  Opt := LayaChartDefaults;
  Opt.Title := 'ROC (score vs default)';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := 1;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := 1;
  Opt.XDecimals := 1;
  Opt.YDecimals := 1;
  Opt.TickCount := 5;
  Opt.PadLeft := 44;
  Opt.PadBottom := 24;

  R := LayaChartRender(S, imgMain.Width, imgMain.Height, Opt, Th);
  try
    LayaDrawRaster(imgMain.Canvas, R, Rect(0, 0, imgMain.Width, imgMain.Height));
  finally
    R.Free;
  end;
  imgMain.Invalidate;

  lblMainNote.Caption := Format(
    'AUC %.3f（Gini %.3f），KS %.3f；PD 自身的 AUC 是 %.3f。AUC 只看排序，'
    + '所以卡好不好用还得看下面的校准与 PSI。',
    [FAUC, FGini, FKS, FAUC_PD]);
end;

procedure TLayaCreditForm.DrawCalibration;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  k: Integer;
  MaxY: Double;
begin
  if (imgSecond.Width < 32) or (imgSecond.Height < 24) then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 3);
  LayaSeriesStart(S[0], 'predicted', lcBars, LayaChartPalette(2));
  LayaSeriesStart(S[1], 'observed', lcPoints, RColor(232, 176, 96, 255));
  LayaSeriesStart(S[2], 'perfect', lcLine, RColor(120, 128, 140, 255));
  MaxY := 0;
  for k := 0 to High(FDeciles) do
    begin
      LayaSeriesAdd(S[0], k + 1, FDeciles[k].PredMean);
      LayaSeriesAdd(S[1], k + 1, FDeciles[k].ObsRate);
      MaxY := Max(MaxY, Max(FDeciles[k].PredMean, FDeciles[k].ObsRate));
    end;
  LayaSeriesAdd(S[2], 1, FDeciles[0].PredMean);
  LayaSeriesAdd(S[2], 10, FDeciles[9].PredMean);
  MaxY := Max(MaxY, 0.05) * 1.25;

  Opt := LayaChartDefaults;
  Opt.Title := 'Calibration by PD decile';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := 11;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := MaxY;
  Opt.XDecimals := 0;
  Opt.YDecimals := 2;
  Opt.TickCount := 5;
  Opt.PadLeft := 48;
  Opt.PadBottom := 24;

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaDrawRaster(imgSecond.Canvas, R, Rect(0, 0, imgSecond.Width, imgSecond.Height));
  finally
    R.Free;
  end;
  imgSecond.Invalidate;

  lblSecondNote.Caption := Format(
    '柱=该十分位的平均 PD，点=实际违约率；Hosmer-Lemeshow χ²=%.2f，p=%.3f。'
    + 'PSI（前后半本账）%.3f。', [FHLChi2, FHLP, FPSI]);
end;

{ ------------------------------------------------------------------- tables - }

procedure TLayaCreditForm.FillTable;
var
  sl: TStringList;
  k: Integer;

  function PSIVerdict: string;
  begin
    if FPSI < 0.1 then
      Result := '稳定（<0.10）'
    else if FPSI < 0.25 then
      Result := '需关注（0.10-0.25）'
    else
      Result := '显著漂移（>0.25），应重训或重校';
  end;

begin
  sl := TStringList.Create;
  try
    sl.Add('评分卡监控 -- 零售信贷 12 个月违约模型');
    sl.Add('');
    sl.Add('一、区分度');
    sl.Add(Format('  AUC %.4f   Gini %.4f   KS %.4f   （PD 排序的 AUC %.4f）',
      [FAUC, FGini, FKS, FAUC_PD]));
    sl.Add(Format('  样本 %d 户，违约 %d 户（%.1f%%）', [Length(FRows), FBadTotal,
      FBadTotal / Max(Length(FRows), 1) * 100]));
    sl.Add('');
    sl.Add('二、校准（Hosmer-Lemeshow，10 组）');
    sl.Add(Format('  χ² = %.2f，df = 8，p = %.4f —— %s', [FHLChi2, FHLP,
      IfThen(FHLP < 0.05, '拒绝校准，PD 水平不能直接用于定价', '不拒绝校准')]));
    sl.Add('');
    sl.Add('三、稳定性（PSI，前半本账 vs 后半本账，10 个评分箱）');
    sl.Add(Format('  PSI = %.4f —— %s', [FPSI, PSIVerdict]));
    sl.Add('');
    sl.Add('四、十分位校准表（按 PD 升序）');
    sl.Add('  十分位   户数   违约   平均 PD   实际违约率');
    for k := 0 to High(FDeciles) do
      sl.Add(Format('  %2d       %3d    %3d    %6.3f     %6.3f',
        [k + 1, FDeciles[k].N, FDeciles[k].Bad, FDeciles[k].PredMean,
        FDeciles[k].ObsRate]));
    sl.Add('');
    sl.Add('五、阈值与利润（好客户记 +1，坏客户记 -5，扫过 0.02-0.95 的 PD 截断）');
    sl.Add(Format('  最优截断 PD %.2f：通过率 %.1f%%，通过人群违约率 %.1f%%，总收益 %.0f',
      [FBestCut, FBestApprove * 100, FBestBadRate * 100, FBestProfit]));
    sl.Add(Format('  若按 %.2f 截断：拒贷人群捕获全部违约的 %.1f%%', [FCutoff, FRecallBase * 100]));
    sl.Add('  截断越松通过率越高、坏账越多；利润峰值往往不在“最严”那一档。');
    sl.Add('');
    sl.Add('六、laya 读客户经理备注（实质困难 overlay）');
    if FLayaAsked > 0 then
      begin
        sl.Add(Format('  与人工标注一致 %d/%d（命中 %d、误报 %d、漏报 %d）。',
          [FLayaAgree, FLayaAsked, FLayaTP, FLayaFP, FLayaFN]));
        sl.Add(Format('  把被判为困难的账户 PD 抬到 %.2f 后，拒贷捕获违约 %.1f%% → %.1f%%。',
          [OVERLAY_PD, FRecallBase * 100, FRecallOverlay * 100]));
        sl.Add('  这只是敏感性实验：overlay 必须走人工审批，不允许模型直接改 PD。');
      end
    else
      sl.Add('  未运行（服务未连接），overlay 未计算。');
    sl.Add('');
    sl.Add('七、读这张表要注意什么');
    sl.Add('  1) AUC 高不等于能定价：排序对、水平错，照样亏在定价上；');
    sl.Add('  2) PSI 漂移时先查入账口径与客群，再怀疑模型；');
    sl.Add('  3) 十分位表里预测与实测整体偏离，就是重校准的信号。');
    mmoTable.Lines.Assign(sl);
  finally
    sl.Free;
  end;
end;

procedure TLayaCreditForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  k: Integer;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# metrics');
    sl.Add('auc,gini,ks,auc_pd,psi,hl_chi2,hl_p,recall_base,recall_overlay,best_cut,best_approve,best_profit');
    sl.Add(Format('%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.5f,%.4f,%.4f,%.2f,%.4f,%.0f',
      [FAUC, FGini, FKS, FAUC_PD, FPSI, FHLChi2, FHLP, FRecallBase, FRecallOverlay,
      FBestCut, FBestApprove, FBestProfit]));
    sl.Add('');
    sl.Add('# deciles');
    sl.Add('decile,n,bad,pred_mean,obs_rate');
    for k := 0 to High(FDeciles) do
      sl.Add(Format('%d,%d,%d,%.5f,%.5f', [k + 1, FDeciles[k].N, FDeciles[k].Bad,
        FDeciles[k].PredMean, FDeciles[k].ObsRate]));
    sl.SaveToFile(fn);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaCreditForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaCreditForm.TimerTick(Sender: TObject);
var
  elapsed: Cardinal;
begin
  FRunner.Tick;
  elapsed := GetTickCount - FStartTick;

  if (not FAttachTried) and (elapsed >= 250) then
    AttachService;

  if not FSelfTest then
    Exit;

  if FServiceReady and (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) then
    begin
      FShotTick := 1;
      LogLine('selftest: running scorecard monitoring');
      RunStats;
      RunLaya;
      Exit;
    end;

  if (not FServiceReady) and FAttachTried and (not FRunner.Busy) and (FShotTick = 0)
    and (elapsed >= ATTACH_GIVE_UP_MS) then
    begin
      FShotTick := 3;
      LogLine('selftest: service not running, closing');
      Close;
      Exit;
    end;

  if (FShotTick = 2) and (GetTickCount - FRunDoneTick >= SELFTEST_SETTLE) then
    begin
      FShotTick := 3;
      LogLine('selftest: closing');
      Close;
      Exit;
    end;
end;

procedure TLayaCreditForm.FormResize(Sender: TObject);
begin
  if FRendered then
    RenderAll;
end;

procedure TLayaCreditForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaCreditForm.FormDestroy(Sender: TObject);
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

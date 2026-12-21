unit Laya_ErlangC_Frm;
// ============================================================================
//  _195_Laya_ErlangC - how many agents does this queue actually need?
//
//  A contact centre does not buy "agents", it buys waiting time. The queue is
//  M/M/c, so the whole trade is one curve: each extra agent cuts the expected
//  wait sharply at first and then barely at all, while payroll climbs in a
//  straight line. The answer is neither the cheapest point nor the best
//  service point - it is the first c that clears the service target.
//
//  This demo deliberately contains no model. Erlang C is closed form; there is
//  nothing here for a language model to judge, and inventing a job for one
//  would only corrupt the answer. Knowing which problems a formula already
//  solves is part of the point.
//
//  Files, all next to the exe:
//      _195_Laya_ErlangC_data.csv     slot|offered_calls|aht_sec
//      _195_Laya_ErlangC_run.log      event log
//      _195_Laya_ErlangC_stats.csv    staffing scan
//      _195_Laya_ErlangC_screen.png   screenshot on close
//
//  Command line: -selftest  compute, screenshot, close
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
  { One half-hour interval of the day. }
  TErlSlot = record
    Slot, Calls, AhtSec: Integer;
  end;

  { What the queue looks like at one staffing level. }
  TErlRow = record
    Agents: Integer;
    Load, Rho, PWait, Wq, Sl20, CostDay: Double;
    Pass: Boolean;
  end;

  TLayaErlangForm = class(TForm)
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
    lblLambda: TLabel;
    edLambda: TEdit;
    lblAht: TLabel;
    edAht: TEdit;
    lblTarget: TLabel;
    edTarget: TEdit;
    lblSecs: TLabel;
    edSecs: TEdit;
    lblCost: TLabel;
    edCost: TEdit;
    lblVerdict: TLabel;
    lblDataCaption: TLabel;
    mmoData: TMemo;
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
    procedure btnRunClick(Sender: TObject);
    procedure ParamChanged(Sender: TObject);
  private
    FLog: TLayaRunLog;
    FBaseName: string;
    FTimer: TTimer;
    FSelfTest: Boolean;
    FShotTick: Integer;
    FStartTick: Cardinal;
    FRendered: Boolean;
    FLoading: Boolean;
    FPending: Boolean;
    FPendingTick: Cardinal;
    FSlots: array of TErlSlot;
    FLambda, FAht, FTarget, FSecs, FCost: Double;
    FBuilt: Boolean;
    FLoad: Double;
    FRows: array of TErlRow;
    FBest: Integer;
    FTotalCalls: Integer;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadRows;
    procedure LoadParams;
    procedure Recompute;
    procedure RenderAll;
    procedure DrawWait;
    procedure DrawService;
    procedure FillTable;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaErlangForm: TLayaErlangForm;

implementation

{$R *.dfm}

const
  SELFTEST_RUN_DELAY = 1600;
  SELFTEST_SETTLE = 1500;
  DEBOUNCE_MS = 300;
  MAX_AGENTS = 48;

function IfD(Cond: Boolean; const A, B: Double): Double;
begin
  if Cond then
    Result := A
  else
    Result := B;
end;

{ Erlang C: probability that an arrival has to wait, for load A erlangs and c
  servers. The running term A^k/k! keeps everything inside double range even
  at c = 48. }
function ErlangC(Agents: Integer; Load: Double): Double;
var
  k: Integer;
  Term, Sum, Tail: Double;
begin
  if Agents <= 0 then
    Exit(1);
  if Load <= 0 then
    Exit(0);
  if Load >= Agents then
    Exit(1);
  Term := 1;
  Sum := 1;
  for k := 1 to Agents - 1 do
    begin
      Term := Term * Load / k;
      Sum := Sum + Term;
    end;
  Tail := Term * Load / Agents * Agents / (Agents - Load);
  Result := Tail / (Sum + Tail);
  if Result < 0 then
    Result := 0;
  if Result > 1 then
    Result := 1;
end;

{ ------------------------------------------------------------------ plumbing - }

procedure TLayaErlangForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FRendered := False;
  FBuilt := False;
  FPending := False;
  FBest := -1;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  FLog.Write_('note       : no model here - Erlang C is closed form');

  mmoLog.Lines.Clear;
  mmoTable.Lines.Clear;
  lblMainNote.Caption := '尚未计算：改任一参数会自动重算。';
  lblSecondNote.Caption := '';
  lblVerdict.Caption := '结论：待计算';

  LoadRows;
  ShowHint := False;

  FStartTick := GetTickCount;
  FShotTick := 0;
  btnRun.Enabled := True;

  LoadParams;
  FLoading := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 200;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  SetStatus('排队论直接给解，无需等待服务');
  Recompute;
end;

{ slot|offered_calls|aht_sec }
procedure TLayaErlangForm.LoadRows;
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
  SetLength(FSlots, 0);
  FTotalCalls := 0;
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
        if Length(f) < 3 then
          Continue;
        p := Length(FSlots);
        SetLength(FSlots, p + 1);
        FSlots[p].Slot := p;
        FSlots[p].Calls := StrToIntDef(Field(1), 0);
        FSlots[p].AhtSec := StrToIntDef(Field(2), 270);
        Inc(FTotalCalls, FSlots[p].Calls);
      end;
  finally
    sl.Free;
  end;

  FLog.Write_(Format('data       : %d intervals, %d calls from %s',
    [Length(FSlots), FTotalCalls, ExtractFileName(fn)]));

  mmoData.Lines.Clear;
  mmoData.Lines.Add(Format('共 %d 个半小时区间，合计 %d 通来电', [Length(FSlots), FTotalCalls]));
  mmoData.Lines.Add('（08:00 起，半小时间隔）');
  mmoData.Lines.Add('');
  for i := 0 to Min(High(FSlots), 13) do
    mmoData.Lines.Add(Format('%02d:%02d   %3d 通   AHT %d s',
      [8 + i div 2, 30 * (i mod 2), FSlots[i].Calls, FSlots[i].AhtSec]));
  mmoData.Lines.Add('...');
  mmoData.Lines.Add(Format('全天 %d 通 / 12 小时 = %.1f 通/小时',
    [FTotalCalls, FTotalCalls / 12]));
end;

procedure TLayaErlangForm.LoadParams;

  procedure Seed(ed: TEdit; const S: string);
  begin
    ed.Text := S;
    ed.OnChange := ParamChanged;
  end;

begin
  FLoading := True;
  if FTotalCalls > 0 then
    Seed(edLambda, FormatFloat('0.0', FTotalCalls / 12))
  else
    Seed(edLambda, '120');
  Seed(edAht, '268');
  Seed(edTarget, '80');
  Seed(edSecs, '20');
  Seed(edCost, '45');
  FLoading := False;
end;

procedure TLayaErlangForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.Perform(EM_LINESCROLL, 0, mmoLog.Lines.Count);
end;

procedure TLayaErlangForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaErlangForm.btnRunClick(Sender: TObject);
begin
  FPending := False;
  Recompute;
end;

procedure TLayaErlangForm.ParamChanged(Sender: TObject);
begin
  if FLoading then
    Exit;
  FPending := True;
  FPendingTick := GetTickCount;
end;

{ ---------------------------------------------------------------- computing - }

procedure TLayaErlangForm.Recompute;
var
  c, i: Integer;
  row: TErlRow;
begin
  FLambda := StrToFloatDef(StringReplace(Trim(edLambda.Text), ',', '.', []), 120);
  FAht := StrToFloatDef(StringReplace(Trim(edAht.Text), ',', '.', []), 268);
  FTarget := StrToFloatDef(StringReplace(Trim(edTarget.Text), ',', '.', []), 80) / 100;
  FSecs := StrToFloatDef(StringReplace(Trim(edSecs.Text), ',', '.', []), 20);
  FCost := StrToFloatDef(StringReplace(Trim(edCost.Text), ',', '.', []), 45);

  if FLambda < 1 then
    FLambda := 1;
  if FAht < 10 then
    FAht := 10;
  if FTarget <= 0 then
    FTarget := 0.5;
  if FTarget >= 1 then
    FTarget := 0.99;
  if FSecs < 1 then
    FSecs := 1;

  FLoad := FLambda * FAht / 3600;

  SetLength(FRows, 0);
  for c := Trunc(FLoad) + 1 to MAX_AGENTS do
    begin
      row.Agents := c;
      row.Load := FLoad;
      row.Rho := FLoad / c;
      row.PWait := ErlangC(c, FLoad);
      row.Wq := row.PWait * FAht / (c - FLoad);
      row.Sl20 := 1 - row.PWait * Exp(-(c - FLoad) * FSecs / FAht);
      if row.Sl20 < 0 then
        row.Sl20 := 0;
      row.CostDay := c * FCost * 12;
      row.Pass := row.Sl20 >= FTarget;
      i := Length(FRows);
      SetLength(FRows, i + 1);
      FRows[i] := row;
    end;

  FBest := -1;
  for i := 0 to High(FRows) do
    if FRows[i].Pass then
      begin
        FBest := i;
        Break;
      end;

  FBuilt := True;
  FillTable;
  RenderAll;
  SaveStatsCsv;

  LogLine(Format('queue      : %.1f calls/h, AHT %.0f s, load %.2f erlangs, target %.0f%% in %.0f s',
    [FLambda, FAht, FLoad, FTarget * 100, FSecs]));
  if FBest >= 0 then
    LogLine(Format('answer     : %d agents -> SL20 %.1f%%, Wq %.1f s, %.0f per day',
      [FRows[FBest].Agents, FRows[FBest].Sl20 * 100, FRows[FBest].Wq, FRows[FBest].CostDay]))
  else
    LogLine(Format('answer     : %d agents still misses the target', [MAX_AGENTS]));

  if FBest >= 0 then
    SetStatus(Format('最小坐席数 %d：SL(%.0fs) %.1f%%，平均等待 %.1f 秒',
      [FRows[FBest].Agents, FSecs, FRows[FBest].Sl20 * 100, FRows[FBest].Wq]))
  else
    SetStatus('目标不可达：需要分流或缩短营业时段');
end;

{ ------------------------------------------------------------------ drawing - }

procedure TLayaErlangForm.RenderAll;
begin
  FRendered := True;
  DrawWait;
  DrawService;
end;

procedure TLayaErlangForm.DrawWait;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i, n, is0: Integer;
  YMax: Double;
begin
  if (imgMain.Width < 32) or (imgMain.Height < 24) then
    Exit;
  if Length(FRows) = 0 then
    Exit;
  Th := LayaDrawTheme;
  n := Min(Length(FRows), 26);
  SetLength(S, 1);
  LayaSeriesStart(S[0], 'Wq', lcLine, LayaChartPalette(0));
  is0 := 0;
  for i := 0 to n - 1 do
    if FRows[i].Wq <= 200 then
      begin
        is0 := i;
        Break;
      end;
  YMax := 1;
  for i := is0 to n - 1 do
    begin
      LayaSeriesAdd(S[0], FRows[i].Agents, FRows[i].Wq);
      YMax := Max(YMax, FRows[i].Wq);
    end;
  YMax := Min(YMax * 1.12, 300);

  Opt := LayaChartDefaults;
  Opt.Title := 'mean wait vs agents (seconds)';
  Opt.XCaption := 'agents';
  Opt.ShowLegend := False;
  Opt.AutoX := False;
  Opt.XMin := FRows[is0].Agents - 1;
  Opt.XMax := FRows[n - 1].Agents + 1;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := YMax;
  Opt.PadTop := 34;
  Opt.XDecimals := 0;
  Opt.YDecimals := 0;
  Opt.TickCount := 5;
  Opt.PadLeft := 52;
  Opt.PadBottom := 30;
  if FBest >= 0 then
    begin
      SetLength(Opt.Marks, 1);
      Opt.Marks[0] := LayaMarkV(FRows[FBest].Agents, RColor(120, 200, 140, 255));
    end;

  R := LayaChartRender(S, imgMain.Width, imgMain.Height, Opt, Th);
  try
    LayaDrawRaster(imgMain.Canvas, R, Rect(0, 0, imgMain.Width, imgMain.Height));
  finally
    R.Free;
  end;
  imgMain.Invalidate;

  if FBest >= 0 then
    lblMainNote.Caption := Format(
      '负荷 %.2f 尔朗。曲线先陡后平：少一个人等待飙升，多一个人几乎不再改善。绿线是最小达标点 %d 人，等待 %.1f 秒。',
      [FLoad, FRows[FBest].Agents, FRows[FBest].Wq])
  else
    lblMainNote.Caption := Format('负荷 %.2f 尔朗；到 %d 人都达不到目标，必须分流。',
      [FLoad, MAX_AGENTS]);
end;

procedure TLayaErlangForm.DrawService;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i, n: Integer;
begin
  if (imgSecond.Width < 32) or (imgSecond.Height < 24) then
    Exit;
  if Length(FRows) = 0 then
    Exit;
  Th := LayaDrawTheme;
  n := Min(Length(FRows), 26);
  SetLength(S, 1);
  LayaSeriesStart(S[0], 'SL', lcBars, LayaChartPalette(2));
  for i := 0 to n - 1 do
    LayaSeriesAdd(S[0], FRows[i].Agents, FRows[i].Sl20 * 100);

  Opt := LayaChartDefaults;
  Opt.Title := Format('answered within %.0f s (%% of calls)', [FSecs]);
  Opt.XCaption := 'agents';
  Opt.ShowLegend := False;
  Opt.AutoX := False;
  Opt.XMin := FRows[0].Agents - 1;
  Opt.XMax := FRows[n - 1].Agents + 1;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := 105;
  Opt.XDecimals := 0;
  Opt.YDecimals := 0;
  Opt.TickCount := 4;
  Opt.PadLeft := 44;
  Opt.PadBottom := 26;
  Opt.PadTop := 34;
  SetLength(Opt.Marks, 1);
  Opt.Marks[0] := LayaMarkH(FTarget * 100, RColor(210, 96, 96, 255));

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaDrawRaster(imgSecond.Canvas, R, Rect(0, 0, imgSecond.Width, imgSecond.Height));
  finally
    R.Free;
  end;
  imgSecond.Invalidate;

  if FBest >= 0 then
    lblSecondNote.Caption := Format(
      '红线是目标 %.0f%%。%d 人刚好过线（%.1f%%）；少一个人只有 %.1f%%，这就是排队系统的陡坡。',
      [FTarget * 100, FRows[FBest].Agents, FRows[FBest].Sl20 * 100,
       IfD(FBest > 0, FRows[FBest - 1].Sl20 * 100, 0)])
  else
    lblSecondNote.Caption := Format('红线是目标 %.0f%%，表里没有一行过线。', [FTarget * 100]);
end;

procedure TLayaErlangForm.FillTable;
var
  i, shown: Integer;
  verdict: string;
  sl: TStringList;
  head: string;
begin
  sl := TStringList.Create;
  try
    { the answer goes first: it is the only line a reader must not miss }
    if FBest >= 0 then
      head := Format('结论：%d 人（SL(%.0fs) %.1f%%，平均等待 %.1f 秒）——少一个只剩 %.1f%%，多一个多花 %.0f 元/日',
        [FRows[FBest].Agents, FSecs, FRows[FBest].Sl20 * 100, FRows[FBest].Wq,
         IfD(FBest > 0, FRows[FBest - 1].Sl20 * 100, 0), FCost * 12])
    else
      head := Format('结论：到 %d 人都达不到 %.0f%%，需要分流或缩短营业时段', [MAX_AGENTS, FTarget * 100]);
    sl.Add(head);
    sl.Add(Format('参数：%.1f 通/h  AHT %.0f s  负荷 %.2f 尔朗  目标 %.0f%% 在 %.0f s 内',
      [FLambda, FAht, FLoad, FTarget * 100, FSecs]));
    sl.Add('');
    sl.Add('agents  util%  P(wait)%   Wq(s)   SL%   cost/day  verdict');
    sl.Add('----------------------------------------------------------');
    shown := 0;
    for i := 0 to High(FRows) do
      begin
        if (FBest >= 0) and (i < FBest - 1) then
          Continue;
        if (FBest >= 0) and (i > FBest + 2) then
          Break;
        if shown >= 4 then
          Break;
        if i = FBest then
          verdict := 'FIRST-PASS'
        else if FRows[i].Pass then
          verdict := 'PASS'
        else
          verdict := 'SHORT';
        sl.Add(Format('%6d %6.1f %9.1f %8.1f %6.1f %9.0f  %s',
          [FRows[i].Agents, FRows[i].Rho * 100, FRows[i].PWait * 100,
           FRows[i].Wq, FRows[i].Sl20 * 100, FRows[i].CostDay, verdict]));
        Inc(shown);
      end;
    mmoTable.Lines.Assign(sl);
  finally
    sl.Free;
  end;

  if FBest >= 0 then
    lblVerdict.Caption := Format('结论：%d 人 / SL %.1f%% / Wq %.1f s',
      [FRows[FBest].Agents, FRows[FBest].Sl20 * 100, FRows[FBest].Wq])
  else
    lblVerdict.Caption := '结论：不可达';
end;
{ ----------------------------------------------------------------- reporting - }

procedure TLayaErlangForm.SaveStatsCsv;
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
    sl.Add('# parameters');
    sl.Add('lambda,aht,target,secs,cost,load');
    sl.Add(Format('%.3f,%.1f,%.3f,%.1f,%.2f,%.4f',
      [FLambda, FAht, FTarget, FSecs, FCost, FLoad]));
    sl.Add('');
    sl.Add('# staffing scan');
    sl.Add('agents,rho,p_wait,wq,sl,pass,cost_day');
    for i := 0 to High(FRows) do
      sl.Add(Format('%d,%.5f,%.5f,%.3f,%.5f,%d,%.1f',
        [FRows[i].Agents, FRows[i].Rho, FRows[i].PWait, FRows[i].Wq,
         FRows[i].Sl20, Ord(FRows[i].Pass), FRows[i].CostDay]));
    sl.SaveToFile(fn, TEncoding.UTF8);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaErlangForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaErlangForm.TimerTick(Sender: TObject);
var
  elapsed: Cardinal;
begin
  elapsed := GetTickCount - FStartTick;

  if FPending and (GetTickCount - FPendingTick >= DEBOUNCE_MS) then
    begin
      FPending := False;
      Recompute;
    end;

  if not FSelfTest then
    Exit;

  if (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) then
    begin
      FShotTick := 1;
      LogLine('selftest: recomputing staffing');
      Recompute;
      Exit;
    end;

  if (FShotTick = 1) and (elapsed >= SELFTEST_RUN_DELAY + SELFTEST_SETTLE) then
    begin
      FShotTick := 2;
      LogLine('selftest: closing');
      Close;
    end;
end;

procedure TLayaErlangForm.FormResize(Sender: TObject);
begin
  if FRendered then
    RenderAll;
end;

procedure TLayaErlangForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  FLog.Section('shutdown');
  if FBuilt then
    SaveStatsCsv;
  SaveScreenshot;
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    begin
      Application.Terminate;
      Halt(0);
    end;
end;

procedure TLayaErlangForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then
    FreeAndNil(FTimer);
  if FLog <> nil then
    FreeAndNil(FLog);
end;

end.

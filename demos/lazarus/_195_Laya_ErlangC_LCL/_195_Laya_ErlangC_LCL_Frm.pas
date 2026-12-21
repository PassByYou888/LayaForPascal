unit _195_Laya_ErlangC_LCL_Frm;
// ============================================================================
//  _195_Laya_ErlangC_LCL - how many agents does this queue actually need?
//  Lazarus / LCL port of S:\LayaPascal_Demo\_195_Laya_ErlangC (VCL).
//
//  A contact centre does not buy "agents", it buys waiting time. The queue is
//  M/M/c, so the whole trade is one curve: each extra agent cuts the expected
//  wait sharply at first and then barely at all, while payroll climbs in a
//  straight line. The answer is neither the cheapest point nor the best service
//  point - it is the first c that clears the service target.
//
//  This demo deliberately contains no model. Erlang C is closed form; there is
//  nothing here for a language model to judge, and inventing a job for one would
//  only corrupt the answer. Knowing which problems a formula already solves is
//  part of the point.
//
//  Files, all next to the exe:
//      <exe>_data.csv / <exe>_run.log / <exe>_stats.csv
//      <exe>_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest  compute, audit, screenshot, close
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Math, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls, StrUtils,
  Z.Core, Z.PascalStrings, Z.MemoryRaster,
  Laya.Types, Laya.Draw, Laya.Diagnostics,
  Laya.Chart,
  Laya.Lcl.Bridge;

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
    sbMain: TStatusBar;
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
    btnRun: TButton;
    lblDataCaption: TLabel;
    mmoData: TMemo;
    pnlRight: TPanel;
    lblMainCaption: TLabel;
    imgMain: TImage;
    lblMainNote: TLabel;
    lblSecondCaption: TLabel;
    imgSecond: TImage;
    lblSecondNote: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
    FStartTick: QWord;
    FRendered: Boolean;
    FLoading: Boolean;
    FPending: Boolean;
    FPendingTick: QWord;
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

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 1600;
  SELFTEST_SETTLE = 1500;
  AUDIT_MIN_WIDTH = 1100;
  DEBOUNCE_MS = 300;
  MAX_AGENTS = 48;
  IMG_W = 780;          // imgMain / imgSecond width as declared in the .lfm

  { The interval log the window opens with (twenty four half hours, 08:00 on),
    embedded so a bare exe still has a workload to size against.
    Format: slot|offered_calls|aht_sec }
  STARTER: array [0 .. 23] of string = (
    '08:00|116|268',
    '08:30|95|268',
    '09:00|68|268',
    '09:30|64|275',
    '10:00|59|240',
    '10:30|63|268',
    '11:00|90|252',
    '11:30|127|252',
    '12:00|178|252',
    '12:30|181|252',
    '13:00|184|268',
    '13:30|167|268',
    '14:00|141|275',
    '14:30|152|252',
    '15:00|160|240',
    '15:30|197|268',
    '16:00|156|240',
    '16:30|131|268',
    '17:00|117|252',
    '17:30|109|268',
    '18:00|78|240',
    '18:30|70|268',
    '19:00|65|252',
    '19:30|59|252');

{ The VCL side saved the interval log through LoadFromFile/SaveToFile without a
  BOM (header bytes 23 20) while the stats csv came out with a BOM, so both
  writers are spelled out below instead of relying on TStringList defaults. }
procedure SaveTextNoBom(const FileName, Text: string);
var
  fs: TFileStream;
  body: RawByteString;
begin
  body := UTF8Encode(Text);
  fs := TFileStream.Create(FileName, fmCreate);
  try
    if Length(body) > 0 then
      fs.WriteBuffer(Pointer(body)^, Length(body));
  finally
    fs.Free;
  end;
end;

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
    begin
      Result := 1;
      Exit;
    end;
  if Load <= 0 then
    begin
      Result := 0;
      Exit;
    end;
  if Load >= Agents then
    begin
      Result := 1;
      Exit;
    end;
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

  FStartTick := GetTickCount64;
  FShotTick := 0;
  btnRun.Enabled := True;

  LoadParams;
  FLoading := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 200;
  FTimer.OnTimer := @TimerTick;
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
  f: TStringArray;

  function Field(Index: Integer): string;
  begin
    if Index <= High(f) then
      Result := Trim(f[Index])
    else
      Result := '';
  end;

  procedure AddSlot(const S: string);
  begin
    f := S.Split(['|']);
    if Length(f) < 3 then
      Exit;
    p := Length(FSlots);
    SetLength(FSlots, p + 1);
    FSlots[p].Slot := p;
    FSlots[p].Calls := StrToIntDef(Field(1), 0);
    FSlots[p].AhtSec := StrToIntDef(Field(2), 270);
    Inc(FTotalCalls, FSlots[p].Calls);
  end;

begin
  SetLength(FSlots, 0);
  FTotalCalls := 0;
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';

  if not FileExists(fn) then
    begin
      // A bare exe writes the log it ships with, then reads it back the same way.
      sl := TStringList.Create;
      try
        sl.Add('# contact centre interval log: offered calls per half hour and mean handling time in seconds');
        sl.Add('# slot|offered|calls|aht_sec');
        for i := Low(STARTER) to High(STARTER) do
          sl.Add(STARTER[i]);
        SaveTextNoBom(fn, sl.Text);
      finally
        sl.Free;
      end;
      FLog.Write_('data       : starter file written to ' + ExtractFileName(fn));
    end;

  sl := TStringList.Create;
  try
    sl.Text := LayaReadTextFile(fn);
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        if (line = '') or (line[1] = '#') then
          Continue;
        AddSlot(line);
      end;
  finally
    sl.Free;
  end;

  FLog.Write_(Format('data       : %d intervals, %d calls from %s',
    [Length(FSlots), FTotalCalls, ExtractFileName(fn)]));

  mmoData.Lines.BeginUpdate;
  try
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
  finally
    mmoData.Lines.EndUpdate;
  end;
end;

procedure TLayaErlangForm.LoadParams;

  procedure Seed(ed: TEdit; const S: string);
  begin
    ed.Text := S;
    ed.OnChange := @ParamChanged;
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
  // LCL has no EM_LINESCROLL: parking the caret at the end scrolls the memo.
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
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
  FPendingTick := GetTickCount64;
end;

{ ---------------------------------------------------------------- computing - }

procedure TLayaErlangForm.Recompute;
var
  c, i: Integer;
  row: TErlRow;
begin
  FLambda := StrToFloatDef(StringReplace(Trim(edLambda.Text), ',', '.', [rfReplaceAll]), 120);
  FAht := StrToFloatDef(StringReplace(Trim(edAht.Text), ',', '.', [rfReplaceAll]), 268);
  FTarget := StrToFloatDef(StringReplace(Trim(edTarget.Text), ',', '.', [rfReplaceAll]), 80) / 100;
  FSecs := StrToFloatDef(StringReplace(Trim(edSecs.Text), ',', '.', [rfReplaceAll]), 20);
  FCost := StrToFloatDef(StringReplace(Trim(edCost.Text), ',', '.', [rfReplaceAll]), 45);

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
    SetStatus(Format('最小agents %d：SL(%.0fs) %.1f%%，平均等待 %.1f 秒',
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
  // The first few points sit at hundreds of seconds and would flatten the curve,
  // so the plot starts at the first staffing level under the 200 s guard.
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
  Opt.Title := '平均等待 vs agents（秒）';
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
    // In LCL a TImage owns no drawing surface: hand it a bitmap instead.
    LayaShowRaster(imgMain, R);
  finally
    R.Free;
  end;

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
  Opt.Title := Format('%.0f 秒内应答率 %%', [FSecs]);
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
    LayaShowRaster(imgSecond, R);
  finally
    R.Free;
  end;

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
    // The answer goes first: it is the only line a reader must not miss.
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
    // Stats carries a BOM on the VCL side: match it byte for byte.
    LayaWriteUtf8File(fn, sl.Text);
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
  elapsed: QWord;
begin
  elapsed := GetTickCount64 - FStartTick;

  if FPending and (GetTickCount64 - FPendingTick >= DEBOUNCE_MS) then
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
      LogLine('selftest: audit, capture, close');
      LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
      Close;
    end;
end;

procedure TLayaErlangForm.FormResize(Sender: TObject);
begin
  // Charts are rasters sized to their TImage; a new width needs a repaint.
  if FRendered then
    RenderAll;
end;

procedure TLayaErlangForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

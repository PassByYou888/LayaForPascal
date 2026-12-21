unit _249_Laya_Roster_LCL_Frm;
// ============================================================================
//  _249_Laya_Roster - who takes the night shift this week?
//
//  The problem: a community pharmacy has six staff, seven days, three shifts a
//  day (morning 8-16, evening 16-24, night 0-8), so 21 slots. The manager does
//  the roster on paper every Sunday evening. A roster always comes out, but some
//  lines break the house rules: the night shift lands on someone with small kids,
//  somebody works six shifts in a row, the night man comes back for the morning
//  shift the next day. Nobody notices until a complaint arrives. The rules are
//  fixed, the arrangement is not - so the rules go into code and the human only
//  reports who is on leave.
//
//  Model: 21 slots. First build a naive "round the staff" table as the control
//  (what hand planning looks like), then greedy + 300 random restarts to search
//  for the arrangement with the fewest conflicts.
//
//  Port notes:
//    * RGB() -> local MakeRGB();
//    * the LCG (seed 20261209, FRnd * 1103515245 + 12345 in a Cardinal) must be
//      reproduced bit for bit, otherwise the roster differs from the reference;
//    * the reference golden CSV was written by Delphi's ANSI SaveToFile, i.e.
//      GBK, while this port writes UTF-8 - the staff names are Chinese, so
//      compare the files after decoding rather than byte by byte.
//
//  Files next to the exe (relative names only):
//      _249_Laya_Roster_LCL_run.log / _service.json / _stats.csv / _screen.png
//      _249_Laya_Roster_LCL_chart.png
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, Types,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 560;

  NEMP  = 6;
  NDAY  = 7;
  NSH   = 3;
  MAXSH = 5;
  MAXNT = 2;
  RESTARTS = 300;

  GX0 = 64; GY0 = 64;
  CW  = 56; CH = 44;

type
  TAsg = array[0..NDAY - 1, 0..NSH - 1] of Integer;

  TLayaRosterForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgBoard: TImage;
    pnlRight: TPanel;
    lblCap1: TLabel;
    lblV1: TLabel;
    lblCap2: TLabel;
    lblV2: TLabel;
    lblCap3: TLabel;
    lblV3: TLabel;
    lblCap4: TLabel;
    lblV4: TLabel;
    btnLeave: TButton;
    btnReplan: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnLeaveClick(Sender: TObject);
    procedure btnReplanClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  private
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FLog: TLayaRunLog;
    FConfig: TLayaServiceConfig;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FState, FQuestions: TZ_JsonObject;
    FRes: TLayaResult;
    FStates: TStringList;
    FServiceReady, FAttachTried, FAttachPending, FClosing: Boolean;
    FSelfTest, FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FBaseName: string;
    FChart: TBitmap;

    FAsg, FBest, FNaive: TAsg;
    FBad, FNaiveBad: array[0..NDAY - 1, 0..NSH - 1] of Boolean;
    FNaiveMsg: TStringList;
    FLeave: Integer;
    FShCnt, FNiCnt: array[0..NEMP - 1] of Integer;
    FViol: TStringList;
    FViolN, FGaps, FNaiveViol: Integer;
    FMinSh, FMaxSh: Integer;
    FCost: Double;
    FRnd: Cardinal;

    FLayaPick: string;
    FTopProb: Double;

    procedure LayoutAll;
    function  RandI(const n: Integer): Integer;
    function  CanNight(const e: Integer): Boolean;
    procedure MakeNaive;
    procedure Plan;
    function  ScoreOf(const asg: TAsg): Integer;
    function  CheckFill: Integer;
    procedure SumUp;
    procedure Render;
    procedure DrawGrid(const cv: TCanvas);
    procedure DrawPeople(const cv: TCanvas);
    procedure DrawNaive(const cv: TCanvas);
    procedure DrawCompare(const cv: TCanvas);
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    function  LocalKey: string;
    function  VerdictText: string;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure ReplanWork;
    procedure ReplanDone;
  end;

var
  LayaRosterForm: TLayaRosterForm;

implementation

{$R *.lfm}

const
  ENAME: array[0..NEMP - 1] of string = ('张伟', '李娜', '王强', '赵磊', '刘洋', '陈静');
  ECOLOR: array[0..NEMP - 1] of TColor = (
    TColor($00D8E6F2), TColor($00DCF0DC), TColor($00F6E4C8),
    TColor($00E6DCF2), TColor($00F2DCDC), TColor($00DCF2F0));
  SHORT: array[0..NSH - 1] of string = ('早', '中', '夜');
  TimeSpan: array[0..NSH - 1] of string = ('8-16', '16-24', '0-8');
  DNAME: array[0..NDAY - 1] of string = ('一', '二', '三', '四', '五', '六', '日');

// Delphi's RGB() is a Windows macro; TColor is 0x00BBGGRR.
function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function TLayaRosterForm.RandI(const n: Integer): Integer;
begin
  // same 31-bit LCG as the reference; Cardinal wraps mod 2^32 by design
  FRnd := FRnd * 1103515245 + 12345;
  Result := ((FRnd shr 16) and $7FFF) mod n;
end;

function TLayaRosterForm.CanNight(const e: Integer): Boolean;
begin
  // Liu Yang (4) and Chen Jing (5) have small children: no nights
  Result := (e <> 4) and (e <> 5);
end;

{ ------------------------------------------------------------ naive table --- }

procedure TLayaRosterForm.MakeNaive;
var
  d, s: Integer;
begin
  for d := 0 to NDAY - 1 do
    for s := 0 to NSH - 1 do
      FNaive[d][s] := (d * 3 + s) mod NEMP;
end;

{ ------------------------------------------------------------------ score --- }

function TLayaRosterForm.ScoreOf(const asg: TAsg): Integer;
var
  d, s, e, c: Integer;
  sh, nt: array[0..NEMP - 1] of Integer;
begin
  Result := 0;
  for e := 0 to NEMP - 1 do begin sh[e] := 0; nt[e] := 0; end;

  for d := 0 to NDAY - 1 do
    for s := 0 to NSH - 1 do
      begin
        e := asg[d][s];
        if e < 0 then
          begin
            Inc(Result, 1000);
            Continue;
          end;
        Inc(sh[e]);
        if s = 2 then
          begin
            Inc(nt[e]);
            if not CanNight(e) then Inc(Result, 500);
          end;
        if e = FLeave then Inc(Result, 500);
      end;

  for e := 0 to NEMP - 1 do
    begin
      if sh[e] > MAXSH then Inc(Result, 60 * (sh[e] - MAXSH));
      if nt[e] > MAXNT then Inc(Result, 80 * (nt[e] - MAXNT));
    end;

  for d := 0 to NDAY - 1 do
    begin
      if (asg[d][0] >= 0) and (asg[d][0] = asg[d][1]) then Inc(Result, 90);
      if (asg[d][1] >= 0) and (asg[d][1] = asg[d][2]) then Inc(Result, 90);
    end;

  for d := 1 to NDAY - 1 do
    if (asg[d - 1][2] >= 0) and (asg[d - 1][2] = asg[d][0]) then Inc(Result, 40);

  // evenness of night duty among those who can take it
  c := -1;
  for e := 0 to NEMP - 1 do
    if CanNight(e) and (e <> FLeave) then
      if (c < 0) or (nt[e] > c) then c := nt[e];
  if c > 0 then
    for e := 0 to NEMP - 1 do
      if CanNight(e) and (e <> FLeave) then Inc(Result, 5 * (c - nt[e]));
end;

{ ------------------------------------------------------------------- plan --- }

procedure TLayaRosterForm.Plan;
var
  bestA, cur: TAsg;
  cand: array[0..NEMP - 1] of Integer;
  n, d, s, e, i, k, j, bestCost, curCost, tmp: Integer;
  cnt, ntn: array[0..NEMP - 1] of Integer;
  taken: array[0..NEMP - 1] of Boolean;
  prevNight: Integer;

  procedure Shuffle;
  var a, b, t2: Integer;
  begin
    if n < 2 then Exit;
    for a := n - 1 downto 1 do
      begin
        b := RandI(a + 1);
        t2 := cand[a]; cand[a] := cand[b]; cand[b] := t2;
      end;
  end;

begin
  bestCost := MaxInt;
  for d := 0 to NDAY - 1 do
    for s := 0 to NSH - 1 do
      begin
        bestA[d][s] := -1;
        cur[d][s] := -1;
      end;

  for k := 1 to RESTARTS do
    begin
      for e := 0 to NEMP - 1 do begin cnt[e] := 0; ntn[e] := 0; end;
      for d := 0 to NDAY - 1 do
        for s := 0 to NSH - 1 do
          cur[d][s] := -1;

      // 1) nights first: scarcest resource, and the least-loaded goes first
      for d := 0 to NDAY - 1 do
        begin
          n := 0;
          for e := 0 to NEMP - 1 do
            if CanNight(e) and (e <> FLeave) and (ntn[e] < MAXNT) and (cnt[e] < MAXSH) then
              begin cand[n] := e; Inc(n); end;
          if n = 0 then Continue;
          Shuffle;
          j := 0;
          for i := 1 to n - 1 do
            if (ntn[cand[i]] < ntn[cand[j]]) or
               ((ntn[cand[i]] = ntn[cand[j]]) and (cnt[cand[i]] < cnt[cand[j]])) then j := i;
          e := cand[j];
          cur[d][2] := e;
          Inc(ntn[e]); Inc(cnt[e]);
        end;

      // 2) mornings: never the man who worked last night
      for d := 0 to NDAY - 1 do
        begin
          prevNight := -1;
          if d > 0 then prevNight := cur[d - 1][2];
          for e := 0 to NEMP - 1 do taken[e] := False;
          if cur[d][2] >= 0 then taken[cur[d][2]] := True;
          n := 0;
          for e := 0 to NEMP - 1 do
            if (e <> FLeave) and (e <> prevNight) and (cnt[e] < MAXSH) and (not taken[e]) then
              begin cand[n] := e; Inc(n); end;
          if n = 0 then Continue;
          Shuffle;
          j := 0;
          for i := 1 to n - 1 do
            if cnt[cand[i]] < cnt[cand[j]] then j := i;
          e := cand[j];
          cur[d][0] := e;
          Inc(cnt[e]);
        end;

      // 3) evenings
      for d := 0 to NDAY - 1 do
        begin
          for e := 0 to NEMP - 1 do taken[e] := False;
          if cur[d][0] >= 0 then taken[cur[d][0]] := True;
          if cur[d][2] >= 0 then taken[cur[d][2]] := True;
          n := 0;
          for e := 0 to NEMP - 1 do
            if (e <> FLeave) and (cnt[e] < MAXSH) and (not taken[e]) then
              begin cand[n] := e; Inc(n); end;
          if n = 0 then Continue;
          Shuffle;
          j := 0;
          for i := 1 to n - 1 do
            if cnt[cand[i]] < cnt[cand[j]] then j := i;
          e := cand[j];
          cur[d][1] := e;
          Inc(cnt[e]);
        end;

      curCost := ScoreOf(cur);
      if curCost < bestCost then
        begin
          bestCost := curCost;
          bestA := cur;
          if bestCost = 0 then Break;
        end;
    end;

  FBest := bestA;
  FAsg := bestA;
  FCost := bestCost;
  tmp := 0;
  if tmp <> 0 then Exit;
end;

{ -------------------------------------------------------- conflict listing --- }

function TLayaRosterForm.CheckFill: Integer;
var
  d, s, e, c: Integer;
begin
  Result := 0;
  FViol.Clear; FViolN := 0; FGaps := 0;
  for e := 0 to NEMP - 1 do begin FShCnt[e] := 0; FNiCnt[e] := 0; end;
  for d := 0 to NDAY - 1 do
    for s := 0 to NSH - 1 do
      FBad[d][s] := False;

  for d := 0 to NDAY - 1 do
    for s := 0 to NSH - 1 do
      begin
        e := FAsg[d][s];
        if e < 0 then
          begin
            Inc(Result, 1000);
            FBad[d][s] := True;
            FViol.Add(Format('周%s%s班 没人顶上', [DNAME[d], SHORT[s]]));
            Inc(FViolN); Inc(FGaps);
            Continue;
          end;
        Inc(FShCnt[e]);
        if s = 2 then Inc(FNiCnt[e]);
        if (s = 2) and (not CanNight(e)) then
          begin
            Inc(Result, 500);
            FBad[d][s] := True;
            FViol.Add(Format('周%s 给 %s 排了夜班（不能上夜）', [DNAME[d], ENAME[e]]));
            Inc(FViolN);
          end;
        if e = FLeave then
          begin
            Inc(Result, 500);
            FBad[d][s] := True;
            FViol.Add(Format('周%s 给请假的 %s 排了班', [DNAME[d], ENAME[e]]));
            Inc(FViolN);
          end;
      end;

  for e := 0 to NEMP - 1 do
    begin
      if FShCnt[e] > MAXSH then
        begin
          Inc(Result, 60 * (FShCnt[e] - MAXSH));
          FViol.Add(Format('%s 一周 %d 个班（上限 %d）', [ENAME[e], FShCnt[e], MAXSH]));
          Inc(FViolN);
        end;
      if FNiCnt[e] > MAXNT then
        begin
          Inc(Result, 80 * (FNiCnt[e] - MAXNT));
          FViol.Add(Format('%s 一周 %d 个夜班（上限 %d）', [ENAME[e], FNiCnt[e], MAXNT]));
          Inc(FViolN);
        end;
    end;

  for d := 0 to NDAY - 1 do
    begin
      if (FAsg[d][0] >= 0) and (FAsg[d][0] = FAsg[d][1]) then
        begin
          Inc(Result, 90);
          FBad[d][0] := True; FBad[d][1] := True;
          FViol.Add(Format('周%s %s 一天上两班', [DNAME[d], ENAME[FAsg[d][0]]]));
          Inc(FViolN);
        end;
      if (FAsg[d][1] >= 0) and (FAsg[d][1] = FAsg[d][2]) then
        begin
          Inc(Result, 90);
          FBad[d][1] := True; FBad[d][2] := True;
          FViol.Add(Format('周%s %s 一天上两班', [DNAME[d], ENAME[FAsg[d][1]]]));
          Inc(FViolN);
        end;
    end;

  for d := 1 to NDAY - 1 do
    if (FAsg[d - 1][2] >= 0) and (FAsg[d - 1][2] = FAsg[d][0]) then
      begin
        Inc(Result, 40);
        FBad[d][0] := True;
        FViol.Add(Format('%s 夜班下了直接接周%s早班', [ENAME[FAsg[d][0]], DNAME[d]]));
        Inc(FViolN);
      end;

  c := -1;
  for e := 0 to NEMP - 1 do
    if CanNight(e) and (e <> FLeave) then
      if (c < 0) or (FNiCnt[e] > c) then c := FNiCnt[e];
  if c > 0 then
    for e := 0 to NEMP - 1 do
      if CanNight(e) and (e <> FLeave) then Inc(Result, 5 * (c - FNiCnt[e]));

  FMinSh := 99; FMaxSh := 0;
  for e := 0 to NEMP - 1 do
    if e <> FLeave then
      begin
        if FShCnt[e] < FMinSh then FMinSh := FShCnt[e];
        if FShCnt[e] > FMaxSh then FMaxSh := FShCnt[e];
      end;
  if FMinSh = 99 then FMinSh := 0;
end;

procedure TLayaRosterForm.SumUp;
var
  dummy: Integer;
begin
  FAsg := FBest;
  FCost := CheckFill;
  // the naive table is scored by the same checker, counting conflicts not points
  FAsg := FNaive;
  dummy := CheckFill;
  FNaiveViol := FViolN;
  FNaiveBad := FBad;
  FNaiveMsg.Assign(FViol);
  FAsg := FBest;
  FCost := CheckFill;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaRosterForm.Render;
var
  cv: TCanvas;
  i: Integer;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.Brush.Style := bsClear;
  if FLeave < 0 then
    cv.TextOut(10, 4, Format('21 个班位 %d 个人：冲突 %d 处，缺口 %d 个班', [NEMP, FViolN, FGaps]))
  else
    cv.TextOut(10, 4, Format('21 个班位 %d 个人（%s 请假）：冲突 %d 处，缺口 %d 个班',
      [NEMP, ENAME[FLeave], FViolN, FGaps]));

  DrawGrid(cv);
  DrawPeople(cv);
  DrawNaive(cv);
  DrawCompare(cv);

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 368, '这台排的班表，冲突在哪（红框那几格）：');
  cv.Font.Size := 8;
  cv.Brush.Style := bsClear;
  if FViol.Count = 0 then
    begin
      cv.Font.Color := MakeRGB(46, 130, 82);
      cv.TextOut(24, 384, '没有冲突：21 个班都有人、没人超班、没人夜班超额、没有夜班接早班。');
    end
  else
    begin
      cv.Font.Color := MakeRGB(176, 62, 56);
      for i := 0 to Min(FViol.Count, 5) - 1 do
        cv.TextOut(24, 384 + i * 14, Format('%d. %s', [i + 1, FViol[i]]));
      if FViol.Count > 5 then
        cv.TextOut(24, 384 + 5 * 14, Format('…还有 %d 条', [FViol.Count - 5]));
    end;

  // read the result back: that is what makes it trustworthy
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00506A58);
  cv.Brush.Style := bsClear;
  if FGaps = 0 then
    cv.TextOut(10, 440, Format(
      '夜班 7 个全给能上夜的 4 个人分了（%d / %d / %d / %d），刘洋、陈静一晚没排；每人 %d—%d 班，谁都没顶到 5 班上限。',
      [FNiCnt[0], FNiCnt[1], FNiCnt[2], FNiCnt[3], FMinSh, FMaxSh]))
  else
    cv.TextOut(10, 440, Format(
      '夜班 7 个位置只够 %d 个能上夜的人分（每人最多 2 个），缺的那几个班已经标红 —— 不是排法不好，是人不够。',
      [4 - IfThen((FLeave >= 0) and CanNight(FLeave), 1, 0)]));

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(60, 60, 60);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 468, '结论：' + VerdictText);

  cv.Font.Style := [];
  cv.Font.Size := 8;
  cv.Font.Color := TColor($00707070);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 492, '规则：每人每周 ≤5 班、夜班 ≤2 个、夜班下班不接次日早班、一人一天不排两班、刘洋和陈静不上夜班。');
  cv.TextOut(10, 510, '这台做的事：贪心 + 300 次随机重启，把 21 个班位的冲突压到 0；有人请假时不硬排，直接告诉你缺几个班。');

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaRosterForm.DrawGrid(const cv: TCanvas);
var
  d, s, x, y, e: Integer;
  s2: string;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00606060);
  for d := 0 to NDAY - 1 do
    begin
      cv.Brush.Style := bsClear;
      s2 := '周' + DNAME[d];
      cv.TextOut(GX0 + d * CW + (CW - cv.TextWidth(s2)) div 2, 44, s2);
    end;

  for s := 0 to NSH - 1 do
    begin
      cv.Font.Size := 10;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00606060);
      cv.Brush.Style := bsClear;
      cv.TextOut(12, GY0 + s * CH + 5, SHORT[s]);
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := TColor($00909090);
      cv.Brush.Style := bsClear;
      cv.TextOut(12, GY0 + s * CH + 24, TimeSpan[s]);
    end;

  for d := 0 to NDAY - 1 do
    for s := 0 to NSH - 1 do
      begin
        x := GX0 + d * CW;
        y := GY0 + s * CH;
        e := FAsg[d][s];
        cv.Brush.Style := bsSolid;
        if e < 0 then cv.Brush.Color := MakeRGB(250, 226, 224)
        else cv.Brush.Color := ECOLOR[e];
        cv.FillRect(Rect(x + 1, y + 1, x + CW - 1, y + CH - 1));
        cv.Brush.Style := bsClear;
        cv.Pen.Color := MakeRGB(206, 210, 216);
        cv.Pen.Width := 1;
        cv.Rectangle(x, y, x + CW, y + CH);

        if e < 0 then
          begin
            cv.Font.Size := 9;
            cv.Font.Style := [fsBold];
            cv.Font.Color := MakeRGB(186, 62, 56);
            cv.Brush.Style := bsClear;
            cv.TextOut(x + (CW - cv.TextWidth('缺人')) div 2, y + 14, '缺人');
          end
        else
          begin
            cv.Font.Size := 10;
            cv.Font.Style := [fsBold];
            cv.Font.Color := MakeRGB(50, 54, 62);
            cv.Brush.Style := bsClear;
            cv.TextOut(x + (CW - cv.TextWidth(ENAME[e])) div 2, y + 12, ENAME[e]);
          end;

        if FBad[d][s] then
          begin
            cv.Pen.Color := MakeRGB(198, 48, 44);
            cv.Pen.Width := 2;
            cv.Brush.Style := bsClear;
            cv.Rectangle(x + 1, y + 1, x + CW - 1, y + CH - 1);
            cv.Pen.Width := 1;
            cv.Brush.Style := bsSolid;
            cv.Brush.Color := MakeRGB(198, 48, 44);
            cv.Polygon([Point(x + CW - 14, y + 2), Point(x + CW - 2, y + 2), Point(x + CW - 2, y + 14)]);
            cv.Brush.Style := bsClear;
          end;
      end;
end;

procedure TLayaRosterForm.DrawPeople(const cv: TCanvas);
var
  i, k, y: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00505050);
  cv.Brush.Style := bsClear;
  cv.TextOut(470, 44, '每人几个班');

  for i := 0 to NEMP - 1 do
    begin
      y := GY0 + i * 22;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Brush.Style := bsClear;
      if i = FLeave then
        begin
          cv.Font.Color := MakeRGB(170, 96, 92);
          cv.TextOut(470, y, ENAME[i] + '(假)');
        end
      else
        begin
          cv.Font.Color := TColor($00505050);
          cv.TextOut(470, y, ENAME[i]);
        end;

      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(236, 238, 242);
      cv.FillRect(Rect(514, y + 1, 514 + 5 * 14, y + 13));
      for k := 0 to Min(FShCnt[i], 5) - 1 do
        begin
          if FShCnt[i] > MAXSH then cv.Brush.Color := MakeRGB(198, 76, 70)
          else cv.Brush.Color := ECOLOR[i];
          cv.FillRect(Rect(514 + k * 14 + 1, y + 2, 514 + k * 14 + 13, y + 12));
        end;
      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Color := TColor($00707070);
      cv.TextOut(590, y, Format('%d/5', [FShCnt[i]]));
    end;

  cv.Font.Size := 8;
  cv.Font.Color := TColor($00808080);
  cv.Brush.Style := bsClear;
  cv.TextOut(470, GY0 + NEMP * 22 + 2, '夜班数：');
  for i := 0 to NEMP - 1 do
    begin
      if FNiCnt[i] > MAXNT then cv.Font.Color := MakeRGB(186, 62, 56)
      else cv.Font.Color := TColor($00707070);
      cv.Brush.Style := bsClear;
      cv.TextOut(516 + i * 20, GY0 + NEMP * 22 + 2, IntToStr(FNiCnt[i]));
    end;
end;

procedure TLayaRosterForm.DrawNaive(const cv: TCanvas);
var
  d, s, e, x, y, i: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00505050);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 198, '手排长什么样（按人头顺着轮，不看规则）');

  for s := 0 to NSH - 1 do
    begin
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := TColor($00909090);
      cv.Brush.Style := bsClear;
      cv.TextOut(12, 228 + s * 22 + 4, SHORT[s]);
    end;

  for d := 0 to NDAY - 1 do
    for s := 0 to NSH - 1 do
      begin
        x := 44 + d * 30;
        y := 224 + s * 22;
        e := FNaive[d][s];
        cv.Brush.Style := bsSolid;
        cv.Brush.Color := ECOLOR[e];
        cv.FillRect(Rect(x + 1, y + 1, x + 29, y + 21));
        cv.Brush.Style := bsClear;
        cv.Pen.Color := MakeRGB(212, 216, 222);
        cv.Pen.Width := 1;
        cv.Rectangle(x, y, x + 30, y + 22);

        cv.Font.Size := 7;
        cv.Font.Style := [];
        cv.Font.Color := MakeRGB(60, 64, 70);
        cv.Brush.Style := bsClear;
        cv.TextOut(x + (30 - cv.TextWidth(ENAME[e])) div 2, y + 5, ENAME[e]);

        if FNaiveBad[d][s] then
          begin
            cv.Pen.Color := MakeRGB(198, 48, 44);
            cv.Pen.Width := 2;
            cv.Brush.Style := bsClear;
            cv.Rectangle(x + 1, y + 1, x + 29, y + 21);
            cv.Pen.Width := 1;
          end;
      end;

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(176, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(268, 206, Format('这张手排 %d 处不合规：', [FNaiveViol]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Brush.Style := bsClear;
  for i := 0 to Min(FNaiveMsg.Count, 4) - 1 do
    begin
      cv.Font.Color := MakeRGB(150, 76, 72);
      cv.TextOut(268, 226 + i * 15, '· ' + FNaiveMsg[i]);
    end;
end;

procedure TLayaRosterForm.DrawCompare(const cv: TCanvas);
var
  y, w1, w2, mx: Integer;
begin
  y := 296;
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00505050);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, y, '同一个班表，两套排法的冲突数');

  mx := Max(FNaiveViol, FViolN);
  if mx < 4 then mx := 4;

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00707070);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, y + 18, '手排');
  cv.TextOut(10, y + 36, '这台');

  w1 := Round(FNaiveViol / mx * 300);
  w2 := Round(FViolN / mx * 300);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(196, 200, 208);
  cv.FillRect(Rect(56, y + 16, 56 + Max(w1, 2), y + 28));
  if FViolN = 0 then cv.Brush.Color := MakeRGB(72, 150, 96)
  else cv.Brush.Color := MakeRGB(198, 76, 70);
  cv.FillRect(Rect(56, y + 34, 56 + Max(w2, 2), y + 46));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.Brush.Style := bsClear;
  cv.TextOut(56 + Max(w1, 2) + 6, y + 17, IntToStr(FNaiveViol) + ' 处');
  if FViolN = 0 then cv.Font.Color := MakeRGB(46, 130, 82)
  else cv.Font.Color := MakeRGB(176, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(56 + Max(w2, 2) + 6, y + 35, IntToStr(FViolN) + ' 处');
  cv.Font.Style := [];
end;

procedure TLayaRosterForm.UpdateKpi;
begin
  lblV1.Caption := IntToStr(FViolN) + ' 处';
  lblV2.Caption := IntToStr(FGaps) + ' 个';
  if FLeave < 0 then lblV3.Caption := '没人请假' else lblV3.Caption := ENAME[FLeave];
  lblV4.Caption := IntToStr(FNaiveViol) + ' 处';
  if FGaps > 0 then lblV1.Font.Color := MakeRGB(186, 62, 56)
  else if FViolN > 0 then lblV1.Font.Color := MakeRGB(186, 120, 40)
  else lblV1.Font.Color := MakeRGB(40, 120, 78);
end;

procedure TLayaRosterForm.SaveStatsCsv;
var
  sl: TStringList;
  d, s: Integer;
  lv, who: string;
begin
  sl := TStringList.Create;
  try
    if FLeave < 0 then lv := 'none' else lv := ENAME[FLeave];
    sl.Add('metric|value');
    sl.Add('leave|' + lv);
    sl.Add(Format('violations|%d', [FViolN]));
    sl.Add(Format('gaps|%d', [FGaps]));
    sl.Add(Format('naive_violations|%d', [FNaiveViol]));
    sl.Add(Format('cost|%.0f', [FCost]));
    for d := 0 to NDAY - 1 do
      for s := 0 to NSH - 1 do
        begin
          if FAsg[d][s] < 0 then who := 'none' else who := ENAME[FAsg[d][s]];
          sl.Add(Format('slot_%d_%d|%s', [d, s, who]));
        end;
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaRosterForm.SaveScreenshot;
var
  shot: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  shot := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, shot) then
    FLog.Write_('screenshot : ' + ExtractFileName(shot))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaRosterForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

function TLayaRosterForm.LocalKey: string;
begin
  if FGaps > 0 then Result := 'hire'
  else if FViolN > 0 then Result := 'swap'
  else Result := 'ok';
end;

function TLayaRosterForm.VerdictText: string;
var
  cann: Integer;
begin
  if FGaps > 0 then
    begin
      cann := 4;
      if (FLeave >= 0) and CanNight(FLeave) then Dec(cann);
      Result := Format('缺 %d 个班排不上：能上夜班的只剩 %d 人 × 2 个 = %d 个夜班，可这周要 7 个 —— 再怎么调也盖不住，得借人或招人',
        [FGaps, cann, cann * MAXNT]);
    end
  else if FViolN > 0 then
    Result := Format('还有 %d 处冲突：要么调班，要么这周认了加班费', [FViolN])
  else
    Result := '21 个班全排上了，没超班、没夜班接早班、夜班也摊平了 —— 这张表可以直接贴出去';
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaRosterForm.AttachService;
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

procedure TLayaRosterForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
    if ok then
      begin
        ok := FClient.Ping;
        if not ok then msg := 'channel opened but ping failed';
      end;
  except
    ok := False;
  end;
  FServiceReady := ok;
  if msg = '' then msg := 'no message';
  FLog.Write_('attach msg : ' + string(msg));
end;

procedure TLayaRosterForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
      LogLine('attach ok  : ' + FConfig.Endpoint);
    end
  else
    begin
      lblService.Caption := '服务：连接失败（本机照排）';
      LogLine('attach fail');
    end;
end;

procedure TLayaRosterForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaRosterForm.btnAdviceClick(Sender: TObject);
var
  state, leaveLine: string;
  nightStaff, nightCap: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + VerdictText;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  if FLeave < 0 then leaveLine := 'Nobody is on leave this week.'
  else leaveLine := Format('%s is on leave for the whole week.', [ENAME[FLeave]]);
  nightStaff := 4;
  if (FLeave >= 0) and CanNight(FLeave) then Dec(nightStaff);
  nightCap := nightStaff * MAXNT;

  state := Format(
    'A community pharmacy in China. Six staff, seven days, three shifts a day ' +
    '(morning 8-16, evening 16-24, night 0-8), so 21 shift slots. House rules: at most 5 ' +
    'shifts per person per week, at most 2 night shifts, nobody works the morning shift ' +
    'right after a night shift, nobody works two shifts in one day, and two of the six ' +
    '(Liu Yang and Chen Jing) cannot work nights at all. %s ' +
    'The roster the planner just produced: %d rule violations, %d shift slots left ' +
    'uncovered. Night capacity check: %d staff are available for nights, each at most 2, ' +
    'so at most %d of the 7 night slots can be covered; night shifts are split %d/%d/%d/%d. ' +
    'Question: what should the manager do with this roster - post it as it stands, keep ' +
    'swapping shifts inside the team, or bring in outside help because the night capacity ' +
    'is short?',
    [leaveLine, FViolN, FGaps, nightStaff, nightCap, FNiCnt[0], FNiCnt[1], FNiCnt[2], FNiCnt[3]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act',
    'Decide what the store manager should do with this week''s roster.');
  LayaChoiceOption(FQuestions.O['act'], 'ok',
    'Post the roster as it is - correct when violations = 0 and uncovered slots = 0');
  LayaChoiceOption(FQuestions.O['act'], 'swap',
    'Keep swapping shifts inside the team - correct when some rule is broken but every slot is covered');
  LayaChoiceOption(FQuestions.O['act'], 'hire',
    'Bring in outside help - only correct when the night-capable staff cannot cover all 7 night slots');

  LogLine('advice    : 本机 ' + LocalKey + ' → ' + VerdictText);
  lblAdvice.Caption := '（laya 正在看这张班表…）';
  TLayaBusy.Show(Self, '正在判这表能不能贴…', '模型看规则冲突，本机重算 21 个班位');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaRosterForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaRosterForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('act');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, LocalKey]));
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '一致 → ' + VerdictText
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '模型这票不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '不一致 —— 以店长最后签字为准';
  SaveStatsCsv;
end;

procedure TLayaRosterForm.ReplanWork;
begin
  Plan;
end;

procedure TLayaRosterForm.ReplanDone;
begin
  TLayaBusy.Hide(Self);
  SumUp;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('replan    : 冲突 %d、缺口 %d（%s）', [FViolN, FGaps, LocalKey]));
end;

procedure TLayaRosterForm.btnLeaveClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if FLeave < 0 then FLeave := 0 else FLeave := -1;
  if FLeave < 0 then btnLeave.Caption := '张伟请假' else btnLeave.Caption := '张伟回来';
  TLayaBusy.Show(Self, '正在重排…', '21 个班位，300 次随机重启');
  FRunner.Start(@ReplanWork, @ReplanDone);
end;

procedure TLayaRosterForm.btnReplanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  TLayaBusy.Show(Self, '正在重排…', '再搜一遍，看能不能更好');
  FRunner.Start(@ReplanWork, @ReplanDone);
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaRosterForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 不请假 → 冲突 %d、缺口 %d；手排 %d', [FViolN, FGaps, FNaiveViol]));
        FLeave := 0; Plan; SumUp; UpdateKpi;
        LogLine(Format('selftest  : 张伟请假 → 冲突 %d、缺口 %d（%s）', [FViolN, FGaps, LocalKey]));
        FLeave := -1; Plan; SumUp; Render; UpdateKpi; SaveStatsCsv;
        LogLine(Format('selftest  : 复位 → 冲突 %d、缺口 %d（%s）', [FViolN, FGaps, LocalKey]));
        Update; Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
        FChart.SaveToFile(ExtractFilePath(Application.ExeName) + FBaseName + '_chart.png');
        FCaptured := True;
        Close;
      except
        on E: Exception do
          begin
            LogLine('selftest ERR: ' + E.ClassName + ': ' + E.Message);
            Halt(2);
          end;
      end;
    end;
end;

procedure TLayaRosterForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FRnd := 20261209;
  FLeave := -1;
  FViol := TStringList.Create;
  FNaiveMsg := TStringList.Create;

  // log first: a construction failure must leave a trace
  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    MakeNaive;
    Plan;
    SumUp;
    FLog.Write_('step       : plan ok');

    LayoutAll;
    Render;
    UpdateKpi;
    FLog.Write_('step       : ui+render ok');

    FClient := nil; FManager := nil;
    FState := nil;
    FStates := TStringList.Create;
    FQuestions := nil;
    mmoLog.Lines.Clear;

    FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
    lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
    FLog.Write_('endpoint   : ' + FConfig.Endpoint);

    LogLine(Format('start     : 冲突 %d、缺口 %d、手排 %d → %s',
      [FViolN, FGaps, FNaiveViol, LocalKey]));

    FRunner := TLayaRunner.Create;
    FTimer := TTimer.Create(Self);
    FTimer.Interval := 120;
    FTimer.OnTimer := @TimerTick;
    FTimer.Enabled := True;
  except
    on E: Exception do
      begin
        FLog.Write_('create ERR : ' + E.ClassName + ': ' + E.Message);
        if FSelfTest then Halt(3);
      end;
  end;
end;

procedure TLayaRosterForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaRosterForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FNaiveMsg);
  FreeAndNil(FViol);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FLog);
end;

procedure TLayaRosterForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaRosterForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.

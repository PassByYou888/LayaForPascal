unit _223_Laya_MoldSeq_LCL_Frm;
// ============================================================================
//  _223_Laya_MoldSeq - injection-moulding changeover sequencing (LCL port of
//  the VCL demo). Eight moulds share one machine at 60/80/100 C. Scheduling by
//  due date alone makes the temperature walk 60->100->60, burning two shifts in
//  heating and cooling; scheduling by temperature lets the rush orders go late.
//  The sequence itself is the cost, so here the schedule is a drag-able list
//  and a temperature staircase shows every ramp as a slanted segment.
//
//  Port notes (kept close to the original so the numbers stay comparable):
//    * changeover = 20 min base + 1.2 min per degree of temperature difference
//    * cost = changeover minutes + late hours * 60
//    * local search = take any mould out and insert it anywhere, accept one
//      improving move per round, stop when a round finds nothing (local optimum)
//
//  Files next to the exe (relative names only, never absolute paths):
//      _223_Laya_MoldSeq_LCL_service.json   read at start-up
//      _223_Laya_MoldSeq_LCL_run.log        written at start-up
//      _223_Laya_MoldSeq_LCL_stats.csv      written at exit
//      _223_Laya_MoldSeq_LCL_screen.png     written at exit
//
//  Command line: -selftest   run the neighbourhood search, snapshot, exit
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
  PW = 640; PH = 540;                       // board bitmap size
  MOLD_N = 8;                               // eight moulds, one machine
  LIST_X = 12; LIST_Y = 52; LIST_W = 360; ROW_H = 40;
  CH_X = 404; CH_Y = 56; CH_W = 224; CH_H = 250;   // temperature staircase
  TMIN = 40.0; TMAXC = 110.0;                // temperature axis, C
  TSPAN = 720.0;                             // time axis 0..720 min
  RUN_MIN = 45.0;                            // production time per mould
  BASE_CHG = 20.0;                           // fixed changeover time
  PER_DEG = 1.2;                             // extra minutes per degree delta
  LATE_W = 60.0;                             // one late hour costs 60 minutes
  T0 = 60.0;                                 // machine temperature at start-up

type
  TMold = record
    Code, Product: string;
    T: Integer;                              // mould temperature, C
    Due: Double;                             // due date, hours from now
  end;

  TLayaMoldForm = class(TForm)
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
    lblCap5: TLabel;
    lblV5: TLabel;
    btnSearch: TButton;
    btnDue: TButton;
    btnReset: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnSearchClick(Sender: TObject);
    procedure btnDueClick(Sender: TObject);
    procedure btnResetClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FM: array[0..MOLD_N - 1] of TMold;
    FOrder, FSaved: array[0..MOLD_N - 1] of Integer;
    FDragIdx: Integer;
    FChange, FLate, FScore, FFinish: Double;
    FBestScore: Double;
    FBestOrder: array[0..MOLD_N - 1] of Integer;
    FRowFinish: array[0..MOLD_N - 1] of Double;
    FIter: Integer;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing: Boolean;
    FSelfTest, FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    procedure LayoutAll;
    procedure LoadMolds;
    procedure ResetOrder;
    procedure ComputeSeq;
    function  LocalKey: string;
    function  VerdictText: string;
    procedure NeighborSearch;
    procedure Render;
    procedure UpdateKpi;
    function  RowAt(const Y: Integer): Integer;
    function  XT(const t: Double): Integer;
    function  YT(const tc: Double): Integer;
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
  LayaMoldForm: TLayaMoldForm;

implementation

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020C0);
  CL_GRID = TColor($00E4E6EA);
  CL_T60 = TColor($00B08A50);               // 60 C band
  CL_T80 = TColor($0040A0D0);               // 80 C band
  CL_T100 = TColor($005050C0);              // 100 C band

// Draw a rectangle outline with an explicit pen width, then restore width 1 so
// later strokes are not silently thickened.
procedure FramePx4(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col;
  c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top);
  c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1);
  c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

function TCol(const t: Integer): TColor;
begin
  if t <= 60 then Result := CL_T60
  else if t <= 80 then Result := CL_T80
  else Result := CL_T100;
end;

// Delphi's Format('%.1f') sends an exact decimal tie to the even digit while
// FPC sends it away from zero. The VCL build printed 1.8 h for a lateness of
// exactly 1.85 h, so the reporting layer must copy the Delphi rule or the CSV
// stops being byte-identical (see porting KB section 43).
function RoundHalfEven(const x: Double): Int64;
var
  n: Int64;
  f: Double;
begin
  n := Trunc(x);
  f := x - n;
  if f > 0.5 + 1E-9 then Inc(n)
  else if f < 0.5 - 1E-9 then
    begin
      // keep the truncated value
    end
  else if Odd(n) then Inc(n);          // tie -> nearest even neighbour
  Result := n;
end;

function FormatOne(const v: Double): string;
var
  r: Int64;
begin
  r := RoundHalfEven(Abs(v) * 10);
  Result := IntToStr(r div 10) + '.' + IntToStr(r mod 10);
  if v < 0 then Result := '-' + Result;
end;
{ ---------------------------------------------------------------- data --- }

procedure TLayaMoldForm.LoadMolds;
begin
  FM[0].Code := 'M-101'; FM[0].Product := '面板';   FM[0].T := 80;  FM[0].Due := 7.5;
  FM[1].Code := 'M-102'; FM[1].Product := '底座';   FM[1].T := 60;  FM[1].Due := 6.5;
  FM[2].Code := 'M-103'; FM[2].Product := '外壳';   FM[2].T := 100; FM[2].Due := 8.5;
  FM[3].Code := 'M-104'; FM[3].Product := '卡扣';   FM[3].T := 60;  FM[3].Due := 9;
  FM[4].Code := 'M-105'; FM[4].Product := '镜片';   FM[4].T := 100; FM[4].Due := 6;
  FM[5].Code := 'M-106'; FM[5].Product := '支架';   FM[5].T := 80;  FM[5].Due := 7;
  FM[6].Code := 'M-107'; FM[6].Product := '密封圈'; FM[6].T := 60;  FM[6].Due := 8;
  FM[7].Code := 'M-108'; FM[7].Product := '齿轮';   FM[7].T := 100; FM[7].Due := 9.5;
end;

// The planner's default: earliest due date first (a stable insertion sort, so
// ties keep the original order and the demo is reproducible).
procedure TLayaMoldForm.ResetOrder;
var
  i, j, k, tmp: Integer;
begin
  for i := 0 to MOLD_N - 1 do FOrder[i] := i;
  for i := 0 to MOLD_N - 2 do
    for j := i + 1 to MOLD_N - 1 do
      if FM[FOrder[j]].Due < FM[FOrder[i]].Due - 1E-9 then
        begin
          tmp := FOrder[i]; FOrder[i] := FOrder[j]; FOrder[j] := tmp;
        end;
  for k := 0 to MOLD_N - 1 do
    begin
      FBestOrder[k] := FOrder[k];
      FSaved[k] := FOrder[k];
    end;
  FBestScore := 1E9;
  FIter := 0;
  FDragIdx := -1;
  ComputeSeq;
end;

procedure TLayaMoldForm.ComputeSeq;
var
  i, idx: Integer;
  t, temp, c: Double;
begin
  t := 0; temp := T0; FChange := 0; FLate := 0;
  for i := 0 to MOLD_N - 1 do
    begin
      idx := FOrder[i];
      c := BASE_CHG + Abs(FM[idx].T - temp) * PER_DEG;
      FChange := FChange + c;
      t := t + c;                          // wait for the temperature to move
      temp := FM[idx].T;
      t := t + RUN_MIN;                    // then produce
      FRowFinish[i] := t;
      if t / 60 > FM[idx].Due then FLate := FLate + (t / 60 - FM[idx].Due);
    end;
  FFinish := t;
  FScore := FChange + FLate * LATE_W;
end;

function TLayaMoldForm.LocalKey: string;
begin
  if FScore <= FBestScore + 0.5 then Result := 'keep' else Result := 'reseq';
end;

function TLayaMoldForm.VerdictText: string;
begin
  if FLate > 0.05 then
    Result := '逾期 ' + FormatOne(FLate) + ' h：换模省了时间，交期还是赶不上'
  else if FScore > FBestScore + 0.5 then
    Result := Format('赶得上，但还能省 %.0f min：点【邻域搜索】看相邻交换的结果',
      [FScore - FBestScore])
  else
    Result := Format('可以开工：换模等 %.0f min，逾期 0，%.0f h 全部下机',
      [FChange, FFinish / 60]);
end;

// Insertion neighbourhood: pick any mould out of the sequence and drop it into
// any other slot (this contains the adjacent swap as a special case). Accept the
// single best improving move per round; a round with no improvement stops the
// search. That is a local optimum, not a global one - and the demo says so.
procedure TLayaMoldForm.NeighborSearch;
var
  i, j, k, guard, bi, bj: Integer;
  improved: Boolean;
  bestC, c: Double;
  seqTmp: array[0..MOLD_N - 1] of Integer;

  procedure TakeInsert(var A: array of Integer; const From, Dest: Integer);
  var
    kk, held: Integer;
  begin
    held := A[From];
    if Dest > From then
      for kk := From to Dest - 1 do A[kk] := A[kk + 1]
    else
      for kk := From downto Dest + 1 do A[kk] := A[kk - 1];
    A[Dest] := held;
  end;

  function SeqCost(const A: array of Integer): Double;
  var
    ii, idx: Integer;
    tt, temp, cc, late: Double;
  begin
    tt := 0; temp := T0; cc := 0; late := 0;
    for ii := 0 to MOLD_N - 1 do
      begin
        idx := A[ii];
        cc := cc + BASE_CHG + Abs(FM[idx].T - temp) * PER_DEG;
        tt := tt + BASE_CHG + Abs(FM[idx].T - temp) * PER_DEG;
        temp := FM[idx].T;
        tt := tt + RUN_MIN;
        if tt / 60 > FM[idx].Due then late := late + (tt / 60 - FM[idx].Due);
      end;
    Result := cc + late * LATE_W;
  end;

begin
  guard := 0; improved := True; FIter := 0;
  while improved and (guard < 50) do
    begin
      improved := False;
      Inc(guard);
      bestC := FScore;
      bi := -1; bj := -1;
      for i := 0 to MOLD_N - 1 do
        for j := 0 to MOLD_N - 1 do
          begin
            if i = j then Continue;
            for k := 0 to MOLD_N - 1 do seqTmp[k] := FOrder[k];
            TakeInsert(seqTmp, i, j);
            c := SeqCost(seqTmp);
            if c < bestC - 0.01 then
              begin
                bestC := c; bi := i; bj := j;
              end;
          end;
      if bi >= 0 then
        begin
          TakeInsert(FOrder, bi, bj);
          ComputeSeq;
          improved := True;
          Inc(FIter);
          LogLine(Format('search     : 拿起 %s 插到第 %d 位 → 代价 %.0f min',
            [FM[FOrder[bj]].Code, bj + 1, FScore]));
        end;
    end;
  ComputeSeq;
  FBestScore := FScore;
  for i := 0 to MOLD_N - 1 do FBestOrder[i] := FOrder[i];
  LogLine(Format('search     : 插入邻域 %d 次改进后落定，换模 %.0f min，逾期 %s h，代价 %.0f min',
    [FIter, FChange, FormatOne(FLate), FScore]));
end;

{ ------------------------------------------------------------------ draw --- }

function TLayaMoldForm.XT(const t: Double): Integer;
begin
  Result := CH_X + Round(t / TSPAN * CH_W);
end;

function TLayaMoldForm.YT(const tc: Double): Integer;
begin
  Result := CH_Y + CH_H - Round((tc - TMIN) / (TMAXC - TMIN) * CH_H);
end;

procedure TLayaMoldForm.Render;
var
  i, y, x0, idx: Integer;
  t, temp, c: Double;
  r: TRect;
begin
  if FChart = nil then Exit;
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite;
      Font.Style := [fsBold];
      Font.Size := 10;
      Font.Color := CL_INK;
      TextOut(14, 8, '排产单（按住行上下拖 = 换顺序）');
      Font.Style := [];
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(14, 28, '序号 / 模号 / 产品 / 模温 / 交期 —— 温度越跳，等得越久');

      // ---- the order list --------------------------------------------------
      for i := 0 to MOLD_N - 1 do
        begin
          idx := FOrder[i];
          y := LIST_Y + i * ROW_H;
          r := Rect(LIST_X, y, LIST_X + LIST_W, y + ROW_H - 4);
          if i = FDragIdx then Brush.Color := TColor($00E8F4E0)
          else Brush.Color := TColor($00FAFBFC);
          FillRect(r);
          FramePx4(FChart.Canvas, r, CL_GRID, 1);

          Brush.Color := clWhite;
          Font.Size := 9;
          Font.Color := CL_MUTE;
          TextOut(LIST_X + 8, y + 11, Format('%d', [i + 1]));

          // temperature band
          Brush.Color := TCol(FM[idx].T);
          FillRect(Rect(LIST_X + 30, y + 6, LIST_X + 36, y + ROW_H - 10));

          Brush.Color := clWhite;
          Font.Size := 10;
          Font.Style := [fsBold];
          Font.Color := CL_INK;
          TextOut(LIST_X + 46, y + 4, FM[idx].Code);
          Font.Style := [];
          Font.Size := 9;
          Font.Color := TColor($00505058);
          TextOut(LIST_X + 116, y + 5, FM[idx].Product);

          Font.Size := 9;
          Font.Color := TCol(FM[idx].T);
          TextOut(LIST_X + 196, y + 5, Format('%d ℃', [FM[idx].T]));

          Font.Size := 9;
          Font.Color := TColor($00606068);
          TextOut(LIST_X + 252, y + 5, Format('交期 %.1f h', [FM[idx].Due]));

          Font.Size := 8;
          Font.Color := CL_MUTE;
          TextOut(LIST_X + 252, y + 20, Format('下机 %.0f min', [FRowFinish[i]]));

          // drag handle
          Pen.Color := TColor($00C0C4CA);
          MoveTo(LIST_X + LIST_W - 16, y + 12);
          LineTo(LIST_X + LIST_W - 16, y + 24);
          Pen.Width := 2;
          MoveTo(LIST_X + LIST_W - 16, y + 12);
          LineTo(LIST_X + LIST_W - 16, y + 24);
          Pen.Width := 1;
        end;

      // ---- temperature staircase ------------------------------------------
      r := Rect(CH_X, CH_Y, CH_X + CH_W, CH_Y + CH_H);
      FramePx4(FChart.Canvas, r, TColor($0090949A), 1);
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(CH_X - 2, CH_Y - 22, '模温阶梯（每段 = 等换模 + 生产）');

      Pen.Color := CL_GRID;
      for i := 0 to 3 do
        begin
          y := YT(TMIN + i * 20);
          MoveTo(CH_X + 1, y);
          LineTo(CH_X + CH_W - 1, y);
          Brush.Color := clWhite;
          Font.Size := 7;
          Font.Color := CL_MUTE;
          TextOut(CH_X - 22, y - 6, Format('%d', [Round(TMIN + i * 20)]));
        end;

      // due-date verticals (dotted)
      for i := 0 to MOLD_N - 1 do
        begin
          x0 := XT(FM[i].Due * 60);
          if (x0 > CH_X) and (x0 < CH_X + CH_W) then
            begin
              Pen.Style := psDot;
              Pen.Color := TColor($00D8A0A0);
              MoveTo(x0, CH_Y + 1);
              LineTo(x0, CH_Y + CH_H - 1);
              Pen.Style := psSolid;
            end;
        end;

      // temperature trace: slanted = changeover, flat = production
      t := 0; temp := T0;
      Pen.Width := 2;
      for i := 0 to MOLD_N - 1 do
        begin
          idx := FOrder[i];
          c := BASE_CHG + Abs(FM[idx].T - temp) * PER_DEG;
          if FM[idx].T > temp then Pen.Color := TColor($004080D0)
          else Pen.Color := TColor($00C08040);
          MoveTo(XT(t), YT(temp));
          LineTo(XT(t + c), YT(FM[idx].T));
          Pen.Color := TCol(FM[idx].T);
          MoveTo(XT(t + c), YT(FM[idx].T));
          LineTo(XT(t + c + RUN_MIN), YT(FM[idx].T));
          Brush.Color := clWhite;
          Font.Size := 7;
          Font.Color := TColor($00505058);
          TextOut(XT(t + c) + 2, YT(FM[idx].T) - 14, Copy(FM[idx].Code, 3, 3));
          t := t + c + RUN_MIN;
          temp := FM[idx].T;
        end;

      // "now" marker at the end of the schedule
      Pen.Color := CL_INK;
      Pen.Width := 1;
      MoveTo(XT(t), CH_Y + 1);
      LineTo(XT(t), CH_Y + CH_H - 1);
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_INK;
      TextOut(CH_X + 2, CH_Y + CH_H + 2, Format('0 → %.0f min', [t]));

      // ---- summary strip ---------------------------------------------------
      FramePx4(FChart.Canvas, Rect(12, 388, PW - 12, 470), CL_GRID, 1);
      Brush.Color := clWhite;
      Font.Size := 10;
      Font.Style := [fsBold];
      Font.Color := CL_INK;
      TextOut(24, 400, Format('换模等待 %.0f min   +   逾期 %s h × 60   =   代价 %.0f min',
        [FChange, FormatOne(FLate), FScore]));
      Font.Style := [];
      Font.Size := 9;
      Font.Color := CL_MUTE;
      TextOut(24, 424, Format('八副模全部下机：%.0f min（%.1f h）。灰色竖点线 = 各模交期。',
        [FFinish, FFinish / 60]));
      if FScore > FBestScore + 0.5 then
        begin
          Font.Style := [fsBold];
          Font.Color := TColor($00208060);
          TextOut(24, 446, Format('最优顺序还能省 %.0f min（点邻域搜索）', [FScore - FBestScore]));
          Font.Style := [];
        end
      else
        begin
          Font.Style := [fsBold];
          Font.Color := CL_GOOD;
          TextOut(24, 446, '这一版已经是插入邻域爬不动的位置');
          Font.Style := [];
        end;
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaMoldForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f min', [FChange]);
  lblV2.Caption := FormatOne(FLate) + ' h';
  lblV3.Caption := Format('%.0f min', [FScore]);
  lblV4.Caption := Format('%.0f min（差 %.0f）', [FBestScore, FScore - FBestScore]);
  lblV5.Caption := VerdictText;
  if FLate > 0.05 then lblV5.Font.Color := CL_BAD
  else if FScore > FBestScore + 0.5 then lblV5.Font.Color := TColor($00208060)
  else lblV5.Font.Color := CL_GOOD;
end;

{ ------------------------------------------------------------- interaction --- }

function TLayaMoldForm.RowAt(const Y: Integer): Integer;
begin
  Result := -1;
  if (Y < LIST_Y) or (Y > LIST_Y + MOLD_N * ROW_H) then Exit;
  Result := (Y - LIST_Y) div ROW_H;
  if Result > MOLD_N - 1 then Result := MOLD_N - 1;
end;

procedure TLayaMoldForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i: Integer;
begin
  if Button <> mbLeft then Exit;
  if (X < LIST_X) or (X > LIST_X + LIST_W) then Exit;
  i := RowAt(Y);
  if i < 0 then Exit;
  FDragIdx := i;
  for i := 0 to MOLD_N - 1 do FSaved[i] := FOrder[i];
  Render;
  LogLine(Format('pick       : 第 %d 行 %s（%d ℃）',
    [FDragIdx + 1, FM[FOrder[FDragIdx]].Code, FM[FOrder[FDragIdx]].T]));
end;

// Dragging a row past its neighbour swaps them one step at a time, so the
// staircase redraws while the finger is still moving.
procedure TLayaMoldForm.BoardMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  tgt, i, tmp: Integer;
begin
  if FDragIdx < 0 then Exit;
  tgt := RowAt(Y);
  if (tgt < 0) or (tgt = FDragIdx) then Exit;
  if tgt > FDragIdx then
    for i := FDragIdx to tgt - 1 do
      begin
        tmp := FOrder[i]; FOrder[i] := FOrder[i + 1]; FOrder[i + 1] := tmp;
      end
  else
    for i := FDragIdx downto tgt + 1 do
      begin
        tmp := FOrder[i]; FOrder[i] := FOrder[i - 1]; FOrder[i - 1] := tmp;
      end;
  FDragIdx := tgt;
  ComputeSeq;
  Render;
  UpdateKpi;
end;

procedure TLayaMoldForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if FDragIdx < 0 then Exit;
  LogLine(Format('reorder    : %s 挪到第 %d 位 → 换模 %.0f min，逾期 %s h，代价 %.0f min',
    [FM[FOrder[FDragIdx]].Code, FDragIdx + 1, FChange, FLate, FScore]));
  if FScore > FBestScore + 0.5 then
    LogLine('reorder    : 这一版比最优差，点【邻域搜索】对照');
  FDragIdx := -1;
  ComputeSeq;
  Render;
  UpdateKpi;
end;

procedure TLayaMoldForm.btnSearchClick(Sender: TObject);
var
  i: Integer;
begin
  NeighborSearch;
  for i := 0 to MOLD_N - 1 do FSaved[i] := FOrder[i];
  Render;
  UpdateKpi;
  lblAdvice.Caption :=
    '邻域搜索：从当前顺序出发，把任意一副模拿起来插到别处，代价不再下降就停（局部最优）。';
end;

procedure TLayaMoldForm.btnDueClick(Sender: TObject);
begin
  ResetOrder;
  FBestScore := 1E9;
  NeighborSearch;                        // remember the optimum for comparison
  ResetOrder;                            // then go back to EDD
  Render;
  UpdateKpi;
  LogLine(Format('due order  : 回到按交期排 → 换模 %.0f min，逾期 %s h，代价 %.0f min',
    [FChange, FormatOne(FLate), FScore]));
end;

procedure TLayaMoldForm.btnResetClick(Sender: TObject);
var
  i: Integer;
begin
  for i := 0 to MOLD_N - 1 do FOrder[i] := FSaved[i];
  FDragIdx := -1;
  ComputeSeq;
  Render;
  UpdateKpi;
  LogLine('reset      : 回到拖动之前的那一版');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaMoldForm.AttachService;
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

procedure TLayaMoldForm.AttachWork;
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

procedure TLayaMoldForm.AttachDone;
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

procedure TLayaMoldForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaMoldForm.btnAdviceClick(Sender: TObject);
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
    'Injection moulding changeover sequencing. %d moulds on one machine, mould ' +
    'temperatures 60, 80 and 100 C. Current sequence changeover wait %.0f minutes, ' +
    'late delivery %.1f hours, cost %.0f minutes. Best sequence found by insertion ' +
    'moves costs %.0f minutes. Question: keep this sequence or resequence?',
    [MOLD_N, FChange, FLate, FScore, FBestScore]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition', 'Decide the mould sequence.');
  LayaChoiceOption(FQuestions.O['disposition'], 'keep', 'Run this sequence');
  LayaChoiceOption(FQuestions.O['disposition'], 'reseq', 'Resequence to save changeover');

  LogLine(Format('advice     : local=%s（换模 %.0f min，逾期 %.1f h）',
    [LocalKey, FChange, FLate]));
  lblAdvice.Caption := '（laya 正在看排产单…）';
  TLayaBusy.Show(Self, '正在判排产…', '模型看换模等待与交期');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaMoldForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaMoldForm.AdviceDone;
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
      '本机：' + local + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以阶梯图上算出来的换模分钟和逾期小时为准。' + LineEnding +
      '模型没看过每副模的温差，它只读文字。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaMoldForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('change_min|%.0f', [FChange]));
    sl.Add('late_h|' + FormatOne(FLate));
    sl.Add(Format('cost_min|%.0f', [FScore]));
    sl.Add(Format('best_min|%.0f', [FBestScore]));
    sl.Add('finish_h|' + FormatOne(FFinish / 60));
    sl.Add(Format('iters|%d', [FIter]));
    for i := 0 to MOLD_N - 1 do
      sl.Add(Format('seq|%d|%s|%d|%d', [i + 1, FM[FOrder[i]].Code, FM[FOrder[i]].T,
        Round(FM[FOrder[i]].Due * 10)]));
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

procedure TLayaMoldForm.SaveScreenshot;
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

procedure TLayaMoldForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaMoldForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        NeighborSearch;
        Render;
        UpdateKpi;
        LogLine(Format('selftest   : 最优顺序换模 %.0f min，逾期 %s h，代价 %.0f min',
          [FChange, FormatOne(FLate), FScore]));
        Update;
        Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
        FCaptured := True;
        SaveStatsCsv;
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

{ ------------------------------------------------------------------- form --- }

procedure TLayaMoldForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FCaptured := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  LayoutAll;
  LoadMolds;
  ResetOrder;
  Render;
  UpdateKpi;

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

  LogLine('shop       : 8 副模 / 一台机 / 模温 60-80-100 ℃，换模 20 min + 温差×1.2 min');
  LogLine(Format('due order  : 按交期排 → 换模 %.0f min，逾期 %s h，代价 %.0f min',
    [FChange, FormatOne(FLate), FScore]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaMoldForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaMoldForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

procedure TLayaMoldForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaMoldForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.

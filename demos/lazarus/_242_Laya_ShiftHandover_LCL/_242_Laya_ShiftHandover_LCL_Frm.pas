unit _242_Laya_ShiftHandover_LCL_Frm;
// ============================================================================
//  _242_Laya_ShiftHandover - what to hand over in 90 minutes (Lazarus/LCL port).
//
//  Why this demo exists: the night shift leaves a dozen open items behind and
//  the handover window is thirty to ninety minutes. Veterans pick by feel; the
//  high-risk item they skipped shows up next morning with a blocked fire aisle.
//  A handover sheet is not a log, it is a task pack the next shift has to walk
//  and re-measure - i.e. a knapsack problem with travel time.
//
//  Three picking methods:
//    0 risk first   - highest score first (closest to gut feeling)
//    1 ratio first  - risk per minute, the most risk per minute spent
//    2 oldest first - ordered by occurrence time (the handover book as-is)
//
//  Port notes:
//    * purely integer data (12 items, risk 0..100, minutes), so the three
//      methods and the coverage curve are reproduction-exact; the only Double
//      values are the coverage percentages;
//    * "Max(0, Min(100, v))" from the Delphi source is replaced by ClampD(): FPC
//      cannot pick a Min/Max overload when the arguments mix Integer and Double,
//      and a silent Single conversion there would move the plotted point;
//    * LocalKey() mutates the selection while probing "what if the budget grew
//      by 30 minutes", so it always restores the active method before returning;
//      the same order is kept here or the stats would be saved from a probe state;
//    * the budget drag area is the coverage chart box (y 366..492), matching the
//      label hint that says "drag this line to change the budget";
//    * offline stats leave laya_pick / laya_prob empty - the golden pair was
//      captured with the model attached, so use "-selftest -attach".
//
//  Files next to the exe (relative names only):
//      _242_Laya_ShiftHandover_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest            log the three methods, snapshot, exit
//                -selftest -attach     same, but ask the live service first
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
  NITEM = 12;
  NZONE = 4;                    // 4 zones; the fifth block is the finished-goods aisle
  NBUD = 28;
  BUD0 = 30; BUDSTEP = 10;
  STOPMIN = 4;                  // 4 minutes dwell per stop
  ZONEMIN = 8;                  // 8 minutes extra per zone change

type
  TItemRec = record
    Tag, Name: string;
    Kind: Integer;              // 0 equipment, 1 quality, 2 safety
    Risk, Min, Zone, Hr10: Integer;
    X, Y: Integer;
  end;

  TLayaShiftForm = class(TForm)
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
    btnS0: TButton;
    btnS1: TButton;
    btnS2: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure CanvasMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnS0Click(Sender: TObject);
    procedure btnS1Click(Sender: TObject);
    procedure btnS2Click(Sender: TObject);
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
    FSelfTest, FSelfDone, FCaptured, FScreenSaved, FWantService: Boolean;
    FStartTick: Cardinal;
    FBaseName: string;
    FChart: TBitmap;

    FItems: array[0..NITEM - 1] of TItemRec;
    FSel: array[0..NITEM - 1] of Boolean;
    FOrder: array[0..NITEM - 1] of Integer;
    FOrderN: Integer;

    FSort, FBudget: Integer;
    FCover: Double;
    FWork, FTravel, FSelN: Integer;
    FHighLeft: Integer;
    FCurDP, FCurRat, FCurFifo: array[0..NBUD - 1] of Double;

    FLayaPick: string;
    FTopProb: Double;

    procedure LayoutAll;
    procedure BuildItems;
    procedure ClearSel;
    procedure AutoSelect(const Mode: Integer);
    procedure BuildOrder;
    procedure Evaluate;
    procedure BuildCurves;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    function  LocalKey: string;
    function  VerdictText: string;
    function  ModeName(const M: Integer): string;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure ServiceProbe;
    function  BuildAdviceState: string;
  end;

var
  LayaShiftForm: TLayaShiftForm;

implementation

{$R *.lfm}

const
  KIND_COL: array[0..2] of TColor = ($00B07020, $00308040, $003030C0);
  KIND_NAME: array[0..2] of string = ('设备', '质量', '安全');

  ZNAME: array[0..NZONE] of string = ('来料与包装线', '注塑与喷涂', 'SMT 与装配', '动力与危化', '成品库巷');
  ZX: array[0..NZONE] of Integer = (30, 240, 420, 30, 310);
  ZY: array[0..NZONE] of Integer = (58, 58, 58, 170, 170);
  ZW: array[0..NZONE] of Integer = (200, 170, 180, 270, 290);
  ZH: array[0..NZONE] of Integer = (100, 100, 100, 88, 88);

  ITAG: array[0..NITEM - 1] of string =
    ('注塑机', '封箱', '原料仓', '混料机', '扭矩枪', '叉车',
     '空压站', '喷涂', '喷码', '冷水机', 'SMT', '危化柜');
  INAME: array[0..NITEM - 1] of string =
    ('3 号注塑机液压油温偏高', '二线封箱胶带张力漂移', '原料仓 A 区消防通道堆垛',
     '混料机 2# 称重传感器迟滞', '装配 6 工位扭矩枪校验过期', '成品库叉车电池鼓包',
     '空压站干燥机露点超限', '喷涂线 VOCs 报警待复现', '包装线喷码偏移',
     '冷水机组冷却塔补水阀渗漏', 'SMT 上料料盘混批', '危化柜双人双锁记录缺签');
  IKIND: array[0..NITEM - 1] of Integer = (0, 1, 2, 0, 1, 2, 0, 2, 1, 0, 1, 2);
  IRISK: array[0..NITEM - 1] of Integer = (85, 48, 96, 72, 66, 90, 55, 92, 40, 50, 76, 74);
  IMIN: array[0..NITEM - 1] of Integer = (34, 9, 7, 22, 12, 8, 14, 26, 8, 10, 13, 6);
  IZN: array[0..NITEM - 1] of Integer = (1, 0, 0, 1, 2, 4, 3, 1, 0, 3, 2, 3);
  IHR: array[0..NITEM - 1] of Integer = (15, 30, 5, 20, 40, 10, 50, 60, 70, 25, 8, 55);
  IPX: array[0..NITEM - 1] of Integer = (275, 70, 160, 370, 465, 430, 75, 330, 120, 165, 545, 245);
  IPY: array[0..NITEM - 1] of Integer = (105, 110, 95, 90, 110, 215, 215, 135, 138, 215, 92, 200);

function ClampD(const v, lo, hi: Double): Double;
begin
  Result := v;
  if Result < lo then Result := lo;
  if Result > hi then Result := hi;
end;

var
  GTotalRisk: Integer = 0;      // sum of all risk scores, cached once

function TotalRisk: Integer;
begin
  Result := GTotalRisk;
end;

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col;
  c.Pen.Width := w;
  c.Brush.Style := bsClear;
  c.Rectangle(r.Left, r.Top, r.Right, r.Bottom);
  c.Pen.Width := 1;
end;

{ -------------------------------------------------------------------- data --- }

procedure TLayaShiftForm.BuildItems;
var
  i: Integer;
begin
  GTotalRisk := 0;
  for i := 0 to NITEM - 1 do
    begin
      FItems[i].Tag := ITAG[i];
      FItems[i].Name := INAME[i];
      FItems[i].Kind := IKIND[i];
      FItems[i].Risk := IRISK[i];
      FItems[i].Min := IMIN[i];
      FItems[i].Zone := IZN[i];
      FItems[i].Hr10 := IHR[i];
      FItems[i].X := IPX[i];
      FItems[i].Y := IPY[i];
      FSel[i] := False;
      GTotalRisk := GTotalRisk + IRISK[i];
    end;
end;

procedure TLayaShiftForm.ClearSel;
var
  i: Integer;
begin
  for i := 0 to NITEM - 1 do FSel[i] := False;
  FOrderN := 0;
end;

procedure TLayaShiftForm.BuildOrder;
// Order the selected items by the active method to build the walk route.
var
  i, j, t: Integer;
  key: array[0..NITEM - 1] of Double;
begin
  FOrderN := 0;
  for i := 0 to NITEM - 1 do
    if FSel[i] then
      begin
        FOrder[FOrderN] := i;
        Inc(FOrderN);
      end;
  for i := 0 to FOrderN - 2 do
    for j := i + 1 to FOrderN - 1 do
      begin
        case FSort of
          0:
            begin
              if FItems[FOrder[j]].Risk > FItems[FOrder[i]].Risk then
                begin t := FOrder[i]; FOrder[i] := FOrder[j]; FOrder[j] := t; end;
            end;
          1:
            begin
              key[i] := FItems[FOrder[i]].Risk / (FItems[FOrder[i]].Min + STOPMIN);
              key[j] := FItems[FOrder[j]].Risk / (FItems[FOrder[j]].Min + STOPMIN);
              if key[j] > key[i] then
                begin t := FOrder[i]; FOrder[i] := FOrder[j]; FOrder[j] := t; end;
            end;
        else
          begin
            if FItems[FOrder[j]].Hr10 < FItems[FOrder[i]].Hr10 then
              begin t := FOrder[i]; FOrder[i] := FOrder[j]; FOrder[j] := t; end;
          end;
        end;
      end;
end;

procedure TLayaShiftForm.AutoSelect(const Mode: Integer);
// Greedy: sort the whole list by the method, then take whatever still fits.
var
  i, j, k, t, prevZone, cost, used: Integer;
  ord: array[0..NITEM - 1] of Integer;
  key: array[0..NITEM - 1] of Double;
begin
  FSort := Mode;
  ClearSel;
  for i := 0 to NITEM - 1 do ord[i] := i;
  for i := 0 to NITEM - 2 do
    for j := i + 1 to NITEM - 1 do
      begin
        case Mode of
          0:
            begin
              if FItems[ord[j]].Risk > FItems[ord[i]].Risk then
                begin t := ord[i]; ord[i] := ord[j]; ord[j] := t; end;
            end;
          1:
            begin
              key[i] := FItems[ord[i]].Risk / (FItems[ord[i]].Min + STOPMIN);
              key[j] := FItems[ord[j]].Risk / (FItems[ord[j]].Min + STOPMIN);
              if key[j] > key[i] then
                begin t := ord[i]; ord[i] := ord[j]; ord[j] := t; end;
            end;
        else
          begin
            if FItems[ord[j]].Hr10 < FItems[ord[i]].Hr10 then
              begin t := ord[i]; ord[i] := ord[j]; ord[j] := t; end;
          end;
        end;
      end;

  used := 0; prevZone := -1;
  for k := 0 to NITEM - 1 do
    begin
      i := ord[k];
      cost := FItems[i].Min + STOPMIN;
      if (prevZone >= 0) and (FItems[i].Zone <> prevZone) then Inc(cost, ZONEMIN);
      if used + cost <= FBudget then
        begin
          FSel[i] := True;
          used := used + cost;
          prevZone := FItems[i].Zone;
        end;
    end;
  BuildOrder;
  // Recomputed in route order: zone changes follow the walk, not the sort.
  used := 0; prevZone := -1;
  for k := 0 to FOrderN - 1 do
    begin
      i := FOrder[k];
      Inc(used, FItems[i].Min + STOPMIN);
      if (prevZone >= 0) and (FItems[i].Zone <> prevZone) then Inc(used, ZONEMIN);
      prevZone := FItems[i].Zone;
    end;
end;

procedure TLayaShiftForm.Evaluate;
var
  i, k, prevZone: Integer;
begin
  FSelN := 0; FWork := 0; FTravel := 0; FHighLeft := 0;
  for i := 0 to NITEM - 1 do
    if FSel[i] then
      begin
        Inc(FSelN);
        Inc(FWork, FItems[i].Min);
      end
    else if FItems[i].Risk >= 80 then
      Inc(FHighLeft);

  prevZone := -1;
  for k := 0 to FOrderN - 1 do
    begin
      i := FOrder[k];
      Inc(FTravel, STOPMIN);
      if (prevZone >= 0) and (FItems[i].Zone <> prevZone) then Inc(FTravel, ZONEMIN);
      prevZone := FItems[i].Zone;
    end;

  FCover := 0;
  for i := 0 to NITEM - 1 do
    if FSel[i] then FCover := FCover + FItems[i].Risk;
  FCover := FCover / TotalRisk * 100;
end;

procedure TLayaShiftForm.BuildCurves;
// Coverage of all three methods for budgets 30..300 minutes. The exact DP only
// charges work time (travel is reported separately); both greedy curves include
// the walk, which is why they sit below the DP.
var
  b, i, c, w, v, best: Integer;
  cap: Integer;
  dp: array[0..300] of Integer;
  ord: array[0..NITEM - 1] of Integer;
  key: array[0..NITEM - 1] of Double;
  j, t, used, prevZone, cost, gain: Integer;
begin
  for b := 0 to NBUD - 1 do
    begin
      cap := BUD0 + b * BUDSTEP;

      // ---- exact 0/1 knapsack on work time ----
      for c := 0 to 300 do dp[c] := 0;
      for i := 0 to NITEM - 1 do
        for c := cap downto IMIN[i] do
          begin
            v := dp[c - IMIN[i]] + IRISK[i];
            if v > dp[c] then dp[c] := v;
          end;
      best := 0;
      for c := 0 to cap do if dp[c] > best then best := dp[c];
      FCurDP[b] := best / TotalRisk * 100;

      // ---- ratio greedy (travel included) ----
      used := 0; prevZone := -1; gain := 0;
      for i := 0 to NITEM - 1 do ord[i] := i;
      for i := 0 to NITEM - 2 do
        for j := i + 1 to NITEM - 1 do
          begin
            key[i] := IRISK[ord[i]] / (IMIN[ord[i]] + STOPMIN);
            key[j] := IRISK[ord[j]] / (IMIN[ord[j]] + STOPMIN);
            if key[j] > key[i] then
              begin t := ord[i]; ord[i] := ord[j]; ord[j] := t; end;
          end;
      for i := 0 to NITEM - 1 do
        begin
          w := ord[i];
          cost := IMIN[w] + STOPMIN;
          if (prevZone >= 0) and (IZN[w] <> prevZone) then Inc(cost, ZONEMIN);
          if used + cost <= cap then
            begin
              Inc(used, cost);
              Inc(gain, IRISK[w]);
              prevZone := IZN[w];
            end;
        end;
      FCurRat[b] := gain / TotalRisk * 100;

      // ---- oldest first (travel included) ----
      used := 0; prevZone := -1; gain := 0;
      for i := 0 to NITEM - 1 do ord[i] := i;
      for i := 0 to NITEM - 2 do
        for j := i + 1 to NITEM - 1 do
          if IHR[ord[j]] < IHR[ord[i]] then
            begin t := ord[i]; ord[i] := ord[j]; ord[j] := t; end;
      for i := 0 to NITEM - 1 do
        begin
          w := ord[i];
          cost := IMIN[w] + STOPMIN;
          if (prevZone >= 0) and (IZN[w] <> prevZone) then Inc(cost, ZONEMIN);
          if used + cost <= cap then
            begin
              Inc(used, cost);
              Inc(gain, IRISK[w]);
              prevZone := IZN[w];
            end;
        end;
      FCurFifo[b] := gain / TotalRisk * 100;
    end;
end;

function TLayaShiftForm.ModeName(const M: Integer): string;
begin
  case M of
    0: Result := '风险优先';
    1: Result := '比值优先';
  else
    Result := '先来先办';
  end;
end;

function TLayaShiftForm.LocalKey: string;
var
  m, best: Integer;
  cov, covBase, covUp: Double;
  keep: Integer;
begin
  keep := FBudget;
  best := 0; cov := -1;
  for m := 0 to 2 do
    begin
      AutoSelect(m);
      Evaluate;
      if FCover > cov then
        begin
          cov := FCover;
          best := m;
        end;
    end;
  covBase := cov;

  // Would 30 more minutes move the needle? That is the "extend" question.
  FBudget := keep + 30;
  AutoSelect(best);
  Evaluate;
  covUp := FCover;
  FBudget := keep;

  AutoSelect(FSort);
  Evaluate;

  if (covBase < 60) and (covUp - covBase >= 8) then
    Result := 'extend'
  else
    case best of
      0: Result := 'risk_first';
      1: Result := 'ratio';
    else
      Result := 'fifo';
    end;
end;

function TLayaShiftForm.VerdictText: string;
begin
  Result := Format('%s 覆盖 %.0f%%、耗时 %d/%d 分、走动 %d 分、未覆盖高危 %d 条',
    [ModeName(FSort), FCover, FWork + FTravel, FBudget, FTravel, FHighLeft]);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaShiftForm.Render;
var
  cv: TCanvas;
  i, k, x, y, r, bx, by, bw, bxp, px, py, zz, sc: Integer;
  txt: string;
  v, span: Double;
  rr: TRect;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.Brush.Style := bsSolid;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := TColor($002B2B2B);

  cv.Font.Size := 13;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 4, Format('交接 —— %d 分钟怎么把风险交干净', [FBudget]));
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(16, 28, Format('12 条遗留 / 预算 %d 分 / 已选 %d 条；实心圆=已交接，点卡片可加or撤；拖下面的曲线改预算',
    [FBudget, FSelN]));

  // ---------------- shop-floor plan ----------------
  for zz := 0 to 4 do
    begin
      rr := Rect(ZX[zz], ZY[zz], ZX[zz] + ZW[zz], ZY[zz] + ZH[zz]);
      cv.Brush.Color := TColor($00F7F8FA);
      cv.Pen.Color := TColor($00E0E3E8);
      cv.Rectangle(rr.Left, rr.Top, rr.Right, rr.Bottom);
      cv.Font.Color := TColor($00989898);
      cv.Font.Size := 8;
      cv.TextOut(ZX[zz] + 5, ZY[zz] + 3, ZNAME[zz]);
    end;

  // walk route
  cv.Brush.Style := bsClear;
  cv.Pen.Color := TColor($0090B0D0);
  cv.Pen.Width := 2;
  for k := 0 to FOrderN - 2 do
    begin
      i := FOrder[k];
      px := FItems[i].X; py := FItems[i].Y;
      i := FOrder[k + 1];
      cv.MoveTo(px, py);
      cv.LineTo(FItems[i].X, FItems[i].Y);
    end;
  cv.Pen.Width := 1;

  // issue cards
  for i := 0 to NITEM - 1 do
    begin
      x := FItems[i].X; y := FItems[i].Y;
      r := 6 + FItems[i].Risk div 18;
      if FSel[i] then
        begin
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := KIND_COL[FItems[i].Kind];
          cv.Pen.Color := TColor($002B2B2B);
          cv.Pen.Width := 2;
          cv.Ellipse(x - r, y - r, x + r, y + r);
          cv.Pen.Width := 1;
          cv.Brush.Style := bsClear;
          cv.Font.Color := TColor($002B2B2B);
        end
      else
        begin
          cv.Brush.Style := bsClear;
          cv.Pen.Color := KIND_COL[FItems[i].Kind];
          cv.Pen.Width := 2;
          cv.Ellipse(x - r, y - r, x + r, y + r);
          cv.Pen.Width := 1;
          cv.Font.Color := TColor($00909090);
        end;
      cv.Font.Size := 9;
      txt := Format('%s %d', [FItems[i].Tag, FItems[i].Risk]);
      cv.TextOut(x - cv.TextWidth(txt) div 2, y + r + 1, txt);
      if FSel[i] then
        begin
          cv.Font.Color := TColor($00804000);
          cv.Font.Size := 8;
          for k := 0 to FOrderN - 1 do
            if FOrder[k] = i then
              cv.TextOut(x - 3, y - r - 14, IntToStr(k + 1));
        end;
    end;

  // legend
  cv.Font.Size := 9;
  for i := 0 to 2 do
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := KIND_COL[i];
      cv.Pen.Color := KIND_COL[i];
      cv.Rectangle(32 + i * 92, 268, 42 + i * 92, 276);
      cv.Brush.Style := bsClear;
      cv.Font.Color := TColor($00707070);
      cv.TextOut(46 + i * 92, 265, KIND_NAME[i]);
    end;
  cv.Font.Color := TColor($00707070);
  cv.TextOut(320, 265, Format('走动 %d 分（每点 4 分，跨区再 8 分）', [FTravel]));

  // ---------------- budget bar ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.TextOut(16, 288, '交接预算条 —— 绿=作业 蓝=走动，超出预算的部分染红');
  cv.Font.Size := 9;
  cv.Font.Style := [];

  bx := 96; by := 310; bw := 490;
  span := Max(1, Max(FBudget, FWork + FTravel));
  cv.Brush.Color := TColor($00FBFBFC);
  cv.Pen.Color := TColor($00C8C8C8);
  cv.Rectangle(bx, by, bx + bw, by + 26);

  x := bx;
  sc := Round(FBudget * bw / span);
  for k := 0 to FOrderN - 1 do
    begin
      i := FOrder[k];
      bxp := x;
      x := Max(bxp + 1, bx + Round(x - bx + FItems[i].Min * bw / span));
      if x > bxp then
        begin
          if bxp < bx + sc then cv.Brush.Color := TColor($00D8F0D0)
          else cv.Brush.Color := TColor($00C8C8F0);
          cv.Pen.Color := TColor($00FFFFFF);
          cv.Rectangle(bxp, by + 2, x, by + 17);
          cv.Font.Color := TColor($00606060);
          cv.Font.Size := 8;
          if x - bxp > 24 then cv.TextOut(bxp + 2, by + 3, FItems[i].Tag);
        end;
      bxp := x;
      v := STOPMIN;
      if (k < FOrderN - 1) and (FItems[FOrder[k + 1]].Zone <> FItems[i].Zone) then
        v := STOPMIN + ZONEMIN;
      x := Max(bxp + 1, bx + Round(x - bx + v * bw / span));
      if x > bxp then
        begin
          if bxp < bx + sc then cv.Brush.Color := TColor($00E0ECF8)
          else cv.Brush.Color := TColor($00D8D8F8);
          cv.Pen.Color := TColor($00FFFFFF);
          cv.Rectangle(bxp, by + 2, x, by + 17);
        end;
    end;

  // budget tick
  px := bx + sc;
  cv.Pen.Color := TColor($002020C0);
  cv.Pen.Width := 2;
  cv.MoveTo(px, by - 4);
  cv.LineTo(px, by + 30);
  cv.Pen.Width := 1;
  cv.Font.Color := TColor($002020C0);
  cv.Font.Size := 9;
  cv.TextOut(px - 14, by + 30, Format('%d 分', [FBudget]));
  cv.Font.Color := TColor($00606060);
  cv.TextOut(bx - 8, by + 30, '0');
  if FWork + FTravel > FBudget then
    begin
      cv.Font.Color := TColor($00803060);
      cv.TextOut(bx + bw - 60, by + 30, Format('超 %d 分', [FWork + FTravel - FBudget]));
    end
  else
    begin
      cv.Font.Color := TColor($00606060);
      cv.TextOut(bx + bw - 76, by + 30, Format('余 %d 分', [FBudget - FWork - FTravel]));
    end;

  // ---------------- budget -> risk coverage ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.TextOut(16, 366, '预算 → 风险覆盖率');
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00808080);
  cv.TextOut(150, 367, '（拖这条线改预算）');
  cv.Font.Color := TColor($00403020);
  cv.TextOut(300, 367, '深=精确背包解');
  cv.Font.Color := TColor($00B07030);
  cv.TextOut(404, 367, '蓝=比值贪心');
  cv.Font.Color := TColor($00A0A0A0);
  cv.TextOut(490, 367, '灰=先来先办');

  bx := 96; by := 404; bw := 490;
  cv.Pen.Color := TColor($00ECECEC);
  for i := 0 to 4 do
    begin
      y := by + 88 - Round(i / 4 * 88);
      cv.MoveTo(bx, y);
      cv.LineTo(bx + bw, y);
      cv.Font.Color := TColor($00A0A0A0);
      cv.Font.Size := 8;
      if i = 4 then cv.TextOut(58, y - 6, '100%')
      else cv.TextOut(66, y - 6, Format('%d', [20 + i * 20]));
    end;

  // three curves
  for zz := 0 to 2 do
    begin
      case zz of
        0: begin cv.Pen.Color := TColor($00403020); cv.Pen.Width := 2; end;
        1: begin cv.Pen.Color := TColor($00B07030); cv.Pen.Width := 2; end;
      else
        begin cv.Pen.Color := TColor($00B8B8B8); cv.Pen.Width := 1; end;
      end;
      for i := 0 to NBUD - 1 do
        begin
          x := bx + Round(i / (NBUD - 1) * bw);
          case zz of
            0: v := FCurDP[i];
            1: v := FCurRat[i];
          else
            v := FCurFifo[i];
          end;
          y := by + 88 - Round(ClampD(v, 0, 100) / 100 * 88);
          if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
        end;
      cv.Pen.Width := 1;
    end;

  // current budget marker + local point
  px := bx + Round((FBudget - BUD0) / (BUDSTEP * (NBUD - 1)) * bw);
  cv.Pen.Color := TColor($002020C0);
  cv.Pen.Width := 2;
  cv.MoveTo(px, by - 2);
  cv.LineTo(px, by + 88);
  cv.Pen.Width := 1;
  y := by + 88 - Round(ClampD(FCover, 0, 100) / 100 * 88);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($002020C0);
  cv.Pen.Color := TColor($002020C0);
  cv.Ellipse(px - 4, y - 4, px + 4, y + 4);
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($002020C0);
  cv.Font.Size := 9;
  cv.TextOut(Min(Max(px + 7, bx), bx + bw - 46), y - 15, Format('%.0f%%', [FCover]));

  cv.Font.Color := TColor($00808080);
  cv.Font.Size := 8;
  cv.TextOut(bx - 6, by + 92, '30 分');
  cv.TextOut(bx + bw - 26, by + 92, '300 分');
  cv.TextOut(bx + 100, by + 92, '横轴 = 班长能给的全部交接时间');

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaShiftForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f%%', [FCover]);
  lblV2.Caption := Format('%d / %d 分', [FWork + FTravel, FBudget]);
  lblV3.Caption := Format('%d 分', [FTravel]);
  lblV4.Caption := Format('%d 条', [FHighLeft]);
end;

{ --------------------------------------------------------------- interaction --- }

procedure TLayaShiftForm.CanvasMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, dx, dy: Integer;
begin
  if Button <> mbLeft then Exit;
  // chart area: change the budget
  if (Y >= 366) and (Y <= 492) and (X >= 92) and (X <= 590) then
    begin
      FBudget := BUD0 + Round((X - 96) / 490 * (NBUD - 1)) * BUDSTEP;
      if FBudget < BUD0 then FBudget := BUD0;
      if FBudget > BUD0 + BUDSTEP * (NBUD - 1) then FBudget := BUD0 + BUDSTEP * (NBUD - 1);
      AutoSelect(FSort);
      Evaluate;
      Render;
      UpdateKpi;
      LogLine(Format('budget    : %d 分 → %s 覆盖 %.0f%%、占用 %d 分、漏高危 %d 条',
        [FBudget, ModeName(FSort), FCover, FWork + FTravel, FHighLeft]));
      Exit;
    end;
  // plan area: toggle a card
  for i := 0 to NITEM - 1 do
    begin
      dx := X - FItems[i].X;
      dy := Y - FItems[i].Y;
      if dx * dx + dy * dy <= 240 then
        begin
          FSel[i] := not FSel[i];
          BuildOrder;
          Evaluate;
          Render;
          UpdateKpi;
          LogLine(Format('toggle    : %s %s → 已选 %d 条、覆盖 %.0f%%、占用 %d/%d 分',
            [FItems[i].Tag, BoolToStr(FSel[i], True), FSelN, FCover, FWork + FTravel, FBudget]));
          Exit;
        end;
    end;
end;

procedure TLayaShiftForm.btnS0Click(Sender: TObject);
begin
  AutoSelect(0); Evaluate; Render; UpdateKpi;
  LogLine('preset    : 风险优先 → ' + VerdictText);
  SaveStatsCsv;
end;

procedure TLayaShiftForm.btnS1Click(Sender: TObject);
begin
  AutoSelect(1); Evaluate; Render; UpdateKpi;
  LogLine('preset    : 比值优先 → ' + VerdictText);
  SaveStatsCsv;
end;

procedure TLayaShiftForm.btnS2Click(Sender: TObject);
begin
  AutoSelect(2); Evaluate; Render; UpdateKpi;
  LogLine('preset    : 先来先办 → ' + VerdictText);
  SaveStatsCsv;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaShiftForm.AttachService;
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

procedure TLayaShiftForm.AttachWork;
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

procedure TLayaShiftForm.AttachDone;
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
      lblService.Caption := '服务：连接失败（本机照算）';
      LogLine('attach fail');
    end;
end;

procedure TLayaShiftForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

function TLayaShiftForm.BuildAdviceState: string;
var
  keepSort: Integer;
  c0, c1, c2: Double;
begin
  // Evaluate all three methods into the prompt; restore the active one after.
  keepSort := FSort;
  AutoSelect(0); Evaluate; c0 := FCover;
  AutoSelect(1); Evaluate; c1 := FCover;
  AutoSelect(2); Evaluate; c2 := FCover;
  AutoSelect(keepSort); Evaluate;

  Result := Format(
    'A plant night shift left %d open items before handover, each with a risk score 0-100 ' +
    'and a measured work time in minutes. Handover budget is %d minutes. Each stop costs 4 minutes ' +
    'plus 8 more minutes per zone change. ' +
    'Method A risk-first covers %.0f percent of total risk. ' +
    'Method B ratio-first covers %.0f percent. ' +
    'Method C oldest-first covers %.0f percent. ' +
    'Question: which method should the handover form use, or should the budget be extended?',
    [NITEM, FBudget, c0, c1, c2]);
end;

procedure TLayaShiftForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + VerdictText;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state := BuildAdviceState;
  Render;
  UpdateKpi;

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'method',
    'Pick the handover method that covers the most risk inside the budget. If every method leaves high-risk items open, answer extend.');
  LayaChoiceOption(FQuestions.O['method'], 'risk_first', 'Use risk-first ordering');
  LayaChoiceOption(FQuestions.O['method'], 'ratio', 'Use ratio-first ordering');
  LayaChoiceOption(FQuestions.O['method'], 'fifo', 'Use oldest-first ordering');
  LayaChoiceOption(FQuestions.O['method'], 'extend', 'Extend the handover budget');

  LogLine('advice    : 本机 ' + LocalKey + '（' + VerdictText + '）');
  lblAdvice.Caption := '（laya 正在看三种挑法的覆盖率…）';
  TLayaBusy.Show(Self, '正在判交接口径…', '模型看清单，本机重算背包');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaShiftForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaShiftForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('method');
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
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '不一致 → 以覆盖率为准：' + VerdictText;
  SaveStatsCsv;
end;

// -selftest -attach only: attach and ask once, synchronously, so the two golden
// lines recorded with the model online can be reproduced.
procedure TLayaShiftForm.ServiceProbe;
var
  state: string;
begin
  try
    AttachService;
    FAttachPending := True;
    AttachWork;
    FAttachPending := False;
    if not FServiceReady then
      begin
        lblService.Caption := '服务：连接失败（本机照算）';
        LogLine('attach fail (probe)');
        Exit;
      end;
    lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
    LogLine('attach ok  : ' + FConfig.Endpoint);

    state := BuildAdviceState;
    FreeAndNil(FStates);
    FStates := TStringList.Create;
    FStates.Add(state);
    FreeAndNil(FState);
    FState := LayaStateField('ask', TPascalString(state));
    FreeAndNil(FQuestions);
    FQuestions := TZ_JsonObject.Create;
    LayaAddChoice(FQuestions, 'method',
      'Pick the handover method that covers the most risk inside the budget. If every method leaves high-risk items open, answer extend.');
    LayaChoiceOption(FQuestions.O['method'], 'risk_first', 'Use risk-first ordering');
    LayaChoiceOption(FQuestions.O['method'], 'ratio', 'Use ratio-first ordering');
    LayaChoiceOption(FQuestions.O['method'], 'fifo', 'Use oldest-first ordering');
    LayaChoiceOption(FQuestions.O['method'], 'extend', 'Extend the handover budget');
    AdviceWork;
    AdviceDone;
  except
    on E: Exception do LogLine('probe error: ' + E.ClassName + ': ' + E.Message);
  end;
end;

{ ------------------------------------------------------------------- files --- }

procedure TLayaShiftForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('sort|%d', [FSort]));
    sl.Add(Format('budget|%d', [FBudget]));
    sl.Add(Format('picked|%d', [FSelN]));
    sl.Add(Format('cover|%.1f', [FCover]));
    sl.Add(Format('work|%d', [FWork]));
    sl.Add(Format('travel|%d', [FTravel]));
    sl.Add(Format('high_left|%d', [FHighLeft]));
    for i := 0 to NITEM - 1 do
      sl.Add(Format('item%d|%d', [i, Ord(FSel[i])]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add(Format('laya_pick|%s', [FLayaPick]));
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaShiftForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaShiftForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaShiftForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        AutoSelect(0); Evaluate;
        LogLine(Format('selftest  : 风险优先 %d 条/覆盖 %.0f%%/占用 %d 分/走动 %d 分/漏高危 %d',
          [FSelN, FCover, FWork + FTravel, FTravel, FHighLeft]));
        AutoSelect(1); Evaluate;
        LogLine(Format('selftest  : 比值优先 %d 条/覆盖 %.0f%%/占用 %d 分/走动 %d 分/漏高危 %d',
          [FSelN, FCover, FWork + FTravel, FTravel, FHighLeft]));
        AutoSelect(2); Evaluate;
        LogLine(Format('selftest  : 先来先办 %d 条/覆盖 %.0f%%/占用 %d 分/走动 %d 分/漏高危 %d',
          [FSelN, FCover, FWork + FTravel, FTravel, FHighLeft]));
        AutoSelect(1); Evaluate;
        Render;
        UpdateKpi;
        if FWantService then
          begin
            ServiceProbe;
            Render;
            UpdateKpi;
          end;
        SaveStatsCsv;
        Update;
        Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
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

{ -------------------------------------------------------------------- form --- }

procedure TLayaShiftForm.FormCreate(Sender: TObject);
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
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FWantService := FindCmdLineSwitch('attach');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildItems;
  FBudget := 90;
  FSort := 1;
  AutoSelect(FSort);
  Evaluate;
  BuildCurves;
  LayoutAll;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FState := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start     : 预算 %d 分，本机 %s（', [FBudget, LocalKey]) + VerdictText + '）');

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaShiftForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaShiftForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

procedure TLayaShiftForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 148;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaShiftForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.

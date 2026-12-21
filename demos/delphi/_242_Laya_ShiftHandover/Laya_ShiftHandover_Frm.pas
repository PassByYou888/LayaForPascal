unit Laya_ShiftHandover_Frm;
// ============================================================================
//  _242_Laya_ShiftHandover - 交接班中控：90 分钟怎么把风险交干净
//
//  行业痛点：夜班攒下十来条"待处理"，交接只有半小时到一小时。老师傅凭手感
//  挑，风险大的未必挑中，拣了三条就超时；第二天白班才发现消防通道还堆着货。
//  交接单不是日志，它是"接班人要复测/点数"的任务包 —— 本质是带走动时间的
//  背包问题。
//
//  三种挑法：
//    0 风险优先   —— 谁分高先办（最像人情做法）
//    1 比值优先   —— 风险 / 耗时，单位分钟换来的风险最多
//    2 先来先办   —— 按发生时刻排队（最像交接本原样）
//
//  画面：车间平面 + 问题卡（颜色=类型，圈=已选）+ 交接路线（走动分钟）；
//  预算条（作业/走动分段，超预算染红）；预算 → 覆盖率曲线（DP 最优 vs 贪心
//  vs 先来先办），拖曲线改预算。
// ============================================================================

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types, System.Generics.Collections,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 560;
  NITEM = 12;
  NZONE = 4;                    // 4 个区（第 5 块是成品库，单独占位）
  NBUD = 28;
  BUD0 = 30; BUDSTEP = 10;
  STOPMIN = 4;                  // 每个点驻留 4 分钟
  ZONEMIN = 8;                  // 跨区多走 8 分钟

type
  TItemRec = record
    Tag, Name: string;
    Kind: Integer;              // 0 设备 1 质量 2 安全
    Risk, Min, Zone, Hr10: Integer;
    X, Y: Integer;
  end;

  TLayaShiftForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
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
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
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

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    btnS0, btnS1, btnS2, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule: TLabel;
    mmoLog: TMemo;

    procedure BuildUi;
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
    procedure CanvasMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnS0Click(Sender: TObject);
    procedure btnS1Click(Sender: TObject);
    procedure btnS2Click(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaShiftForm: TLayaShiftForm;

implementation

{$R *.dfm}

const
  KIND_COL: array[0..2] of TColor = ($00B07020, $00308040, $003030C0);
  KIND_NAME: array[0..2] of string = ('设备', '质量', '安全');

  ZNAME: array[0..4] of string = ('来料与包装线', '注塑与喷涂', 'SMT 与装配', '动力与危化', '成品库巷');
  ZX: array[0..4] of Integer = (30, 240, 420, 30, 310);
  ZY: array[0..4] of Integer = (58, 58, 58, 170, 170);
  ZW: array[0..4] of Integer = (200, 170, 180, 270, 290);
  ZH: array[0..4] of Integer = (100, 100, 100, 88, 88);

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

function TotalRisk: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to NITEM - 1 do Result := Result + IRISK[i];
end;

function FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer): TRect;
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.Brush.Style := bsClear;
  c.Rectangle(r.Left, r.Top, r.Right, r.Bottom);
  c.Pen.Width := 1;
  Result := r;
end;

{ ------------------------------------------------------------------ 数据 --- }

procedure TLayaShiftForm.BuildItems;
var
  i: Integer;
begin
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
// 按当前排序法把"已选"排成路线顺序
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
          0: begin if FItems[FOrder[j]].Risk > FItems[FOrder[i]].Risk then
               begin t := FOrder[i]; FOrder[i] := FOrder[j]; FOrder[j] := t; end; end;
          1: begin
               key[i] := FItems[FOrder[i]].Risk / (FItems[FOrder[i]].Min + STOPMIN);
               key[j] := FItems[FOrder[j]].Risk / (FItems[FOrder[j]].Min + STOPMIN);
               if key[j] > key[i] then
                 begin t := FOrder[i]; FOrder[i] := FOrder[j]; FOrder[j] := t; end;
             end;
        else
          begin if FItems[FOrder[j]].Hr10 < FItems[FOrder[i]].Hr10 then
            begin t := FOrder[i]; FOrder[i] := FOrder[j]; FOrder[j] := t; end; end;
        end;
      end;
end;

procedure TLayaShiftForm.AutoSelect(const Mode: Integer);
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
          0: begin if FItems[ord[j]].Risk > FItems[ord[i]].Risk then
               begin t := ord[i]; ord[i] := ord[j]; ord[j] := t; end; end;
          1: begin
               key[i] := FItems[ord[i]].Risk / (FItems[ord[i]].Min + STOPMIN);
               key[j] := FItems[ord[j]].Risk / (FItems[ord[j]].Min + STOPMIN);
               if key[j] > key[i] then
                 begin t := ord[i]; ord[i] := ord[j]; ord[j] := t; end;
             end;
        else
          begin if FItems[ord[j]].Hr10 < FItems[ord[i]].Hr10 then
            begin t := ord[i]; ord[i] := ord[j]; ord[j] := t; end; end;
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
  // 按路线顺序重算（跨区时间以路线顺序为准）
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
// 三种挑法在 30..300 分钟预算下的覆盖率；DP 只算作业时间（走动单列）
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

      // ---- 精确背包（作业时间） ----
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

      // ---- 比值贪心（含走动） ----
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

      // ---- 先来先办（含走动） ----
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

{ ------------------------------------------------------------------ 绘制 --- }

procedure TLayaShiftForm.Render;
var
  cv: TCanvas;
  i, k, x, y, r, bx, by, bw, bxp, px, py, zz, sc: Integer;
  txt: string;
  v, span: Double;
  rr: TRect;
begin
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.Brush.Style := bsSolid;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := $002B2B2B;

  cv.Font.Size := 13; cv.Font.Style := [fsBold];
  cv.TextOut(16, 4, Format('交接 —— %d 分钟怎么把风险交干净', [FBudget]));
  cv.Font.Size := 9; cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(16, 28, Format('12 条遗留 / 预算 %d 分 / 已选 %d 条；实心圆=已交接，点卡片可加or撤；拖下面的曲线改预算',
    [FBudget, FSelN]));

  // ---------------- 车间平面 ----------------
  for zz := 0 to 4 do
    begin
      rr := Rect(ZX[zz], ZY[zz], ZX[zz] + ZW[zz], ZY[zz] + ZH[zz]);
      cv.Brush.Color := $00F7F8FA;
      cv.Pen.Color := $00E0E3E8;
      cv.Rectangle(rr.Left, rr.Top, rr.Right, rr.Bottom);
      cv.Font.Color := $00989898; cv.Font.Size := 8;
      cv.TextOut(ZX[zz] + 5, ZY[zz] + 3, ZNAME[zz]);
    end;

  // 交接路线
  cv.Brush.Style := bsClear;
  cv.Pen.Color := $0090B0D0; cv.Pen.Width := 2;
  for k := 0 to FOrderN - 2 do
    begin
      i := FOrder[k];
      px := FItems[i].X; py := FItems[i].Y;
      i := FOrder[k + 1];
      cv.MoveTo(px, py); cv.LineTo(FItems[i].X, FItems[i].Y);
    end;
  cv.Pen.Width := 1;

  // 问题卡
  for i := 0 to NITEM - 1 do
    begin
      x := FItems[i].X; y := FItems[i].Y;
      r := 6 + FItems[i].Risk div 18;
      if FSel[i] then
        begin
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := KIND_COL[FItems[i].Kind];
          cv.Pen.Color := $002B2B2B; cv.Pen.Width := 2;
          cv.Ellipse(x - r, y - r, x + r, y + r);
          cv.Pen.Width := 1;
          cv.Brush.Style := bsClear;
          cv.Font.Color := $002B2B2B;
        end
      else
        begin
          cv.Brush.Style := bsClear;
          cv.Pen.Color := KIND_COL[FItems[i].Kind]; cv.Pen.Width := 2;
          cv.Ellipse(x - r, y - r, x + r, y + r);
          cv.Pen.Width := 1;
          cv.Font.Color := $00909090;
        end;
      cv.Font.Size := 9;
      txt := Format('%s %d', [FItems[i].Tag, FItems[i].Risk]);
      cv.TextOut(x - cv.TextWidth(txt) div 2, y + r + 1, txt);
      if FSel[i] then
        begin
          cv.Font.Color := $00804000; cv.Font.Size := 8;
          for k := 0 to FOrderN - 1 do
            if FOrder[k] = i then
              cv.TextOut(x - 3, y - r - 14, IntToStr(k + 1));
        end;
    end;

  // 图例
  cv.Font.Size := 9;
  for i := 0 to 2 do
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := KIND_COL[i];
      cv.Pen.Color := KIND_COL[i];
      cv.Rectangle(32 + i * 92, 268, 42 + i * 92, 276);
      cv.Brush.Style := bsClear;
      cv.Font.Color := $00707070;
      cv.TextOut(46 + i * 92, 265, KIND_NAME[i]);
    end;
  cv.Font.Color := $00707070;
  cv.TextOut(320, 265, Format('走动 %d 分（每点 4 分，跨区再 8 分）', [FTravel]));

  // ---------------- 预算条 ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 288, '交接预算条 —— 绿=作业 蓝=走动，超出预算的部分染红');
  cv.Font.Size := 9; cv.Font.Style := [];

  bx := 96; by := 310; bw := 490;
  span := Max(1, Max(FBudget, FWork + FTravel));
  cv.Brush.Color := $00FBFBFC; cv.Pen.Color := $00C8C8C8;
  cv.Rectangle(bx, by, bx + bw, by + 26);

  x := bx;
  sc := Round(FBudget * bw / span);
  for k := 0 to FOrderN - 1 do
    begin
      i := FOrder[k];
      bxp := x;
      x := max(bxp + 1, bx + Round((x - bx + FItems[i].Min * bw / span)));
      if x > bxp then
        begin
          if bxp < bx + sc then cv.Brush.Color := $00D8F0D0
          else cv.Brush.Color := $00C8C8F0;
          cv.Pen.Color := $00FFFFFF;
          cv.Rectangle(bxp, by + 2, x, by + 17);
          cv.Font.Color := $00606060; cv.Font.Size := 8;
          if x - bxp > 24 then cv.TextOut(bxp + 2, by + 3, FItems[i].Tag);
        end;
      bxp := x;
      v := STOPMIN;
      if (k < FOrderN - 1) and (FItems[FOrder[k + 1]].Zone <> FItems[i].Zone) then
        v := STOPMIN + ZONEMIN;
      x := max(bxp + 1, bx + Round((x - bx + v * bw / span)));
      if x > bxp then
        begin
          if bxp < bx + sc then cv.Brush.Color := $00E0ECF8
          else cv.Brush.Color := $00D8D8F8;
          cv.Pen.Color := $00FFFFFF;
          cv.Rectangle(bxp, by + 2, x, by + 17);
        end;
    end;

  // 预算刻度
  px := bx + sc;
  cv.Pen.Color := $002020C0; cv.Pen.Width := 2;
  cv.MoveTo(px, by - 4); cv.LineTo(px, by + 30);
  cv.Pen.Width := 1;
  cv.Font.Color := $002020C0; cv.Font.Size := 9;
  cv.TextOut(px - 14, by + 30, Format('%d 分', [FBudget]));
  cv.Font.Color := $00606060;
  cv.TextOut(bx - 8, by + 30, '0');
  if FWork + FTravel > FBudget then
    begin
      cv.Font.Color := $00803060;
      cv.TextOut(bx + bw - 60, by + 30, Format('超 %d 分', [FWork + FTravel - FBudget]));
    end
  else
    begin
      cv.Font.Color := $00606060;
      cv.TextOut(bx + bw - 76, by + 30, Format('余 %d 分', [FBudget - FWork - FTravel]));
    end;

  // ---------------- 预算 → 覆盖率 ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 366, '预算 → 风险覆盖率');
  cv.Font.Size := 9; cv.Font.Style := [];
  cv.Font.Color := $00808080;
  cv.TextOut(150, 367, '（拖这条线改预算）');
  cv.Font.Color := $00403020;
  cv.TextOut(300, 367, '深=精确背包解');
  cv.Font.Color := $00B07030;
  cv.TextOut(404, 367, '蓝=比值贪心');
  cv.Font.Color := $00A0A0A0;
  cv.TextOut(490, 367, '灰=先来先办');

  bx := 96; by := 404; bw := 490;
  cv.Pen.Color := $00ECECEC;
  for i := 0 to 4 do
    begin
      y := by + 88 - Round(i / 4 * 88);
      cv.MoveTo(bx, y); cv.LineTo(bx + bw, y);
      cv.Font.Color := $00A0A0A0; cv.Font.Size := 8;
      if i = 4 then cv.TextOut(58, y - 6, '100%')
      else cv.TextOut(66, y - 6, Format('%d', [20 + i * 20]));
    end;

  // 三条曲线
  for zz := 0 to 2 do
    begin
      case zz of
        0: begin cv.Pen.Color := $00403020; cv.Pen.Width := 2; end;
        1: begin cv.Pen.Color := $00B07030; cv.Pen.Width := 2; end;
      else
        begin cv.Pen.Color := $00B8B8B8; cv.Pen.Width := 1; end;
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
          y := by + 88 - Round(Max(0, Min(100, v)) / 100 * 88);
          if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
        end;
      cv.Pen.Width := 1;
    end;

  // 当前预算竖线 + 本机点
  px := bx + Round((FBudget - BUD0) / (BUDSTEP * (NBUD - 1)) * bw);
  cv.Pen.Color := $002020C0; cv.Pen.Width := 2;
  cv.MoveTo(px, by - 2); cv.LineTo(px, by + 88);
  cv.Pen.Width := 1;
  y := by + 88 - Round(Max(0, Min(100, FCover)) / 100 * 88);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $002020C0;
  cv.Pen.Color := $002020C0;
  cv.Ellipse(px - 4, y - 4, px + 4, y + 4);
  cv.Brush.Style := bsClear;
  cv.Font.Color := $002020C0; cv.Font.Size := 9;
  cv.TextOut(Min(Max(px + 7, bx), bx + bw - 46), y - 15, Format('%.0f%%', [FCover]));

  cv.Font.Color := $00808080; cv.Font.Size := 8;
  cv.TextOut(bx - 6, by + 92, '30 分');
  cv.TextOut(bx + bw - 26, by + 92, '300 分');
  cv.TextOut(bx + 100, by + 92, '横轴 = 班长能给的全部交接时间');

  imgBoard.Picture.Bitmap.Width := PW;
  imgBoard.Picture.Bitmap.Height := PH;
  imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
end;

procedure TLayaShiftForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f%%', [FCover]);
  lblV2.Caption := Format('%d / %d 分', [FWork + FTravel, FBudget]);
  lblV3.Caption := Format('%d 分', [FTravel]);
  lblV4.Caption := Format('%d 条', [FHighLeft]);
end;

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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaShiftForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ ------------------------------------------------------------------ 界面 --- }

procedure TLayaShiftForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 96;
      BevelOuter := bvNone; Color := $00F1F3F6; ParentBackground := False;
    end;
  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 6;
      Caption := '交接 · 班次中控';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 18; Top := 36; Width := 1010; AutoSize := False;
      Caption := '用途：夜班攒下 12 条待处理，交接只有几十分钟。挑错了，第二天白班才发现消防通道还堆着货。' +
        '这台把"挑哪几条现场复测"算成带走动时间的背包问题：同一份清单，三种挑法，覆盖率差多少一眼看穿。';
      Font.Size := 9; Font.Color := $00505050;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 18; Top := 62; Width := 1010; AutoSize := False;
      Caption := '操作：①【风险优先】【比值优先】【先来先办】切换挑法 → ② 点平面上的问题卡手工加/撤 → ' +
        '③ 拖"预算 → 覆盖率"曲线改交接时长 → ④ 连服务后【让 laya 判】';
      Font.Size := 9; Font.Color := $00707070;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 18; Top := 78; Width := 1010; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 8; Font.Color := $00808080;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 100; Width := 724; Height := 610;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 6; Top := 2;
      Caption := '车间平面 / 交接路线 / 预算条 / 覆盖率曲线';
      Font.Size := 9; Font.Color := $00808080;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      OnMouseDown := CanvasMouseDown;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 100; Width := 312; Height := 614;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '风险覆盖'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 150; Top := 8; Caption := '占用 / 预算'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 150; Top := 26; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '走动耗时'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 150; Top := 74; Caption := '漏掉的高危'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 150; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnS0 := TButton.Create(Self);
  with btnS0 do begin Parent := pnlRight; Left := 16; Top := 128; Width := 88; Height := 28; Caption := '风险优先'; OnClick := btnS0Click; Font.Size := 9; end;
  btnS1 := TButton.Create(Self);
  with btnS1 do begin Parent := pnlRight; Left := 110; Top := 128; Width := 88; Height := 28; Caption := '比值优先'; OnClick := btnS1Click; Font.Size := 9; end;
  btnS2 := TButton.Create(Self);
  with btnS2 do begin Parent := pnlRight; Left := 204; Top := 128; Width := 92; Height := 28; Caption := '先来先办'; OnClick := btnS2Click; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 164; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 164; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 202; Width := 284; Height := 92; AutoSize := False;
      WordWrap := True; Caption := '（laya 只判"用哪种挑法 / 要不要延长交接"；覆盖率由本机重算）';
      Font.Size := 9; Font.Color := $00808080;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 300; Width := 284; Height := 308; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := $00808080;
      Caption := '口径：' + sLineBreak +
        '12 条遗留各自带风险分（0–100）与现场作业时长；每个点驻留 4 分钟，' +
        '跨一个区多走 8 分钟。交接预算 = 班长能给的全部时间。' + sLineBreak + sLineBreak +
        '目标：预算内把风险分覆盖得最多 —— 带走动的时间背包。' + sLineBreak + sLineBreak +
        '三种挑法：' + sLineBreak +
        '· 风险优先：谁分高先办，最容易一头撞死在最耗时那条上。' + sLineBreak +
        '· 比值优先：按 风险 /（作业+驻留）排序，单位分钟换来的风险最多。' + sLineBreak +
        '· 先来先办：按发生时刻排队，最像交接本原样，常把高分低耗的漏在后头。' + sLineBreak + sLineBreak +
        '曲线里深色是精确背包解（只算作业时间，走动单列），蓝线是比值贪心，' +
        '灰线是先来先办。两条线之间的差距，就是"凭手感挑"白丢的风险。';
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 148;
      BevelOuter := bvNone; Color := $00FAFAFA; ParentBackground := False;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Align := alClient; BorderStyle := bsNone;
      Font.Name := 'Consolas'; Font.Size := 9; Color := $00FAFAFA; ReadOnly := True;
      ScrollBars := ssVertical;
    end;
end;

procedure TLayaShiftForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 100 - 148;
  pnlRight.Left := ClientWidth - 324;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaShiftForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

{ ------------------------------------------------------------------ 交互 --- }

procedure TLayaShiftForm.CanvasMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, dx, dy: Integer;
begin
  if Button <> mbLeft then Exit;
  // 曲线区：改预算
  if (Y >= 366) and (Y <= 492) and (X >= 92) and (X <= 590) then
    begin
      FBudget := BUD0 + Round((X - 96) / 490 * (NBUD - 1)) * BUDSTEP;
      if FBudget < BUD0 then FBudget := BUD0;
      if FBudget > BUD0 + BUDSTEP * (NBUD - 1) then FBudget := BUD0 + BUDSTEP * (NBUD - 1);
      AutoSelect(FSort);
      Evaluate;
      Render; UpdateKpi;
      LogLine(Format('budget    : %d 分 → %s 覆盖 %.0f%%、占用 %d 分、漏高危 %d 条',
        [FBudget, ModeName(FSort), FCover, FWork + FTravel, FHighLeft]));
      Exit;
    end;
  // 平面区：点卡片加/撤
  for i := 0 to NITEM - 1 do
    begin
      dx := X - FItems[i].X;
      dy := Y - FItems[i].Y;
      if dx * dx + dy * dy <= 240 then
        begin
          FSel[i] := not FSel[i];
          BuildOrder;
          Evaluate;
          Render; UpdateKpi;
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
end;

procedure TLayaShiftForm.btnS1Click(Sender: TObject);
begin
  AutoSelect(1); Evaluate; Render; UpdateKpi;
  LogLine('preset    : 比值优先 → ' + VerdictText);
end;

procedure TLayaShiftForm.btnS2Click(Sender: TObject);
begin
  AutoSelect(2); Evaluate; Render; UpdateKpi;
  LogLine('preset    : 先来先办 → ' + VerdictText);
end;

{ ------------------------------------------------------------------ 服务 --- }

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
  FRunner.Start(AttachWork, AttachDone);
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

  // 重算三种挑法的覆盖率填进 state
  AutoSelect(0); Evaluate;
  state := Format(
    'A plant night shift left %d open items before handover, each with a risk score 0-100 ' +
    'and a measured work time in minutes. Handover budget is %d minutes. Each stop costs 4 minutes ' +
    'plus 8 more minutes per zone change. ' +
    'Method A risk-first picks %d items and covers %.0f percent of total risk. ' +
    'Question: which method should the handover form use, or should the budget be extended?',
    [NITEM, FBudget, FSelN, FCover]);

  AutoSelect(1); Evaluate;
  state := state + Format(' Method B ratio-first covers %.0f percent. ', [FCover]);
  AutoSelect(2); Evaluate;
  state := state + Format(' Method C oldest-first covers %.0f percent.', [FCover]);
  AutoSelect(FSort); Evaluate;
  Render; UpdateKpi;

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
  FRunner.Start(AdviceWork, AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '不一致 → 以覆盖率为准：' + VerdictText;
  SaveStatsCsv;
end;

{ ------------------------------------------------------------------ 启动 --- }

procedure TLayaShiftForm.TimerTick(Sender: TObject);
begin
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
        Render; UpdateKpi;
        SaveStatsCsv;
        Update; Application.ProcessMessages; Sleep(120); Update;
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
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

procedure TLayaShiftForm.FormCreate(Sender: TObject);
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '交接 · 班次中控（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildItems;
  FBudget := 90;
  FSort := 1;
  AutoSelect(FSort);
  Evaluate;
  BuildCurves;
  FLog.Write_('step       : data ok');

  BuildUi;
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start     : 预算 %d 分，本机 %s（' + VerdictText + '）', [FBudget, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaShiftForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    try
      if not (FSelfTest and FCaptured) then
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
    except
      on E: Exception do LogLine('screen error: ' + E.Message);
    end;
    if FLog <> nil then FLog.Write_('---- shut-down ----');
  finally
    if FTimer <> nil then FTimer.Enabled := False;
  end;
end;

procedure TLayaShiftForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
  FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

end.

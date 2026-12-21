unit TreeMap;
// ============================================================================
//  _296_Laya_TreeMap - 钱最多的那堆货，可能是最该清掉的
//
//  痛点：仓库 60 个 sku 压着四千八百万库存。ABC 分类按金额排名，A 类二十个
//  占七成资金，于是每个月的清理清单就是"金额前二十"。可"占钱多"和"该清掉"
//  根本不是一回事：金额第一的进口氧化铝粉压了 410 天、工程早改版了，是死货；
//  而金额只有 70 万的专用夹具压了 890 天，排在第 40 名开外，永远进不了清单。
//  反过来，有些周转 200 多天的进口件是六個月订货周期的战略备料，动了就停线。
//
//  视觉：树图（treemap）—— 矩形面积是库存金额，填充色是周转天数（绿→黄→
//  橙→红），红色粗边框是"180 天以上且未来十二个月无需求"的真呆滞。一块
//  面积大、颜色深、还带红框的方块，就是"又占钱又该清"的那个。
//
//  判据：识别出的呆滞金额 ≥ 1500 万 且 误伤（把该留的也划进去）≤ 100 万。
//  ① 金额前二十 → 覆盖 1430 万，漏掉两个小额死货；② 周转 > 180 天 → 覆盖
//  1580 万全中，但把 920 万战略备料一起划进去了；③ 树图三维同看 → 1580 万
//  全中、误伤 0。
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
  NPLAN = 3;
  NSKU = 60;
  NGRP = 5;

  TX0 = 16; TY0 = 42; TX1 = 624; TY1 = 424;
  HDRH = 13;          // 组标题条高

  COVER_CAP = 1500;   // 呆滞覆盖下限（万元）
  HURT_CAP  = 100;    // 误伤上限（万元）

  GRP_NAME: array[0..NGRP-1] of string = ('原料', '包材', '半成品', '成品', '备件');

type
  TLayaTreeMapForm = class(TForm)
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
    FWalk, FWalkT: Cardinal;
    FChart: TBitmap;

    FAmt: array[0..NSKU-1] of Double;
    FDays: array[0..NSKU-1] of Integer;
    FNoDemand: array[0..NSKU-1] of Boolean;
    FGrp: array[0..NSKU-1] of Integer;
    FShortName: array[0..NSKU-1] of string;
    FBox: array[0..NSKU-1] of TRect;
    FIdx: array[0..NSKU-1] of Integer;         // 按金额降序的全量索引
    FGrpIdx: array[0..NGRP-1, 0..23] of Integer;
    FGrpCnt: array[0..NGRP-1] of Integer;
    FTotal: Double;
    FDeadAmt: Double;                           // 真呆滞合计
    FFlag: array[0..NPLAN-1] of array[0..NSKU-1] of Boolean;
    FCover, FHurt, FMarked: array[0..NPLAN-1] of Double;
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnPlan, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure BuildModel;
    procedure SortAll;
    procedure PlaceG(g, lo, hi, x0, y0, x1, y1: Integer);
    procedure LayoutBoxes;
    function DayColor(d: Integer; dead: Boolean): TColor;
    procedure JudgPlans;
    procedure ApplyPlan(m: Integer);
    procedure Render;
    procedure DrawTree(const cv: TCanvas);
    procedure DrawLegend(const cv: TCanvas);
    procedure DrawFooter(const cv: TCanvas);
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure TimerTick(Sender: TObject);
    procedure LogLine(const S: string);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
  end;

var
  LayaTreeMapForm: TLayaTreeMapForm;

{$R *.dfm}

implementation

function LNext(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFF) / 65535;
end;

function PlanName(m: Integer): string;
begin
  case m of
    0: Result := '① 金额排前二十';
    1: Result := '② 周转超一百八十天';
  else
    Result := '③ 树图三维同看';
  end;
end;

function ShortName(m: Integer): string;
begin
  case m of
    0: Result := '金额前二十';
    1: Result := '周转超限';
  else
    Result := '树图三维';
  end;
end;

{ TLayaTreeMapForm }

procedure TLayaTreeMapForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 120;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8;
      Caption := '钱最多的那堆货，可能是最该清掉的';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;

  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：60 个 sku 压着四千多万库存，每月清理清单就是"按金额排前二十"。' +
        '可占钱多不等于该清掉——金额第一的进口粉压了 410 天、工程早改版，是死货；' +
        '而金额只有 70 万的专用夹具压了 890 天，排到四十名开外，永远进不了清单。' +
        '反过来，周转两百多天的进口件是六个月订周期的战略备料，动了就停线。';
    end;

  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】用哪套口径挑清理清单 ③【换方案】对比三档的覆盖与误伤';
    end;

  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 736; Top := 34; Width := 300; AutoSize := False;
      Font.Size := 9; Font.Color := $00808080; Caption := '服务：尚未连接';
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 120; Width := 716; Height := 602;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3;
      Caption := '树图：面积是库存金额，颜色是周转天数，红粗框是"超 180 天且一年内无需求"的真呆滞';
      Font.Size := 9; Font.Color := $00808080;
    end;

  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 120; Width := 312; Height := 604;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '呆滞覆盖'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 136; Top := 8; Caption := '误伤'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 136; Top := 30; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 234; Top := 8; Caption := '判据'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 234; Top := 30; Caption := '—'; Font.Size := 11; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前口径'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnPlan := TButton.Create(Self);
  with btnPlan do
    begin
      Parent := pnlRight; Left := 16; Top := 130; Width := 274; Height := 28;
      Caption := '换方案'; OnClick := btnPlanClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 166; Width := 274; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;

  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 202; Width := 274; Height := 28;
      Caption := '让 laya 判：用哪套口径'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 238; Width := 280; Height := 88;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 334; Width := 280; Height := 264;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '三个维度怎么分工：' + sLineBreak +
        '· 面积 —— 占多少钱，决定清起来值不值；' + sLineBreak +
        '· 颜色 —— 周转多少天，决定压了多久；' + sLineBreak +
        '· 红粗框 —— 一年内还有没有需求，决定是不是死了。' + sLineBreak +
        '只按面积排，会把小额死货漏在四十名开外；只按颜色排，会把六个月订周期的战略备料当成死货动掉。' + sLineBreak +
        '三个一起看，才分得清"压着钱又不动的死货"和"压着钱但必须留着的保险库存"。';
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 146;
      BevelOuter := bvNone; Color := $00FAFAFA; ParentBackground := False;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Align := alClient; BorderStyle := bsNone;
      Font.Name := 'Consolas'; Font.Size := 9; Color := $00FAFAFA; ReadOnly := True;
      ScrollBars := ssVertical;
    end;

  LayoutAll;
end;

procedure TLayaTreeMapForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 338;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaTreeMapForm.SortAll;
var
  i, j, t, g: Integer;
  d: Double;
begin
  for i := 0 to NSKU - 1 do FIdx[i] := i;
  for i := 0 to NSKU - 2 do
    for j := i + 1 to NSKU - 1 do
      if FAmt[FIdx[j]] > FAmt[FIdx[i]] then
        begin
          t := FIdx[i]; FIdx[i] := FIdx[j]; FIdx[j] := t;
        end;

  for g := 0 to NGRP - 1 do
    begin
      FGrpCnt[g] := 0;
      for i := 0 to NSKU - 1 do
        if FGrp[i] = g then
          begin
            FGrpIdx[g][FGrpCnt[g]] := i;
            Inc(FGrpCnt[g]);
          end;
      // 组内按金额降序
      for i := 0 to FGrpCnt[g] - 2 do
        for j := i + 1 to FGrpCnt[g] - 1 do
          if FAmt[FGrpIdx[g][j]] > FAmt[FGrpIdx[g][i]] then
            begin
              t := FGrpIdx[g][i]; FGrpIdx[g][i] := FGrpIdx[g][j]; FGrpIdx[g][j] := t;
            end;
    end;
end;

procedure TLayaTreeMapForm.BuildModel;
var
  s: Cardinal;
  i, k, g, cnt: Integer;
  used: Integer;
  big: Integer;

  procedure Put(idx: Integer; const nm: string; amt: Double; d: Integer; nd: Boolean; gg: Integer);
  begin
    FShortName[idx] := nm;
    FAmt[idx] := amt;
    FDays[idx] := d;
    FNoDemand[idx] := nd;
    FGrp[idx] := gg;
  end;

begin
  s := 20261216;

  // 八个特殊件
  Put(0,  '氧化铝A', 620, 410, True,  0);   // 真呆滞（金额第一）
  Put(1,  '氧化铝B', 380, 260, False, 0);   // 战略备料
  Put(2,  '铝粉C',   320, 310, False, 0);   // 战略备料
  Put(3,  '待返修',  480, 520, True,  2);   // 真呆滞
  Put(4,  '老型0.6', 330, 380, True,  3);   // 真呆滞
  Put(5,  '旧纸箱',  68,  610, True,  1);   // 真呆滞（金额小，排名靠后）
  Put(6,  '专用夹具', 62, 890, True,  4);   // 真呆滞（金额最小、压得最久）
  Put(7,  '新纸箱',  220, 210, False, 1);   // 战略备料

  // 其余 52 个正常件
  // 组配额：原料 20（已用 3）、包材 10（已用 2）、半成品 12（已用 1）、成品 12（已用 1）、备件 6（已用 1）
  used := 8;
  big := 0;
  for g := 0 to NGRP - 1 do
    begin
      case g of
        0: cnt := 17;
        1: cnt := 8;
        2: cnt := 11;
        3: cnt := 11;
      else
        cnt := 5;
      end;
      for k := 1 to cnt do
        begin
          if used >= NSKU then Break;
          FShortName[used] := '';
          if big < 16 then
            begin
              FAmt[used] := 90 + LNext(s) * 60;            // 十六个大件：90~150 万
              Inc(big);
            end
          else
            FAmt[used] := 8 + LNext(s) * 12;               // 其余小件：8~20 万
          FDays[used] := 8 + Round(LNext(s) * 72);         // 8~80 天
          FNoDemand[used] := False;
          FGrp[used] := g;
          Inc(used);
        end;
    end;

  // 正常件的短名
  for i := 8 to NSKU - 1 do
    FShortName[i] := Copy(GRP_NAME[FGrp[i]], 1, 1) + IntToStr(i + 1);

  FTotal := 0;
  FDeadAmt := 0;
  for i := 0 to NSKU - 1 do
    begin
      FTotal := FTotal + FAmt[i];
      if (FDays[i] > 180) and FNoDemand[i] then FDeadAmt := FDeadAmt + FAmt[i];
    end;

  SortAll;
end;

procedure TLayaTreeMapForm.PlaceG(g, lo, hi, x0, y0, x1, y1: Integer);
var
  i, k, split: Integer;
  total, acc: Double;
  vert: Boolean;
begin
  if lo > hi then Exit;
  if (x1 - x0 < 2) or (y1 - y0 < 2) then Exit;
  if lo = hi then
    begin
      FBox[FGrpIdx[g][lo]] := Rect(x0, y0, x1, y1);
      Exit;
    end;

  total := 0;
  for i := lo to hi do total := total + FAmt[FGrpIdx[g][i]];
  if total <= 0 then Exit;

  acc := 0; k := lo;
  while (k < hi) and (acc + FAmt[FGrpIdx[g][k]] < total * 0.5) do
    begin
      acc := acc + FAmt[FGrpIdx[g][k]];
      Inc(k);
    end;
  if k <= lo then
    begin
      acc := FAmt[FGrpIdx[g][lo]];
      k := lo + 1;
    end;
  if k > hi then k := hi;

  vert := (x1 - x0) >= (y1 - y0);
  if vert then
    begin
      split := x0 + Round((x1 - x0) * acc / total);
      if split <= x0 then split := x0 + 1;
      if split >= x1 then split := x1 - 1;
      PlaceG(g, lo, k - 1, x0, y0, split, y1);
      PlaceG(g, k, hi, split, y0, x1, y1);
    end
  else
    begin
      split := y0 + Round((y1 - y0) * acc / total);
      if split <= y0 then split := y0 + 1;
      if split >= y1 then split := y1 - 1;
      PlaceG(g, lo, k - 1, x0, y0, x1, split);
      PlaceG(g, k, hi, x0, split, x1, y1);
    end;
end;

procedure TLayaTreeMapForm.LayoutBoxes;
var
  g, i, x, x0, x1, w: Integer;
  gsum: array[0..NGRP-1] of Double;
  gtot, acc: Double;
begin
  for g := 0 to NGRP - 1 do gsum[g] := 0;
  for i := 0 to NSKU - 1 do gsum[FGrp[i]] := gsum[FGrp[i]] + FAmt[i];
  gtot := 0;
  for g := 0 to NGRP - 1 do gtot := gtot + gsum[g];
  if gtot <= 0 then Exit;

  acc := 0;
  x := TX0;
  for g := 0 to NGRP - 1 do
    begin
      acc := acc + gsum[g];
      x1 := TX0 + Round((TX1 - TX0) * acc / gtot);
      if g = NGRP - 1 then x1 := TX1;
      x0 := x;
      if x1 - x0 < 3 then x1 := x0 + 3;
      PlaceG(g, 0, FGrpCnt[g] - 1, x0, TY0 + HDRH, x1 - 3, TY1);
      x := x1;
    end;
end;

function TLayaTreeMapForm.DayColor(d: Integer; dead: Boolean): TColor;
begin
  if dead then
    begin
      Result := RGB(204, 96, 88);
      Exit;
    end;
  if d <= 90 then Result := RGB(200, 226, 206)
  else if d <= 180 then Result := RGB(244, 226, 172)
  else if d <= 400 then Result := RGB(240, 188, 160)
  else Result := RGB(216, 128, 118);
end;

procedure TLayaTreeMapForm.JudgPlans;
var
  i, m, rank: Integer;
  sel: Boolean;
  dead: Boolean;
begin
  for m := 0 to NPLAN - 1 do
    begin
      FCover[m] := 0; FHurt[m] := 0; FMarked[m] := 0;
      for i := 0 to NSKU - 1 do
        begin
          // 这批货的真身
          dead := (FDays[i] > 180) and FNoDemand[i];
          rank := 0;
          while (rank < NSKU) and (FIdx[rank] <> i) do Inc(rank);
          case m of
            0: sel := rank < 20;
            1: sel := FDays[i] > 180;
          else
            sel := dead;
          end;
          FFlag[m][i] := sel;
          if sel then
            begin
              FMarked[m] := FMarked[m] + FAmt[i];
              if dead then FCover[m] := FCover[m] + FAmt[i]
              else FHurt[m] := FHurt[m] + FAmt[i];
            end;
        end;
    end;
end;

procedure TLayaTreeMapForm.ApplyPlan(m: Integer);
begin
  FPlan := m;
end;

procedure TLayaTreeMapForm.Render;
var
  cv: TCanvas;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Brush.Style := bsClear;

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 8;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(10, 4, '六十个 sku 的库存结构：每块面积是压了多少钱，颜色是周转多久，红粗框是已经死了的。找"又大又红又带框"的方块。');

  DrawTree(cv);
  DrawLegend(cv);
  DrawFooter(cv);

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

procedure TLayaTreeMapForm.DrawTree(const cv: TCanvas);
var
  g, i, x, x0, x1: Integer;
  gsum: array[0..NGRP-1] of Double;
  gtot, acc: Double;
  r: TRect;
  dead, sel: Boolean;
  w, h: Integer;
begin
  for i := 0 to NSKU - 1 do FBox[i] := Rect(0, 0, 0, 0);
  LayoutBoxes;

  for g := 0 to NGRP - 1 do gsum[g] := 0;
  for i := 0 to NSKU - 1 do gsum[FGrp[i]] := gsum[FGrp[i]] + FAmt[i];
  gtot := 0;
  for g := 0 to NGRP - 1 do gtot := gtot + gsum[g];

  // 组标题条
  acc := 0; x := TX0;
  for g := 0 to NGRP - 1 do
    begin
      acc := acc + gsum[g];
      x1 := TX0 + Round((TX1 - TX0) * acc / gtot);
      if g = NGRP - 1 then x1 := TX1;
      x0 := x;
      if x1 - x0 < 3 then x1 := x0 + 3;

      if x1 - x0 > 46 then
        begin
          cv.Font.Size := 8;
          cv.Font.Style := [fsBold];
          cv.Font.Color := RGB(70, 74, 82);
          cv.TextOut(x0 + 2, TY0 + 1, GRP_NAME[g]);
          cv.Font.Style := [];
          cv.Font.Size := 7;
          cv.Font.Color := RGB(140, 144, 152);
          cv.TextOut(x0 + 2 + Length(GRP_NAME[g]) * 6, TY0 + 2, FormatFloat('0', gsum[g]) + '万');
        end;
      x := x1;
    end;

  // 方块
  for i := 0 to NSKU - 1 do
    begin
      r := FBox[i];
      w := r.Right - r.Left;
      h := r.Bottom - r.Top;
      if (w < 2) or (h < 2) then Continue;

      dead := (FDays[i] > 180) and FNoDemand[i];
      sel := FFlag[FPlan][i];

      cv.Brush.Style := bsSolid;
      cv.Brush.Color := DayColor(FDays[i], dead);
      cv.FillRect(r);

      // 分隔白线
      cv.Pen.Color := clWhite;
      cv.Pen.Width := 1;
      cv.Brush.Style := bsClear;
      cv.Rectangle(r.Left, r.Top, r.Right, r.Bottom);

      // 真呆滞：红色粗框
      if dead then
        begin
          cv.Pen.Color := RGB(150, 40, 32);
          cv.Pen.Width := 2;
          cv.Rectangle(r.Left + 1, r.Top + 1, r.Right - 1, r.Bottom - 1);
          cv.Pen.Width := 1;
        end;

      // 当前口径选中的，加一个深色角标
      if sel and (w > 14) and (h > 14) then
        begin
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := RGB(60, 66, 76);
          cv.FillRect(Rect(r.Right - 6, r.Top + 2, r.Right - 2, r.Top + 6));
          cv.Brush.Style := bsClear;
        end;

      // 文字
      if (w > 40) and (h > 15) then
        begin
          cv.Font.Size := 7;
          cv.Font.Style := [fsBold];
          cv.Font.Color := RGB(52, 56, 64);
          cv.TextOut(r.Left + 3, r.Top + 2, FShortName[i]);
          cv.Font.Style := [];
        end;
      if (w > 46) and (h > 28) then
        begin
          cv.Font.Size := 7;
          cv.Font.Color := RGB(80, 84, 92);
          cv.TextOut(r.Left + 3, r.Top + 13, FormatFloat('0', FAmt[i]) + '万');
        end;
      if (w > 52) and (h > 40) then
        begin
          cv.Font.Size := 7;
          cv.Font.Color := RGB(90, 94, 102);
          if dead then
            cv.TextOut(r.Left + 3, r.Top + 24, '停用 ' + IntToStr(FDays[i]) + '天')
          else
            cv.TextOut(r.Left + 3, r.Top + 24, IntToStr(FDays[i]) + '天');
        end;
    end;

  // 外框
  cv.Pen.Color := RGB(180, 186, 196);
  cv.Brush.Style := bsClear;
  cv.Rectangle(TX0, TY0, TX1, TY1);
end;

procedure TLayaTreeMapForm.DrawLegend(const cv: TCanvas);
var
  x, y: Integer;
begin
  y := 434;
  x := 16;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(x, y + 2, '周转');
  x := x + 32;

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(200, 226, 206);
  cv.FillRect(Rect(x, y, x + 16, y + 13));
  cv.Brush.Color := RGB(244, 226, 172);
  cv.FillRect(Rect(x + 18, y, x + 34, y + 13));
  cv.Brush.Color := RGB(240, 188, 160);
  cv.FillRect(Rect(x + 36, y, x + 52, y + 13));
  cv.Brush.Color := RGB(216, 128, 118);
  cv.FillRect(Rect(x + 54, y, x + 70, y + 13));

  cv.Font.Size := 6;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(x, y + 14, '90内');
  cv.TextOut(x + 18, y + 14, '180');
  cv.TextOut(x + 36, y + 14, '400');
  cv.TextOut(x + 54, y + 14, '更多');

  x := 176;
  cv.Brush.Color := RGB(204, 96, 88);
  cv.FillRect(Rect(x, y, x + 16, y + 13));
  cv.Pen.Color := RGB(150, 40, 32);
  cv.Pen.Width := 2;
  cv.Rectangle(x + 1, y + 1, x + 15, y + 12);
  cv.Pen.Width := 1;
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(x + 20, y + 2, '真呆滞（超 180 天 且 一年无需求）');

  x := 400;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(60, 66, 76);
  cv.FillRect(Rect(x, y + 2, x + 5, y + 7));
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(x + 9, y + 1, '当前口径选中');
  cv.TextOut(x + 96, y + 1, '总库存 ' + FormatFloat('0', FTotal) + ' 万');

  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(150, 60, 52);
  cv.TextOut(400, y + 14, '真呆滞 ' + FormatFloat('0', FDeadAmt) + ' 万（'
    + Format('%.0f', [FDeadAmt / FTotal * 100]) + '%）');
  cv.Font.Style := [];
end;

procedure TLayaTreeMapForm.DrawFooter(const cv: TCanvas);
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(226, 230, 236);
  cv.FillRect(Rect(10, 464, PW - 10, 465));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, 472, '三种口径各自漏在哪：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(90, 94, 102);
  cv.TextOut(10, 487, '① 按金额前二十：一眼看到的是最大的块，可"旧纸箱 68 万压 610 天""专用夹具 62 万压 890 天"排在四十名开外，永远进不了清单。');
  cv.TextOut(10, 502, '② 按周转超一百八十天：小额死货全捞着了，可三个月前刚进的战略备料也一起进去了——那是六个月订货周期，动了要停线。');
  cv.TextOut(10, 517, '③ 树图三维同看：面积管值不值得清，颜色管压了多久，红框管是不是死了。三者同时成立的块，只有五个。');

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 60, 52);
  cv.TextOut(10, 531, '五个真呆滞：氧化铝A 620 / 待返修 480 / 老型0.6 330 / 旧纸箱 68 / 专用夹具 62（万元）');

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(10, 544, '最后两个在图上只有几个像素宽，正是它们压了六七百天还没人管的原因；深色角标是当前口径选中的块。');
end;

procedure TLayaTreeMapForm.UpdateKpi;
var
  ok: Boolean;
begin
  lblV1.Caption := FormatFloat('0', FCover[FPlan]) + ' 万';
  lblV2.Caption := FormatFloat('0', FHurt[FPlan]) + ' 万';
  lblV3.Caption := '≥1500 / ≤100';
  ok := (FCover[FPlan] >= COVER_CAP) and (FHurt[FPlan] <= HURT_CAP);
  if ok then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else if FCover[FPlan] < COVER_CAP then
    lblV4.Caption := ShortName(FPlan) + '（漏了死货）'
  else
    lblV4.Caption := ShortName(FPlan) + '（误伤太多）';
end;

procedure TLayaTreeMapForm.SaveStatsCsv;
var
  sl: TStringList;
  i, m: Integer;
  line: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('sku,group,amount_wan,days,no_demand,is_dead,plan1,plan2,plan3');
    for i := 0 to NSKU - 1 do
      begin
        line := FShortName[i] + ',' + GRP_NAME[FGrp[i]] + ',' + FormatFloat('0.##', FAmt[i])
          + ',' + IntToStr(FDays[i]);
        if FNoDemand[i] then line := line + ',1' else line := line + ',0';
        if (FDays[i] > 180) and FNoDemand[i] then line := line + ',1' else line := line + ',0';
        for m := 0 to NPLAN - 1 do
          if FFlag[m][i] then line := line + ',1' else line := line + ',0';
        sl.Add(line);
      end;
    sl.Add('');
    sl.Add('plan,cover_wan,hurt_wan,marked_wan,pass');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%.0f,%.0f,%.0f,%d',
        [m + 1, FCover[m], FHurt[m], FMarked[m],
         Ord((FCover[m] >= COVER_CAP) and (FHurt[m] <= HURT_CAP))]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaTreeMapForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaTreeMapForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;

  if (FWalk > 0) and (FWalk < 9) then
    begin
      if (FWalk = 1) and (GetTickCount - FStartTick > 3000) then
        begin FWalk := 2; FWalkT := GetTickCount; btnConnectClick(nil); end
      else if (FWalk = 2) and (FServiceReady and (not FAttachPending)) then
        begin FWalk := 3; FWalkT := GetTickCount; btnAdviceClick(nil); end
      else if (FWalk = 3) and (GetTickCount - FWalkT > 4000) then
        begin
          FWalk := 4; FWalkT := GetTickCount;
          btnPlanClick(nil);
          btnPlanClick(nil);
        end
      else if (FWalk = 4) and (GetTickCount - FWalkT > 2500) then
        begin
          FWalk := 9;
          try
            LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
            FCaptured := True;
          except
            on E: Exception do LogLine('walk shot err: ' + E.Message);
          end;
          LogLine('walk      : done');
          Close;
        end;
    end;

  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 个 sku / %d 组，总额 %.0f 万，真呆滞 %.0f 万（%.1f%%）',
          [NSKU, NGRP, FTotal, FDeadAmt, FDeadAmt / FTotal * 100]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 覆盖 %.0f 万 / 误伤 %.0f 万 / 选中 %.0f 万 / 判定 %d',
            [ShortName(m), FCover[m], FHurt[m], FMarked[m],
             Ord((FCover[m] >= COVER_CAP) and (FHurt[m] <= HURT_CAP))]));
        LogLine('selftest  : 本机 ' + FKey);
        ApplyPlan(2);
        Render;
        UpdateKpi;
        SaveStatsCsv;
        ApplyPlan(2);
        Render;
        FChart.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_chart.png');
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
        FCaptured := True;
        Close;
      except
        on E: Exception do
          begin
            LogLine('selftest ERR: ' + E.ClassName + ': ' + E.Message);
            FLog.Write_('---- shut-down ----');
            Close;
          end;
      end;
    end;
end;

procedure TLayaTreeMapForm.AttachService;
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

procedure TLayaTreeMapForm.AttachWork;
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

procedure TLayaTreeMapForm.AttachDone;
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

procedure TLayaTreeMapForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaTreeMapForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + FKey;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state :=
    'A manufacturer holds about forty eight million yuan of stock across sixty sku in five categories. Every month ' +
    'the clearance list is produced by ranking sku by inventory value and taking the top twenty, which together hold ' +
    'about seventy percent of the money. But high value is not the same as obsolete. The single most valuable item, ' +
    'an imported alumina powder, has been sitting for four hundred and ten days and the engineering change that made ' +
    'it useless happened long ago. Meanwhile a dedicated fixture worth only seven hundred thousand yuan has been in ' +
    'stock for eight hundred and ninety days, but it ranks around fortieth and never reaches the list. On the other ' +
    'hand some expensive imported parts with two to three hundred days of stock are deliberate strategic buffers for ' +
    'a six month lead time, and consuming them would stop the line. The inventory manager must choose the criterion ' +
    'for the clearance list: rank by value and take the top twenty, flag everything with more than one hundred and ' +
    'eighty days of stock, or read value, age and remaining demand together. The company needs to recover at least ' +
    'fifteen million yuan of true dead stock while touching no more than one million yuan of stock that must be kept. ' +
    'Question: which criterion should be used?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the criterion.');
  LayaChoiceOption(FQuestions.O['act'], 'top20',
    'Rank by inventory value and take the top twenty sku');
  LayaChoiceOption(FQuestions.O['act'], 'age',
    'Flag every sku with more than one hundred and eighty days of stock');
  LayaChoiceOption(FQuestions.O['act'], 'cube',
    'Read value, age and remaining demand together');

  LogLine(Format('advice    : 本机 %s → 覆盖 %.0f 万 / 误伤 %.0f 万',
    [FKey, FCover[2], FHurt[2]]));
  lblAdvice.Caption := '（laya 正在判用哪套口径…）';
  TLayaBusy.Show(Self, '正在判口径…', '60 个 sku × 三个维度 × 三档');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaTreeMapForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaTreeMapForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
  mi: Integer;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('act');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机：' + FKey;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  mi := 2;
  if key = 'top20' then mi := 0
  else if key = 'age' then mi := 1;

  if mi = FPlan then
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 和本机一致', [ShortName(mi), p * 100])
  else
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 本机主张 %s，按规则以本机为准',
      [ShortName(mi), p * 100, ShortName(FPlan)]);
end;

procedure TLayaTreeMapForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

procedure TLayaTreeMapForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FLog.Write_('step       : boot');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FWalk := 0; FWalkT := 0;
  if FindCmdLineSwitch('walk', ['-', '/'], True) then FWalk := 1;
  FKey := 'cube';
  FPlan := 0;

  Caption := '钱最多的那堆货，可能是最该清掉的（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildModel;
  FLog.Write_('step       : model ok ' + FormatFloat('0', FTotal));
  JudgPlans;
  ApplyPlan(0);
  FLog.Write_('step       : compute ok');

  BuildUi;
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';

  for m := 0 to NPLAN - 1 do
    LogLine(Format('start     : %s → 覆盖 %.0f 万 / 误伤 %.0f 万 / 判定 %d',
      [ShortName(m), FCover[m], FHurt[m],
       Ord((FCover[m] >= COVER_CAP) and (FHurt[m] <= HURT_CAP))]));
  ApplyPlan(0);
  Render;
  UpdateKpi;

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaTreeMapForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    if not (FSelfTest and FCaptured) then
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
  except
    on E: Exception do LogLine('screen error: ' + E.Message);
  end;
  if FTimer <> nil then FTimer.Enabled := False;
  FLog.Write_('---- shut-down ----');
end;

procedure TLayaTreeMapForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
end;

procedure TLayaTreeMapForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.

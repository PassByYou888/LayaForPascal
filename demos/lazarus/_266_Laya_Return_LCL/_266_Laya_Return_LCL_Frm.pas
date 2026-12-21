unit _266_Laya_Return_LCL_Frm;
// ============================================================================
//  _266_Laya_Return - 28 of every 100 items come back, but from which layer
//
//  A women's clothing store sells 12000 items a month and 28 percent come back.
//  The owner only sees "too many returns", not the structure under it: returns
//  are five different reasons stacked up, and every reason has its own list of
//  concrete causes. Blunt "fix the quality" spends money on the 23 percent hole
//  while the real 42 percent hole, size, stays untouched.
//
//  Visual: sunburst. The centre is all returns, the first ring the five reasons,
//  the second ring the concrete causes. The angle of a sector is its share of
//  items, so the widest sector is where the money should go first.
//
//  Port notes: RingSector builds a dynamic TPoint array and hands it straight to
//  Polygon (no Slice) - see notes 4 §68; RGB() -> MakeRGB(); sLineBreak to
//  LineEnding.
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, StrUtils, Types,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 560;

  CXS = 232; CYS = 262;        // sunburst centre
  R_IN = 50;                   // inner circle
  R_1 = 112;                   // first ring outer radius
  R_2 = 176;                   // second ring outer radius

  NSec = 5;
  NSub = 14;

  MONTH_QTY = 12000;           // items sold a month
  UNIT_MARGIN = 89.55;         // margin per item
  RET_COST = 42.0;             // cost of one return

type
  TLayaReturnForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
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
    btnPlan: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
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

    FSecName: array[0..NSec-1] of string;
    FSecClr: array[0..NSec-1] of TColor;
    FSubBel: array[0..NSub-1] of Integer;
    FSubName: array[0..NSub-1] of string;
    FSubCnt: array[0..2, 0..NSub-1] of Integer;
    FSubClr: array[0..NSub-1] of TColor;

    FTot: array[0..2] of Integer;
    FRate: array[0..2] of Double;
    FCost: array[0..2] of Double;
    FProfit: array[0..2] of Double;
    FSpend: array[0..2] of Double;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  WanStr(const V: Double): string;
    function  SecCntOf(const k: Integer): Integer;
    function  SecPctOf(const k: Integer): Double;
    procedure RingSector(cv: TCanvas; cx, cy: Integer; r0, r1, a0, a1: Double; clr: TColor);
    procedure Render;
    procedure DrawSun(const cv: TCanvas);
    procedure DrawLegend(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
    procedure DrawVerdict(const cv: TCanvas);
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaReturnForm: TLayaReturnForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

procedure TLayaReturnForm.SetupData;
begin
  FSecName[0] := '尺码不合适'; FSecClr[0] := MakeRGB(96, 138, 190);
  FSecName[1] := '质量问题';   FSecClr[1] := MakeRGB(206, 118, 96);
  FSecName[2] := '与描述不符'; FSecClr[2] := MakeRGB(214, 176, 88);
  FSecName[3] := '物流破损';   FSecClr[3] := MakeRGB(138, 148, 170);
  FSecName[4] := '不喜欢/其他'; FSecClr[4] := MakeRGB(158, 158, 160);

  // concrete causes and which reason they belong to
  FSubBel[0] := 0;  FSubName[0] := '偏大';         FSubClr[0] := MakeRGB(126, 162, 208);
  FSubBel[1] := 0;  FSubName[1] := '偏小';         FSubClr[1] := MakeRGB(108, 148, 198);
  FSubBel[2] := 0;  FSubName[2] := '尺码表看不懂'; FSubClr[2] := MakeRGB(150, 180, 218);
  FSubBel[3] := 1;  FSubName[3] := '起球';         FSubClr[3] := MakeRGB(222, 142, 120);
  FSubBel[4] := 1;  FSubName[4] := '掉色';         FSubClr[4] := MakeRGB(202, 110, 92);
  FSubBel[5] := 1;  FSubName[5] := '缝线开裂';     FSubClr[5] := MakeRGB(232, 164, 142);
  FSubBel[6] := 1;  FSubName[6] := '面料手感';     FSubClr[6] := MakeRGB(214, 128, 108);
  FSubBel[7] := 2;  FSubName[7] := '颜色差异';     FSubClr[7] := MakeRGB(228, 192, 108);
  FSubBel[8] := 2;  FSubName[8] := '版型差异';     FSubClr[8] := MakeRGB(212, 174, 88);
  FSubBel[9] := 2;  FSubName[9] := '面料厚度';     FSubClr[9] := MakeRGB(236, 204, 130);
  FSubBel[10] := 3; FSubName[10] := '包装破损';    FSubClr[10] := MakeRGB(154, 164, 186);
  FSubBel[11] := 3; FSubName[11] := '压皱';        FSubClr[11] := MakeRGB(130, 142, 166);
  FSubBel[12] := 4; FSubName[12] := '不喜欢';      FSubClr[12] := MakeRGB(172, 172, 174);
  FSubBel[13] := 4; FSubName[13] := '买重了';      FSubClr[13] := MakeRGB(146, 146, 148);

  // (1) today: 3360 returns a month
  FSubCnt[0, 0] := 620; FSubCnt[0, 1] := 560; FSubCnt[0, 2] := 240;
  FSubCnt[0, 3] := 260; FSubCnt[0, 4] := 210; FSubCnt[0, 5] := 180; FSubCnt[0, 6] := 130;
  FSubCnt[0, 7] := 280; FSubCnt[0, 8] := 210; FSubCnt[0, 9] := 130;
  FSubCnt[0, 10] := 180; FSubCnt[0, 11] := 140;
  FSubCnt[0, 12] := 140; FSubCnt[0, 13] := 80;

  // (2) reshoot the pages, rebuild the size chart
  FSubCnt[1, 0] := 600; FSubCnt[1, 1] := 540; FSubCnt[1, 2] := 100;
  FSubCnt[1, 3] := 240; FSubCnt[1, 4] := 190; FSubCnt[1, 5] := 170; FSubCnt[1, 6] := 120;
  FSubCnt[1, 7] := 140; FSubCnt[1, 8] := 100; FSubCnt[1, 9] := 60;
  FSubCnt[1, 10] := 170; FSubCnt[1, 11] := 130;
  FSubCnt[1, 12] := 130; FSubCnt[1, 13] := 70;

  // (3) pages + size assistant + tighter inspection + better packaging
  FSubCnt[2, 0] := 290; FSubCnt[2, 1] := 250; FSubCnt[2, 2] := 80;
  FSubCnt[2, 3] := 120; FSubCnt[2, 4] := 90; FSubCnt[2, 5] := 80; FSubCnt[2, 6] := 60;
  FSubCnt[2, 7] := 100; FSubCnt[2, 8] := 80; FSubCnt[2, 9] := 60;
  FSubCnt[2, 10] := 60; FSubCnt[2, 11] := 50;
  FSubCnt[2, 12] := 110; FSubCnt[2, 13] := 70;
end;

procedure TLayaReturnForm.Compute;
var
  m, i: Integer;
begin
  for m := 0 to 2 do
    begin
      FTot[m] := 0;
      for i := 0 to NSub - 1 do FTot[m] := FTot[m] + FSubCnt[m, i];
      FRate[m] := FTot[m] / MONTH_QTY * 100;
      FCost[m] := FTot[m] * RET_COST;
      FProfit[m] := MONTH_QTY * (1 - FRate[m] / 100) * UNIT_MARGIN - FCost[m];
    end;
  FSpend[0] := 0;
  FSpend[1] := 20000;
  FSpend[2] := 80000;
  PickLocal;
end;

function TLayaReturnForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FRate[m] <= 18.0 + 0.001) and (FProfit[m] >= 750000 - 1);
end;

procedure TLayaReturnForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (FSpend[m] < FSpend[best]) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FRate[m] < FRate[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaReturnForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 重拍详情页';
    2: Result := '③ 详情页 + 尺码助手 + 质检';
  else
    Result := '① 现状不管';
  end;
end;

function TLayaReturnForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'page';
    2: Result := 'full';
  else
    Result := 'asis';
  end;
end;

function TLayaReturnForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'page' then Result := 1
  else if k = 'full' then Result := 2
  else Result := 0;
end;

function TLayaReturnForm.WanStr(const V: Double): string;
begin
  Result := Format('%.1f 万', [V / 10000]);
end;

function TLayaReturnForm.SecCntOf(const k: Integer): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to NSub - 1 do
    if FSubBel[i] = k then Result := Result + FSubCnt[FPlan, i];
end;

function TLayaReturnForm.SecPctOf(const k: Integer): Double;
begin
  if FTot[FPlan] > 0 then Result := SecCntOf(k) / FTot[FPlan] * 100
  else Result := 0;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaReturnForm.RingSector(cv: TCanvas; cx, cy: Integer; r0, r1, a0, a1: Double; clr: TColor);
var
  n, i, cnt: Integer;
  pts: array of TPoint;
  a: Double;
begin
  cnt := Round(Abs(a1 - a0) / 0.05);
  if cnt < 4 then cnt := 4;
  SetLength(pts, 2 * (cnt + 1));
  for i := 0 to cnt do
    begin
      a := a0 + (a1 - a0) * i / cnt;
      pts[i] := Point(Round(cx + r1 * Cos(a)), Round(cy - r1 * Sin(a)));
    end;
  for i := 0 to cnt do
    begin
      a := a1 - (a1 - a0) * i / cnt;
      pts[cnt + 1 + i] := Point(Round(cx + r0 * Cos(a)), Round(cy - r0 * Sin(a)));
    end;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clr;
  cv.Pen.Color := clWhite;
  cv.Pen.Width := 1;
  cv.Polygon(pts);
end;

procedure TLayaReturnForm.Render;
var
  cv: TCanvas;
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
  cv.TextOut(10, 4, Format('%s  ·  月退 %d 件 / 卖出 %d 件 = %.1f%%  ·  退货成本 %s  ·  月净毛利 %s',
    [PlanName(FPlan), FTot[FPlan], MONTH_QTY, FRate[FPlan], WanStr(FCost[FPlan]), WanStr(FProfit[FPlan])]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '旭日图：中心是全部退货，第一环五个原因，第二环各原因下的具体理由；扇区角度就是件数。');

  FStage := 'sun';
  DrawSun(cv);
  FStage := 'legend';
  DrawLegend(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaReturnForm.DrawSun(const cv: TCanvas);
var
  i, k: Integer;
  tot: Double;
  a, a0, a1, span, sa: Double;
  secTot: array[0..NSec-1] of Integer;
  px, py: Integer;
  rr: Double;
begin
  tot := 0;
  for i := 0 to NSub - 1 do tot := tot + FSubCnt[FPlan, i];
  if tot <= 0 then Exit;

  for k := 0 to NSec - 1 do secTot[k] := 0;
  for i := 0 to NSub - 1 do
    secTot[FSubBel[i]] := secTot[FSubBel[i]] + FSubCnt[FPlan, i];

  a := -Pi / 2;
  for k := 0 to NSec - 1 do
    begin
      span := secTot[k] / tot * 2 * Pi;
      a0 := a;
      a1 := a + span;

      // first ring
      RingSector(cv, CXS, CYS, R_IN, R_1, a0, a1, FSecClr[k]);

      // reason name
      sa := (a0 + a1) / 2;
      rr := (R_IN + R_1) / 2;
      px := Round(CXS + rr * Cos(sa));
      py := Round(CYS - rr * Sin(sa));
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := clWhite;
      cv.Brush.Style := bsClear;
      cv.TextOut(px - 24, py - 7, FSecName[k]);

      // second ring: the causes of this reason
      a := a0;
      for i := 0 to NSub - 1 do
        if FSubBel[i] = k then
          begin
            span := FSubCnt[FPlan, i] / tot * 2 * Pi;
            RingSector(cv, CXS, CYS, R_1, R_2, a, a + span, FSubClr[i]);

            if span > 0.16 then
              begin
                sa := a + span / 2;
                rr := (R_1 + R_2) / 2;
                px := Round(CXS + rr * Cos(sa));
                py := Round(CYS - rr * Sin(sa));
                cv.Font.Size := 7;
                cv.Font.Style := [];
                cv.Font.Color := MakeRGB(60, 64, 72);
                cv.TextOut(px - 10, py - 6, Format('%d', [FSubCnt[FPlan, i]]));
              end;
            a := a + span;
          end;
      a := a1;
    end;

  // centre circle
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(52, 56, 66);
  cv.Pen.Color := clWhite;
  cv.Ellipse(CXS - R_IN, CYS - R_IN, CXS + R_IN, CYS + R_IN);

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(200, 204, 212);
  cv.Brush.Style := bsClear;
  cv.TextOut(CXS - 16, CYS - 26, '退货');

  cv.Font.Size := 11;
  cv.Font.Style := [fsBold];
  cv.Font.Color := clWhite;
  cv.TextOut(CXS - 22, CYS - 14, Format('%d', [FTot[FPlan]]));

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(220, 160, 150);
  cv.TextOut(CXS - 16, CYS + 6, Format('%.1f%%', [FRate[FPlan]]));
end;

procedure TLayaReturnForm.DrawLegend(const cv: TCanvas);
var
  k, y: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(424, 96, '五个原因（本月）');

  y := 116;
  for k := 0 to NSec - 1 do
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := FSecClr[k];
      cv.FillRect(Rect(424, y + 2, 436, y + 12));
      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(64, 68, 76);
      cv.TextOut(442, y, FSecName[k]);
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(120, 124, 132);
      cv.TextOut(442, y + 12, Format('%d 件 · %.0f%%', [SecCntOf(k), SecPctOf(k)]));
      y := y + 30;
    end;

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(150, 154, 160);
  cv.TextOut(424, y + 6, '第二环 = 具体理由');
  cv.TextOut(424, y + 22, '内圈数字 = 件数');
end;

procedure TLayaReturnForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 448, '三种打法：退货率（条越短越好，红线 18%）');

  for m := 0 to 2 do
    begin
      y0 := 464 + m * 22;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 2, PlanName(m));

      w := Round(FRate[m] / 30 * 240);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(196, y0, 196 + w, y0 + 17));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      cv.TextOut(196 + w + 6, y0 + 2, Format('%.1f%%   ·   净毛利 %s   ·   投入 %s',
        [FRate[m], WanStr(FProfit[m]), WanStr(FSpend[m])]));
    end;

  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := Round(196 + 18 / 30 * 240);
  cv.MoveTo(y0, 460);
  cv.LineTo(y0, 526);
end;

procedure TLayaReturnForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00686868);
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(10, 530, Format('结论：一月退 %d 件、赔 %s；最宽的是"尺码不合适"（%.0f%%），老板却以为是质量问题。',
      [FTot[0], WanStr(FCost[0]), SecPctOf(0)]))
  else if FPlan = 1 then
    cv.TextOut(10, 530, Format('结论：详情页和尺码表重做，尺码 %d→%d 件，退货率只到 %.1f%%，离 18%% 还差一口气。',
      [FSubCnt[0, 0] + FSubCnt[0, 1] + FSubCnt[0, 2], FSubCnt[1, 0] + FSubCnt[1, 1] + FSubCnt[1, 2], FRate[1]]))
  else
    cv.TextOut(10, 530, Format('结论：三环一起压 —— 尺码 %d 件、质量 %d 件、描述 %d 件，退货率 %.1f%%。',
      [FSubCnt[2, 0] + FSubCnt[2, 1] + FSubCnt[2, 2],
       FSubCnt[2, 3] + FSubCnt[2, 4] + FSubCnt[2, 5] + FSubCnt[2, 6],
       FSubCnt[2, 7] + FSubCnt[2, 8] + FSubCnt[2, 9],
       FRate[2]]));

  cv.TextOut(10, 546, '判据：退货率 ≤18% 且 月净毛利 ≥75 万 —— 三档里只有 ③ 两条都过。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaReturnForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.1f%%', [FRate[m]]);
  lblV2.Caption := WanStr(FProfit[m]);
  lblV3.Caption := Format('%d 件', [FTot[m]]);
  lblV4.Caption := WanStr(FSpend[m]);

  if FRate[m] <= 18 then lblV1.Font.Color := MakeRGB(38, 120, 84)
  else lblV1.Font.Color := MakeRGB(186, 62, 56);
  if FProfit[m] >= 750000 then lblV2.Font.Color := MakeRGB(38, 120, 84)
  else lblV2.Font.Color := MakeRGB(186, 62, 56);

  lblRule.Caption :=
    '这家店' + LineEnding +
    '· 女装，月销 1.2 万件' + LineEnding +
    '· 单价 199，毛利率 45%' + LineEnding +
    '· 退一件赔 42 元' + LineEnding + LineEnding +
    '判据' + LineEnding +
    '· 退货率 ≤18%' + LineEnding +
    '· 月净毛利 ≥75 万' + LineEnding + LineEnding +
    '为什么先看结构' + LineEnding +
    '· 笼统"抓质量"只能动 23%' + LineEnding +
    '· 尺码占 42%，先动它' + LineEnding +
    '· 动完再动质量才划算';
end;

procedure TLayaReturnForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for m := 0 to 2 do
      begin
        sl.Add(Format('total_%s|%d', [KeyOf(m), FTot[m]]));
        sl.Add(Format('rate_%s|%.2f', [KeyOf(m), FRate[m]]));
        sl.Add(Format('cost_%s|%.0f', [KeyOf(m), FCost[m]]));
        sl.Add(Format('profit_%s|%.0f', [KeyOf(m), FProfit[m]]));
        sl.Add(Format('spend_%s|%.0f', [KeyOf(m), FSpend[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    for i := 0 to NSub - 1 do
      sl.Add(Format('sub_%d|%s|%d|%d|%d', [i, FSubName[i], FSubCnt[0, i], FSubCnt[1, i], FSubCnt[2, i]]));
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaReturnForm.SaveScreenshot;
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

procedure TLayaReturnForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaReturnForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaReturnForm.AttachService;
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

procedure TLayaReturnForm.AttachWork;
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

procedure TLayaReturnForm.AttachDone;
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

procedure TLayaReturnForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaReturnForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  mi: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + FKey;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state := Format(
    'A women''s clothing online store sells 12000 items a month at 199 CNY each with a 45 percent ' +
    'gross margin, and every returned item costs 42 CNY in shipping, inspection and markdown. ' +
    'The return rate is currently %.1f percent, a total of %d returned items a month. ' +
    'Breaking the returns down by reason: size problems account for %d items (mostly too large ' +
    'and too small, plus a few hundred where customers simply could not read the size chart); ' +
    'quality problems account for %d items (pilling, colour fading, seam splitting, fabric feel); ' +
    'items that did not match the description account for %d items (colour difference, cut ' +
    'difference, fabric thickness); shipping damage accounts for %d items (crushed packaging, ' +
    'creases); and personal taste accounts for %d items. ' +
    'The owner had assumed quality was the main problem, but size is by far the largest slice. ' +
    'Option asis does nothing: return rate stays at %.1f percent and monthly net profit stays at ' +
    '%.0f CNY. ' +
    'Option page reshoots the product pages and rebuilds the size chart for 20000 CNY once: the ' +
    'size category drops and the return rate falls to %.1f percent, monthly net profit %.0f CNY, ' +
    'still short of the target. ' +
    'Option full adds an interactive size assistant, tighter quality inspection before shipping ' +
    'and better packaging for 80000 CNY once: size returns drop to %d items, quality to %d, ' +
    'description to %d, and the return rate falls to %.1f percent with monthly net profit of ' +
    '%.0f CNY. ' +
    'The owner wants the return rate at or below 18 percent and monthly net profit at or above ' +
    '750000 CNY. ' +
    'Question: which improvement plan should the store adopt?',
    [FRate[0], FTot[0],
     FSubCnt[0, 0] + FSubCnt[0, 1] + FSubCnt[0, 2],
     FSubCnt[0, 3] + FSubCnt[0, 4] + FSubCnt[0, 5] + FSubCnt[0, 6],
     FSubCnt[0, 7] + FSubCnt[0, 8] + FSubCnt[0, 9],
     FSubCnt[0, 10] + FSubCnt[0, 11],
     FSubCnt[0, 12] + FSubCnt[0, 13],
     FRate[0], FProfit[0],
     FRate[1], FProfit[1],
     FSubCnt[2, 0] + FSubCnt[2, 1] + FSubCnt[2, 2],
     FSubCnt[2, 3] + FSubCnt[2, 4] + FSubCnt[2, 5] + FSubCnt[2, 6],
     FSubCnt[2, 7] + FSubCnt[2, 8] + FSubCnt[2, 9],
     FRate[2], FProfit[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the improvement plan the clothing store should adopt.');
  LayaChoiceOption(FQuestions.O['act'], 'asis',
    'Do nothing, accept a 28 percent return rate and the resulting loss of profit, even though ' +
    'the biggest cause is size not quality');
  LayaChoiceOption(FQuestions.O['act'], 'page',
    'Only reshoot the product pages and rebuild the size chart for 20000 CNY, which trims the ' +
    'size slice but still leaves the return rate above 18 percent');
  LayaChoiceOption(FQuestions.O['act'], 'full',
    'Fix all three layers at once with new pages, an interactive size assistant, tighter quality ' +
    'inspection and better packaging for 80000 CNY, the only plan that meets both targets');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 退货 %.1f%%，净毛利 %s（达标 %d）',
    [FKey, FRate[mi], WanStr(FProfit[mi]), Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种打法…）';
  TLayaBusy.Show(Self, '正在算三层…', '五个原因 × 十四项 × 三种打法');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaReturnForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaReturnForm.AdviceDone;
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
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机：' + FKey;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '不一致 —— 由老板最后定';

  // after the verdict the view falls back to the plan the local rule adopts
  FPlan := IdxOfKey(FKey);
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaReturnForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → 退货 %.1f%%，净毛利 %s', [PlanName(FPlan), FRate[FPlan], WanStr(FProfit[FPlan])]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaReturnForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine('selftest  : 五个原因 / 十四个细项 / 三种打法');
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → 月退 %d 件 = %.1f%%，退货成本 %.0f，净毛利 %.0f，投入 %.0f（达标 %d）',
            [PlanName(m), FTot[m], FRate[m], FCost[m], FProfit[m], FSpend[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 0;
        Compute;
        Render;
        UpdateKpi;
        SaveStatsCsv;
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

procedure TLayaReturnForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 2;
  FKey := 'full';
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    SetupData;
    Compute;
    FLog.Write_('step       : compute ok');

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

    LogLine(Format('start     : ①%.1f%% / ②%.1f%% / ③%.1f%%（本机 %s）',
      [FRate[0], FRate[1], FRate[2], FKey]));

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

procedure TLayaReturnForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaReturnForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FLog);
end;

procedure TLayaReturnForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 340;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaReturnForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.

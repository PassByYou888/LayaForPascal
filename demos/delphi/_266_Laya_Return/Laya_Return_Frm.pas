unit Laya_Return_Frm;
// ============================================================================
//  _266_Laya_Return - 每卖 100 件退 28 件，退在哪一层
//
//  痛点：女装电商月销 1.2 万件，退货率 28%。老板只看得到"退货多"这一个数，
//  看不到它下面的结构 —— 退货不是一个原因，是五个原因摞起来，
//  每个原因下面还有一条一条的具体理由。笼统地"抓质量"，钱会花在
//  只占 6% 的那个洞里。
//
//  视觉：旭日图（Sunburst）。中心是总退货，第一环五个大类，第二环
//  每类下面的具体理由。扇区的角度就是件数占比 —— 哪一块最宽，
//  钱就该先花在哪一块上。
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

  CXS = 232; CYS = 262;        // 圆心
  R_IN = 50;                   // 中心圆
  R_1 = 112;                   // 第一环外径
  R_2 = 176;                   // 第二环外径

  NSec = 5;
  NSub = 14;

  MONTH_QTY = 12000;           // 月销件数
  UNIT_MARGIN = 89.55;         // 单件毛利
  RET_COST = 42.0;             // 单件退货成本

type
  TLayaReturnForm = class(TForm)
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

    FSecName: array[0..NSec-1] of string;
    FSecCnt: array[0..2, 0..NSec-1] of Integer;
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

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnPlan, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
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
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure btnPlanClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaReturnForm: TLayaReturnForm;

implementation

{$R *.dfm}

procedure TLayaReturnForm.SetupData;
begin
  FSecName[0] := '尺码不合适'; FSecClr[0] := RGB(96, 138, 190);
  FSecName[1] := '质量问题';   FSecClr[1] := RGB(206, 118, 96);
  FSecName[2] := '与描述不符'; FSecClr[2] := RGB(214, 176, 88);
  FSecName[3] := '物流破损';   FSecClr[3] := RGB(138, 148, 170);
  FSecName[4] := '不喜欢/其他'; FSecClr[4] := RGB(158, 158, 160);

  // 细项：大类归属
  FSubBel[0] := 0;  FSubName[0] := '偏大';         FSubClr[0] := RGB(126, 162, 208);
  FSubBel[1] := 0;  FSubName[1] := '偏小';         FSubClr[1] := RGB(108, 148, 198);
  FSubBel[2] := 0;  FSubName[2] := '尺码表看不懂'; FSubClr[2] := RGB(150, 180, 218);
  FSubBel[3] := 1;  FSubName[3] := '起球';         FSubClr[3] := RGB(222, 142, 120);
  FSubBel[4] := 1;  FSubName[4] := '掉色';         FSubClr[4] := RGB(202, 110, 92);
  FSubBel[5] := 1;  FSubName[5] := '缝线开裂';     FSubClr[5] := RGB(232, 164, 142);
  FSubBel[6] := 1;  FSubName[6] := '面料手感';     FSubClr[6] := RGB(214, 128, 108);
  FSubBel[7] := 2;  FSubName[7] := '颜色差异';     FSubClr[7] := RGB(228, 192, 108);
  FSubBel[8] := 2;  FSubName[8] := '版型差异';     FSubClr[8] := RGB(212, 174, 88);
  FSubBel[9] := 2;  FSubName[9] := '面料厚度';     FSubClr[9] := RGB(236, 204, 130);
  FSubBel[10] := 3; FSubName[10] := '包装破损';    FSubClr[10] := RGB(154, 164, 186);
  FSubBel[11] := 3; FSubName[11] := '压皱';        FSubClr[11] := RGB(130, 142, 166);
  FSubBel[12] := 4; FSubName[12] := '不喜欢';      FSubClr[12] := RGB(172, 172, 174);
  FSubBel[13] := 4; FSubName[13] := '买重了';      FSubClr[13] := RGB(146, 146, 148);

  // ① 现状：月退 3360 件
  FSubCnt[0, 0] := 620; FSubCnt[0, 1] := 560; FSubCnt[0, 2] := 240;
  FSubCnt[0, 3] := 260; FSubCnt[0, 4] := 210; FSubCnt[0, 5] := 180; FSubCnt[0, 6] := 130;
  FSubCnt[0, 7] := 280; FSubCnt[0, 8] := 210; FSubCnt[0, 9] := 130;
  FSubCnt[0, 10] := 180; FSubCnt[0, 11] := 140;
  FSubCnt[0, 12] := 140; FSubCnt[0, 13] := 80;

  // ② 重拍详情页 + 重做尺码表
  FSubCnt[1, 0] := 600; FSubCnt[1, 1] := 540; FSubCnt[1, 2] := 100;
  FSubCnt[1, 3] := 240; FSubCnt[1, 4] := 190; FSubCnt[1, 5] := 170; FSubCnt[1, 6] := 120;
  FSubCnt[1, 7] := 140; FSubCnt[1, 8] := 100; FSubCnt[1, 9] := 60;
  FSubCnt[1, 10] := 170; FSubCnt[1, 11] := 130;
  FSubCnt[1, 12] := 130; FSubCnt[1, 13] := 70;

  // ③ 详情页 + 尺码助手 + 质检加严 + 包装改进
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
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('%s  ·  月退 %d 件 / 卖出 %d 件 = %.1f%%  ·  退货成本 %s  ·  月净毛利 %s',
    [PlanName(FPlan), FTot[FPlan], MONTH_QTY, FRate[FPlan], WanStr(FCost[FPlan]), WanStr(FProfit[FPlan])]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(10, 25, '旭日图：中心是全部退货，第一环五个原因，第二环各原因下的具体理由；扇区角度就是件数。');

  DrawSun(cv);
  DrawLegend(cv);
  DrawBars(cv);
  DrawVerdict(cv);

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

procedure TLayaReturnForm.DrawSun(const cv: TCanvas);
var
  i, k: Integer;
  tot: Double;
  a, a0, a1, span, sa: Double;
  secTot: array[0..NSec-1] of Integer;
  subA0: array[0..NSub-1] of Double;
  subA1: array[0..NSub-1] of Double;
  px, py: Integer;
  rr: Double;
begin
  tot := 0;
  for i := 0 to NSub - 1 do tot := tot + FSubCnt[FPlan, i];
  if tot <= 0 then Exit;

  for k := 0 to NSec - 1 do secTot[k] := 0;
  for i := 0 to NSub - 1 do
    secTot[FSubBel[i]] := secTot[FSubBel[i]] + FSubCnt[FPlan, i];

  // 起始角
  a := -Pi / 2;
  for k := 0 to NSec - 1 do
    begin
      span := secTot[k] / tot * 2 * Pi;
      a0 := a;
      a1 := a + span;

      // 第一环
      RingSector(cv, CXS, CYS, R_IN, R_1, a0, a1, FSecClr[k]);

      // 大类名
      sa := (a0 + a1) / 2;
      rr := (R_IN + R_1) / 2;
      px := Round(CXS + rr * Cos(sa));
      py := Round(CYS - rr * Sin(sa));
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := clWhite;
      cv.Brush.Style := bsClear;
      cv.TextOut(px - 24, py - 7, FSecName[k]);

      // 第二环：本类下的细项
      subA0[k] := a0;
      a := a0;
      for i := 0 to NSub - 1 do
        if FSubBel[i] = k then
          begin
            span := FSubCnt[FPlan, i] / tot * 2 * Pi;
            RingSector(cv, CXS, CYS, R_1, R_2, a, a + span, FSubClr[i]);
            subA0[i] := a;
            subA1[i] := a + span;

            if span > 0.16 then
              begin
                sa := a + span / 2;
                rr := (R_1 + R_2) / 2;
                px := Round(CXS + rr * Cos(sa));
                py := Round(CYS - rr * Sin(sa));
                cv.Font.Size := 7;
                cv.Font.Style := [];
                cv.Font.Color := RGB(60, 64, 72);
                cv.TextOut(px - 10, py - 6, Format('%d', [FSubCnt[FPlan, i]]));
              end;
            a := a + span;
          end;
      a := a1;
    end;

  // 中心圆
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(52, 56, 66);
  cv.Pen.Color := clWhite;
  cv.Ellipse(CXS - R_IN, CYS - R_IN, CXS + R_IN, CYS + R_IN);

  cv.Font.Size := 7;
  cv.Font.Color := RGB(200, 204, 212);
  cv.Brush.Style := bsClear;
  cv.TextOut(CXS - 16, CYS - 26, '退货');

  cv.Font.Size := 11;
  cv.Font.Style := [fsBold];
  cv.Font.Color := clWhite;
  cv.TextOut(CXS - 22, CYS - 14, Format('%d', [FTot[FPlan]]));

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(220, 160, 150);
  cv.TextOut(CXS - 16, CYS + 6, Format('%.1f%%', [FRate[FPlan]]));

end;

procedure TLayaReturnForm.DrawLegend(const cv: TCanvas);
var
  k, i, y: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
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
      cv.Font.Color := RGB(64, 68, 76);
      cv.TextOut(442, y, FSecName[k]);
      cv.Font.Style := [];
      cv.Font.Color := RGB(120, 124, 132);
      cv.TextOut(442, y + 12, Format('%d 件 · %.0f%%', [SecCntOf(k), SecPctOf(k)]));
      y := y + 30;
    end;

  cv.Font.Size := 8;
  cv.Font.Color := RGB(150, 154, 160);
  cv.TextOut(424, y + 6, '第二环 = 具体理由');
  cv.TextOut(424, y + 22, '内圈数字 = 件数');
end;

procedure TLayaReturnForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 448, '三种打法：退货率（条越短越好，红线 18%）');

  for m := 0 to 2 do
    begin
      y0 := 464 + m * 22;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 2, PlanName(m));

      w := Round(FRate[m] / 30 * 240);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(196, y0, 196 + w, y0 + 17));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      cv.TextOut(196 + w + 6, y0 + 2, Format('%.1f%%   ·   净毛利 %s   ·   投入 %s',
        [FRate[m], WanStr(FProfit[m]), WanStr(FSpend[m])]));
    end;

  cv.Pen.Color := RGB(214, 108, 96);
  y0 := Round(196 + 18 / 30 * 240);
  cv.MoveTo(y0, 460);
  cv.LineTo(y0, 526);
end;

procedure TLayaReturnForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := $00686868;
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(10, 530, Format('结论：一月退 %d 件、赔 %s；最宽的是“尺码不合适”（%.0f%%），老板却以为是质量问题。',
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

procedure TLayaReturnForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.1f%%', [FRate[m]]);
  lblV2.Caption := WanStr(FProfit[m]);
  lblV3.Caption := Format('%d 件', [FTot[m]]);
  lblV4.Caption := WanStr(FSpend[m]);

  if FRate[m] <= 18 then lblV1.Font.Color := RGB(38, 120, 84)
  else lblV1.Font.Color := RGB(186, 62, 56);
  if FProfit[m] >= 750000 then lblV2.Font.Color := RGB(38, 120, 84)
  else lblV2.Font.Color := RGB(186, 62, 56);

  lblRule.Caption :=
    '这家店' + sLineBreak +
    '· 女装，月销 1.2 万件' + sLineBreak +
    '· 单价 199，毛利率 45%' + sLineBreak +
    '· 退一件赔 42 元' + sLineBreak + sLineBreak +
    '判据' + sLineBreak +
    '· 退货率 ≤18%' + sLineBreak +
    '· 月净毛利 ≥75 万' + sLineBreak + sLineBreak +
    '为什么先看结构' + sLineBreak +
    '· 笼统"抓质量"只能动 23%' + sLineBreak +
    '· 尺码占 42%，先动它' + sLineBreak +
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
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
    if FLog <> nil then FLog.Write_('EXCEPTION  : ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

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
  FRunner.Start(AttachWork, AttachDone);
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
    'and too small, plus 240 items where customers simply could not read the size chart); quality ' +
    'problems account for %d items (pilling, colour fading, seam splitting, fabric feel); items ' +
    'that did not match the description account for %d items (colour difference, cut difference, ' +
    'fabric thickness); shipping damage accounts for %d items (crushed packaging, creases); ' +
    'and personal taste accounts for %d items. ' +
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

  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'page' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 退货 %.1f%%，净毛利 %s（达标 %d）',
    [FKey, FRate[mi], WanStr(FProfit[mi]), Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种打法…）';
  TLayaBusy.Show(Self, '正在算三层…', '五个原因 × 十四项 × 三种打法');
  FRunner.Start(AdviceWork, AdviceDone);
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
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机：' + FKey;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不一致 —— 由老板最后定';

  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'page' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaReturnForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
  LogLine(Format('plan      : %s → 退货 %.1f%%，净毛利 %s', [PlanName(FPlan), FRate[FPlan], WanStr(FProfit[FPlan])]));
end;

procedure TLayaReturnForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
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
        Render;
        UpdateKpi;
        SaveStatsCsv;
        FChart.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_chart.png');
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

procedure TLayaReturnForm.FormCreate(Sender: TObject);
begin
  Application.OnException := AppException;
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FPlan := 2;
  FKey := 'full';

  Caption := '每卖 100 件退 28 件，退在哪一层（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetupData;
  Compute;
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

  LogLine(Format('start     : ①%.1f%% / ②%.1f%% / ③%.1f%%（本机 %s）',
    [FRate[0], FRate[1], FRate[2], FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaReturnForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaReturnForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaReturnForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 112;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8;
      Caption := '每卖 100 件退 28 件，退在哪一层';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 54; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：女装店月销 1.2 万件，退货率 28%。老板只看得到"退货多"这一个数，看不到它下面的结构 ——' +
        '退货不是五个原因摞起来的一条数，是五条岔路，每条岔路下面还有具体理由。' +
        '笼统地"抓质量"，钱会花在只占 23% 的那个洞里，而真正最大的"尺码不合适"纹丝不动。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种打法间切 → ② 【连接服务】 → ③ 【让 laya 判】该不该三环一起动';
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
      Parent := Self; Left := 10; Top := 112; Width := 716; Height := 602;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3;
      Caption := '旭日图（中心=全部退货，一环=原因，二环=具体理由）/ 三种打法 / 结论';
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
      Parent := Self; Left := 738; Top := 112; Width := 312; Height := 604;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '退货率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '月净毛利'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '月退件数'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 74; Caption := '一次性投入'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 176; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnPlan := TButton.Create(Self);
  with btnPlan do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 274; Height := 28;
      Caption := '换方案'; OnClick := btnPlanClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 164; Width := 274; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;

  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 200; Width := 274; Height := 28;
      Caption := '让 laya 判：该不该三环一起动'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 236; Width := 280; Height := 92;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 336; Width := 280; Height := 260;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070; Caption := '';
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
end;

procedure TLayaReturnForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 340;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaReturnForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.

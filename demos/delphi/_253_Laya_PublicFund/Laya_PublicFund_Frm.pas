unit Laya_PublicFund_Frm;
// ============================================================================
//  _253_Laya_PublicFund - 小区公共收益：69 万广告费哪去了
//
//  行业痛点：电梯里的广告、门口的快递柜、小区里的场地租赁、地面停车费、
//  楼顶的通信基站 —— 一年 69 万。这笔钱按民法典 282 条是业主共有的。
//  物业每年贴一张纸：收入 69 万，管理费 30%，维修 12 万，保洁 8 万，
//  活动 3 万，税 4 万，返还业主 21.3 万。看着有借有贷，可合同写的是 20%，
//  维修那 12 万里有 5 万没有发票也没有业主表决。
//  这台把一年的钱画成一张桑基图：左边五个来源、中间一个池、右边六项去向，
//  带宽就是金额。哪一条被悄悄加宽、哪一条是空的，一眼就看出来。
//
//  三档合同：20%（现行）/ 30%（老合同）/ 15%（业委会新谈）
//  判据：缺口 ≥5 万走审计追讨；<5 万协商补正就够了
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

  NIN  = 5;
  NOUT = 6;
  HOUSE = 288;          // 6 栋 × 4 单元 × 6 层 × 2 户
  AREA  = 95.0;         // 户均建筑面积
  ACTUALRATE = 0.30;    // 物业实际提取
  REPAIRBOOK = 12.0;    // 账面维修
  NORECEIPT  = 5.0;     // 其中无票、无表决

  CHASE = 5.0;          // 缺口 5 万以上走审计

  TOPY = 62;
  BOTY = 362;           // 桑基图纵向 62..362，共 300 px
  LX0 = 80;  LX1 = 106; // 左节点
  PX0 = 300; PX1 = 326; // 中池
  RX0 = 540; RX1 = 566; // 右节点

type
  TLayaPublicFundForm = class(TForm)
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

    FIN: array[0..NIN - 1] of Double;
    FOut: array[0..NOUT - 1] of Double;
    FRate: array[0..2] of Double;
    FRateIdx: Integer;
    FReceipt: Boolean;

    FTotal: Double;
    FMgrActual: Double;
    FMgrShould: Double;
    FReturnBook: Double;
    FReturnShould: Double;
    FGap: Double;
    FPerShould, FPerActual: Double;
    FKey: string;

    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnRate, btnReceipt, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  RateName(const i: Integer): string;
    function  KeyOf(const i: Integer): string;
    function  VerdictText: string;
    procedure Band(const cv: TCanvas; const x0, x1, y0a, y0b, y1a, y1b: Integer; const col: TColor);
    procedure Render;
    procedure DrawSankey(const cv: TCanvas);
    procedure DrawPerHouse(const cv: TCanvas);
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
    procedure btnRateClick(Sender: TObject);
    procedure btnReceiptClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaPublicFundForm: TLayaPublicFundForm;

implementation

{$R *.dfm}

const
  INAME: array[0..NIN - 1] of string = (
    '电梯广告', '快递柜', '场地租赁', '公共停车', '通信基站');
  ONAME: array[0..NOUT - 1] of string = (
    '物业费', '维修', '保洁绿化', '业主活动', '税费', '返还业主');

procedure TLayaPublicFundForm.SetupData;
begin
  FIN[0] := 18.0;  // 电梯 36 部 × 2 面 × 2500/年
  FIN[1] := 12.0;  // 快递柜 8 组 + 自助售卖
  FIN[2] := 9.0;   // 临时摊位、婚庆、装修进场
  FIN[3] := 24.0;  // 地面 120 个车位 × 2000/年
  FIN[4] := 6.0;   // 楼顶基站 2 家 + 宽带入场

  FRate[0] := 0.20;
  FRate[1] := 0.30;
  FRate[2] := 0.15;
end;

procedure TLayaPublicFundForm.Compute;
var
  i: Integer;
  okRepair, bookOut: Double;
begin
  FTotal := 0;
  for i := 0 to NIN - 1 do FTotal := FTotal + FIN[i];

  FMgrActual := FTotal * ACTUALRATE;
  FMgrShould := FTotal * FRate[FRateIdx];

  // 账面：管理费 + 维修 12 + 保洁 8 + 活动 3 + 税 4
  bookOut := FMgrActual + REPAIRBOOK + 8.0 + 3.0 + 4.0;
  FReturnBook := FTotal - bookOut;

  // 合规：维修里 5 万无票无表决，补不补票决定它算不算
  okRepair := REPAIRBOOK - NORECEIPT;
  if FReceipt then okRepair := REPAIRBOOK;
  FReturnShould := FTotal - FMgrShould - (okRepair + 8.0 + 3.0 + 4.0);

  FGap := FReturnShould - FReturnBook;
  if FGap < 0 then FGap := 0;

  FOut[0] := FMgrActual;
  FOut[1] := REPAIRBOOK;
  FOut[2] := 8.0;
  FOut[3] := 3.0;
  FOut[4] := 4.0;
  FOut[5] := FReturnBook;

  FPerShould := FReturnShould * 10000 / HOUSE;
  FPerActual := FReturnBook * 10000 / HOUSE;

  PickLocal;
end;

procedure TLayaPublicFundForm.PickLocal;
begin
  if FGap >= CHASE then FKey := 'chase'
  else if FGap >= 0.5 then FKey := 'settle'
  else FKey := 'drop';
end;

function TLayaPublicFundForm.RateName(const i: Integer): string;
begin
  case i of
    1: Result := '合同 30%';
    2: Result := '新谈 15%';
  else
    Result := '合同 20%';
  end;
end;

function TLayaPublicFundForm.KeyOf(const i: Integer): string;
begin
  if FGap >= CHASE then
    Result := 'chase@' + IntToStr(i) + '@' + IfThen(FReceipt, 'rc', 'no')
  else
    Result := 'settle@' + IntToStr(i) + '@' + IfThen(FReceipt, 'rc', 'no');
end;

function TLayaPublicFundForm.VerdictText: string;
begin
  if FGap >= CHASE then
    Result := Format('账上有 %.1f 万说不清 —— 够立案的线，该请审计', [FGap])
  else if FGap >= 0.5 then
    Result := Format('差 %.1f 万 —— 不到 5 万，发函让它补正就行，不必撕破脸', [FGap])
  else
    Result := '账对得上 —— 一分不差，签字公示即可';
end;

{ ---------------------------------------------------------------- 桑基 --- }

procedure TLayaPublicFundForm.Band(const cv: TCanvas; const x0, x1, y0a, y0b, y1a, y1b: Integer; const col: TColor);
var
  i, n, cx: Integer;
  t, mt, xa, ya: Double;
  pts: array[0..33] of TPoint;
begin
  n := 14;
  cx := (x0 + x1) div 2;

  for i := 0 to n do
    begin
      t := i / n;
      mt := 1 - t;
      xa := mt * mt * mt * x0 + 3 * mt * mt * t * cx + 3 * mt * t * t * cx + t * t * t * x1;
      ya := (mt * mt * mt + 3 * mt * mt * t) * y0a + (3 * mt * t * t + t * t * t) * y1a;
      pts[i] := Point(Round(xa), Round(ya));
    end;
  for i := 0 to n do
    begin
      t := 1 - i / n;
      mt := 1 - t;
      xa := mt * mt * mt * x0 + 3 * mt * mt * t * cx + 3 * mt * t * t * cx + t * t * t * x1;
      ya := (mt * mt * mt + 3 * mt * mt * t) * y0b + (3 * mt * t * t + t * t * t) * y1b;
      pts[n + 1 + i] := Point(Round(xa), Round(ya));
    end;

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := col;
  cv.Pen.Color := col;
  cv.Polygon(Slice(pts, 2 * n + 1));
  cv.Brush.Style := bsClear;
end;

procedure TLayaPublicFundForm.DrawSankey(const cv: TCanvas);
var
  i, ly, py, ry, h, h2, hh: Integer;
  k, k2: Double;
  over: Double;
  s: string;
begin
  k := (BOTY - TOPY - (NIN - 1) * 8) / FTotal;
  k2 := (BOTY - TOPY - (NOUT - 1) * 6) / FTotal;

  // ---- 左：五个收入源 ----
  ly := TOPY;
  for i := 0 to NIN - 1 do
    begin
      h := Round(FIN[i] * k);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(120, 152, 188);
      cv.FillRect(Rect(LX0, ly, LX1, ly + h));
      cv.Brush.Style := bsClear;
      cv.Pen.Color := RGB(96, 126, 160);
      cv.Pen.Width := 1;
      cv.Rectangle(LX0, ly, LX1, ly + h);

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := RGB(60, 66, 76);
      cv.Brush.Style := bsClear;
      s := INAME[i] + ' ' + Format('%.1f', [FIN[i]]);
      cv.TextOut(LX0 - 6 - cv.TextWidth(s), ly + h div 2 - 6, s);

      ly := ly + h + 8;
    end;

  // ---- 中：公共收益池 ----
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(74, 104, 146);
  cv.FillRect(Rect(PX0, TOPY, PX1, BOTY));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := RGB(56, 82, 118);
  cv.Rectangle(PX0, TOPY, PX1, BOTY);

  // ---- 带 1：收入 → 池 ----
  py := TOPY;
  ly := TOPY;
  for i := 0 to NIN - 1 do
    begin
      h := Round(FIN[i] * k);
      Band(cv, LX1, PX0, ly, ly + h, py, py + h, RGB(160, 186, 214));
      ly := ly + h + 8;
      py := py + h;
    end;

  // ---- 右：六项去向 ----
  py := TOPY;
  ry := TOPY;
  for i := 0 to NOUT - 1 do
    begin
      h := Round(FOut[i] * k2);
      h2 := Round(FOut[i] * k2);

      if i = 0 then
        begin
          // 物业费：合同内灰、超出部分红
          hh := Round(FMgrShould * k2);
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := RGB(158, 160, 168);
          cv.FillRect(Rect(RX0, ry, RX1, ry + hh));
          if h > hh then
            begin
              cv.Brush.Color := RGB(206, 88, 80);
              cv.FillRect(Rect(RX0, ry + hh, RX1, ry + h));
            end;
        end
      else if i = 1 then
        begin
          // 维修：有票部分灰、无票部分红
          hh := Round((REPAIRBOOK - NORECEIPT + IfThen(FReceipt, NORECEIPT, 0)) * k2);
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := RGB(180, 172, 158);
          cv.FillRect(Rect(RX0, ry, RX1, ry + h));
          if (not FReceipt) then
            begin
              cv.Brush.Color := RGB(206, 88, 80);
              cv.FillRect(Rect(RX0, ry + hh, RX1, ry + h));
            end;
        end
      else
        begin
          cv.Brush.Style := bsSolid;
          if i = NOUT - 1 then cv.Brush.Color := RGB(96, 150, 122)
          else cv.Brush.Color := RGB(196, 186, 168);
          cv.FillRect(Rect(RX0, ry, RX1, ry + h));
        end;

      cv.Brush.Style := bsClear;
      cv.Pen.Color := RGB(214, 208, 198);
      cv.Pen.Width := 1;
      cv.Rectangle(RX0, ry, RX1, ry + h);

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := RGB(60, 66, 76);
      if i = NOUT - 1 then cv.Font.Style := [fsBold];
      cv.Brush.Style := bsClear;
      cv.TextOut(570, ry + h div 2 - 6, ONAME[i] + ' ' + Format('%.1f', [FOut[i]]));

      // 池 → 右
      Band(cv, PX1, RX0, py, py + h, ry, ry + h, RGB(202, 192, 174));
      py := py + h;
      ry := ry + h + 6;
    end;

  // ---- 标注 ----
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(52, 70, 96);
  cv.Brush.Style := bsClear;
  s := Format('公共收益池 %.1f 万', [FTotal]);
  cv.TextOut((PX0 + PX1) div 2 - cv.TextWidth(s) div 2, 42, s);

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(150, 154, 160);
  cv.TextOut(2, TOPY - 14, '收入来源（万元/年）');
  cv.TextOut(568, TOPY - 14, '去向（万元/年）');

  // 红块标注
  over := FMgrActual - FMgrShould;
  if over > 0.01 then
    begin
      cv.Font.Size := 7;
      cv.Font.Color := RGB(186, 62, 56);
      cv.Brush.Style := bsClear;
      cv.TextOut(200, 368, Format('红色 = 账上说不清的钱：超出合同多提 %.1f 万 + 无票维修 %.1f 万', [over, IfThen(FReceipt, 0.0, NORECEIPT)]));
    end;
end;

procedure TLayaPublicFundForm.DrawPerHouse(const cv: TCanvas);
var
  w1, w2: Integer;
begin
  // 两条对比条
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 380, Format('应返还 %.1f 万', [FReturnShould]));
  cv.TextOut(10, 400, Format('实报 %.1f 万', [FReturnBook]));

  w1 := Round(FReturnShould / 40.0 * 330);
  w2 := Round(FReturnBook / 40.0 * 330);

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(120, 176, 146);
  cv.FillRect(Rect(120, 381, 120 + w1, 393));
  cv.Brush.Color := RGB(198, 200, 206);
  cv.FillRect(Rect(120, 401, 120 + w2, 413));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(38, 108, 74);
  cv.Brush.Style := bsClear;
  cv.TextOut(126 + w1, 380, Format('每户 %.0f 元', [FPerShould]));
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(126 + w2, 400, Format('每户 %.0f 元', [FPerActual]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  if FGap >= 0.5 then cv.Font.Color := RGB(186, 62, 56)
  else cv.Font.Color := RGB(38, 120, 84);
  cv.Brush.Style := bsClear;
  if FGap >= 0.5 then
    cv.TextOut(120, 415, Format('差 %.1f 万 · 每户少 %.0f 元（%d 户，户均 %.0f ㎡）',
      [FGap, FPerShould - FPerActual, HOUSE, AREA]))
  else
    cv.TextOut(120, 415, Format('一分不差 · 每户 %.0f 元（%d 户，户均 %.0f ㎡）',
      [FPerShould, HOUSE, AREA]));
end;

procedure TLayaPublicFundForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  if FGap >= CHASE then cv.Font.Color := RGB(186, 62, 56)
  else if FGap > 0.001 then cv.Font.Color := RGB(176, 112, 32)
  else cv.Font.Color := RGB(38, 108, 74);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 438, '结论：' + VerdictText);

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(72, 76, 84);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 458, Format('这一年：电梯广告 %.1f + 快递柜 %.1f + 场地 %.1f + 停车 %.1f + 基站 %.1f = %.1f 万。',
    [FIN[0], FIN[1], FIN[2], FIN[3], FIN[4], FTotal]));

  cv.TextOut(10, 474, Format('账面：管理费 %.1f（实提 30%%）+ 维修 %.1f（含无票 %.1f）+ 保洁 8.0 + 活动 3.0 + 税 4.0，返还 %.1f 万。',
    [FMgrActual, REPAIRBOOK, IfThen(FReceipt, 0.0, NORECEIPT), FReturnBook]));

  cv.Font.Size := 8;
  cv.Font.Color := RGB(110, 114, 122);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 494, Format('三档合同：20%% 缺口 %.1f 万 / 30%% 缺口 %.1f 万 / 15%% 缺口 %.1f 万（现在是 %s，票据%s）。',
    [FTotal - FTotal * 0.20 - (REPAIRBOOK - IfThen(FReceipt, 0.0, NORECEIPT) + 15.0) - FReturnBook,
     FTotal - FTotal * 0.30 - (REPAIRBOOK - IfThen(FReceipt, 0.0, NORECEIPT) + 15.0) - FReturnBook,
     FTotal - FTotal * 0.15 - (REPAIRBOOK - IfThen(FReceipt, 0.0, NORECEIPT) + 15.0) - FReturnBook,
     RateName(FRateIdx), IfThen(FReceipt, '已补齐', '还差 5 万')]));

  cv.Font.Size := 8;
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 512, '依据：民法典 282 条 —— 利用共有部分产生的收入，扣除合理成本后属于业主共有；物业不得以"惯例"多提。');
  cv.TextOut(10, 528, '票据这一条最要命：没有发票和业主表决的支出，审计时一律不予认可 —— 补票是物业唯一能自己救自己的路。');
  cv.TextOut(10, 544, Format('判据：缺口 ≥%.0f 万走审计（律师函 + 第三方审计）；不到 %.0f 万发函补正，别为一两万撕破脸。', [CHASE, CHASE]));
end;

{ ---------------------------------------------------------------- 画面 --- }

procedure TLayaPublicFundForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  公共收益 %.1f 万，应返业主 %.1f 万、实报 %.1f 万',
    [RateName(FRateIdx), FTotal, FReturnShould, FReturnBook]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 25, Format('带宽就是金额。红色那两截是"账上说不清"的钱：超出合同多提 %.1f 万 + 无票维修 %.1f 万。',
    [FMgrActual - FMgrShould, IfThen(FReceipt, 0.0, NORECEIPT)]));

  FStage := 'sankey';
  DrawSankey(cv);
  FStage := 'perhouse';
  DrawPerHouse(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

{ ---------------------------------------------------------------- KPI --- }

procedure TLayaPublicFundForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f 万', [FReturnShould]);
  lblV2.Caption := Format('%.1f 万', [FReturnBook]);
  lblV3.Caption := Format('%.1f 万', [FGap]);
  lblV4.Caption := Format('%.0f 元', [FPerShould - FPerActual]);

  if FGap >= CHASE then lblV3.Font.Color := RGB(186, 62, 56)
  else if FGap > 0.001 then lblV3.Font.Color := RGB(176, 112, 32)
  else lblV3.Font.Color := RGB(38, 120, 84);
  lblV4.Font.Color := lblV3.Font.Color;
end;

procedure TLayaPublicFundForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('rate|%.2f', [FRate[FRateIdx]]));
    sl.Add('rate_index|' + IntToStr(FRateIdx));
    sl.Add('receipt|' + IntToStr(Ord(FReceipt)));
    sl.Add(Format('total|%.2f', [FTotal]));
    sl.Add(Format('mgr_actual|%.2f', [FMgrActual]));
    sl.Add(Format('mgr_should|%.2f', [FMgrShould]));
    sl.Add(Format('return_book|%.2f', [FReturnBook]));
    sl.Add(Format('return_should|%.2f', [FReturnShould]));
    sl.Add(Format('gap|%.2f', [FGap]));
    sl.Add(Format('per_should|%.1f', [FPerShould]));
    sl.Add(Format('per_actual|%.1f', [FPerActual]));
    for i := 0 to NIN - 1 do
      sl.Add(Format('in_%d|%.2f', [i, FIN[i]]));
    for i := 0 to NOUT - 1 do
      sl.Add(Format('out_%d|%.2f', [i, FOut[i]]));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaPublicFundForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaPublicFundForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ---------------------------------------------------------------- 服务 --- }

procedure TLayaPublicFundForm.AttachService;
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

procedure TLayaPublicFundForm.AttachWork;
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

procedure TLayaPublicFundForm.AttachDone;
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

procedure TLayaPublicFundForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaPublicFundForm.btnAdviceClick(Sender: TObject);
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

  state := Format(
    'A 288-flat residential compound in Chengdu. The common areas earn money: lift ' +
    'advertising, parcel lockers, temporary site rental, 120 ground parking bays and two ' +
    'rooftop telecom stations. Total income last year was %.1f ten-thousand CNY. Under the ' +
    'Civil Code the income belongs to the owners after reasonable cost. The management ' +
    'contract says the property company may keep %s of the income; the accounts however ' +
    'deducted %.0f percent. Booked expenses are repairs %.1f ten-thousand of which %.1f has ' +
    'no invoice and no owners vote, plus cleaning 8.0, owners activities 3.0 and tax 4.0. ' +
    'So the book returned %.1f ten-thousand to the owners, while a compliant calculation ' +
    'returns %.1f, leaving a gap of %.1f ten-thousand, about %.0f CNY per flat. ' +
    'Question: should the owners committee take this to an audit and a lawyer letter, or ' +
    'just send a correction notice? The committee agreed that a gap of 50 thousand CNY or ' +
    'more justifies a formal audit.',

    [FTotal,
     RateName(FRateIdx), ACTUALRATE * 100,
     REPAIRBOOK, IfThen(FReceipt, 0.0, NORECEIPT),
     FReturnBook, FReturnShould, FGap, FGap * 10000 / HOUSE]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act',
    'Pick what the owners committee should do about the gap in the common-income account.');
  LayaChoiceOption(FQuestions.O['act'], 'chase',
    'Commission an audit and send a lawyer letter - right when the gap reaches 50 thousand CNY');
  LayaChoiceOption(FQuestions.O['act'], 'settle',
    'Send a correction notice and let the property company make it good - cheaper when the gap is small');
  LayaChoiceOption(FQuestions.O['act'], 'drop',
    'Drop it and sign the public notice - only sensible when the account actually balances');

  LogLine('advice    : 本机 ' + FKey + ' → ' + VerdictText);
  lblAdvice.Caption := '（laya 正在看这笔账…）';
  TLayaBusy.Show(Self, '正在核这笔账…', '5 个来源 × 6 项去向 × 3 档合同');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaPublicFundForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaPublicFundForm.AdviceDone;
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
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));
  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '一致 —— 就这么办' + sLineBreak +
      '（点【换合同档】【票据】看别的档位）'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '模型这票不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不一致 —— 由业主大会表决';
end;

procedure TLayaPublicFundForm.btnRateClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FRateIdx := (FRateIdx + 1) mod 3;
  btnRate.Caption := RateName(FRateIdx);
  Compute;
  Render;
  UpdateKpi;
  LogLine(Format('rate      : %s → 应提 %.1f、缺口 %.1f 万、每户少 %.0f 元',
    [RateName(FRateIdx), FMgrShould, FGap, FPerShould - FPerActual]));
end;

procedure TLayaPublicFundForm.btnReceiptClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FReceipt := not FReceipt;
  if FReceipt then btnReceipt.Caption := '票据已补齐'
  else btnReceipt.Caption := '票据还差 5 万';
  Compute;
  Render;
  UpdateKpi;
  LogLine(Format('receipt   : %s → 缺口 %.1f 万（本机 %s）',
    [btnReceipt.Caption, FGap, FKey]));
end;

{ ------------------------------------------------------------------ 壳 --- }

procedure TLayaPublicFundForm.TimerTick(Sender: TObject);
var
  i: Integer;
  g: array[0..2] of Double;
  b0, b1: Boolean;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 收入 %.1f 万 = 广告%.1f 快递%.1f 场地%.1f 停车%.1f 基站%.1f',
          [FTotal, FIN[0], FIN[1], FIN[2], FIN[3], FIN[4]]));
        LogLine(Format('selftest  : 账面 管理费%.1f 维修%.1f 保洁8.0 活动3.0 税4.0 → 返还 %.1f',
          [FMgrActual, REPAIRBOOK, FReturnBook]));
        LogLine(Format('selftest  : 合同 %s → 应提 %.1f、应返 %.1f、缺口 %.1f 万、每户 %.0f 元',
          [RateName(FRateIdx), FMgrShould, FReturnShould, FGap, FPerShould]));

        // 三档合同 × 票据两态
        b0 := FReceipt;
        for i := 0 to 2 do
          begin
            FRateIdx := i;
            FReceipt := False;
            Compute;
            g[i] := FGap;
            LogLine(Format('selftest  : %s 无票 → 缺口 %.1f 万（%s）', [RateName(i), FGap, FKey]));
          end;
        for i := 0 to 2 do
          begin
            FRateIdx := i;
            FReceipt := True;
            Compute;
            LogLine(Format('selftest  : %s 补票 → 缺口 %.1f 万（%s）', [RateName(i), FGap, FKey]));
          end;

        FRateIdx := 0;
        FReceipt := b0;
        Compute;
        LogLine(Format('selftest  : 回到 %s / 票据%s → 缺口 %.1f 万、每户 %.0f 实 %.0f',
          [RateName(FRateIdx), IfThen(FReceipt, '补齐', '还差5万'), FGap, FPerShould, FPerActual]));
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

procedure TLayaPublicFundForm.FormCreate(Sender: TObject);
begin
  Application.OnException := AppException;
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FRateIdx := 0;
  FReceipt := False;
  FKey := 'chase';

  Caption := '小区公共收益 · 69 万广告费哪去了（VCL）';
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
  btnRate.Caption := RateName(FRateIdx);
  btnReceipt.Caption := '票据还差 5 万';
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';

  LogLine(Format('start     : 收入 %.1f 万 → 应返 %.1f、实报 %.1f、缺口 %.1f 万（本机 %s）',
    [FTotal, FReturnShould, FReturnBook, FGap, FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaPublicFundForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaPublicFundForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaPublicFundForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 100;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8; Caption := '小区公共收益 · 69 万广告费哪去了';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 38; AutoSize := False;
      WordWrap := True;
      Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：电梯里的广告、门口的快递柜、小区里的场地租赁、地面停车费、楼顶的基站 —— 一年 69 万，按民法典 282 条是业主共有的。' +
        '物业贴的那张纸上写着管理费 30%，可合同是 20%；维修 12 万里有 5 万既没发票也没业主表决。' +
        '这张桑基图的带宽就是金额，哪一条被悄悄加宽、哪一条是空的，一眼就看出来；右边直接算到每户该得多少。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 74; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption :=
        '操作：① 【合同 20%】按 20/30/15 循环 → ② 【票据还差 5 万】切换补没补 → ③ 【连接服务】后【让 laya 判】';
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
      Parent := Self; Left := 10; Top := 100; Width := 716; Height := 614;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3; Caption := '桑基图（左=钱从哪来 / 右=钱到哪去）/ 每户该得多少 / 结论';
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
      Parent := Self; Left := 738; Top := 100; Width := 312; Height := 616;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '应返还业主'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 19; Font.Style := [fsBold]; Font.Color := RGB(38, 120, 84); end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '账面实报'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '被截留'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '每户少拿'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnRate := TButton.Create(Self);
  with btnRate do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 130; Height := 28;
      Caption := '合同 20%'; OnClick := btnRateClick;
    end;
  btnReceipt := TButton.Create(Self);
  with btnReceipt do
    begin
      Parent := pnlRight; Left := 160; Top := 128; Width := 130; Height := 28;
      Caption := '票据还差 5 万'; OnClick := btnReceiptClick;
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
      Caption := '让 laya 判：追不追这笔账'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 236; Width := 280; Height := 90;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 326; Width := 280; Height := 286;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '这一年怎么来的' + sLineBreak +
        '· 电梯广告 18.0：36 部 × 2 面 × 2500。' + sLineBreak +
        '· 快递柜 12.0：8 组柜 + 自助售卖。' + sLineBreak +
        '· 场地租赁 9.0：临时摊位、婚庆、装修进场。' + sLineBreak +
        '· 公共停车 24.0：地面 120 位 × 2000。' + sLineBreak +
        '· 通信基站 6.0：楼顶 2 家 + 宽带入场。' + sLineBreak + sLineBreak +
        '怎么算的' + sLineBreak +
        '· 应返 = 总收入 - 合同比例 - 合规支出。' + sLineBreak +
        '· 无票、无业主表决的维修，审计不认。' + sLineBreak +
        '· 288 户 = 6 栋 × 4 单元 × 6 层 × 2 户。' + sLineBreak +
        '· 户均 95 ㎡，按面积摊才公平。' + sLineBreak + sLineBreak +
        '红线' + sLineBreak +
        '· 缺口 ≥5 万：审计 + 律师函。' + sLineBreak +
        '· 不到 5 万：发函补正，别撕破脸。';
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

procedure TLayaPublicFundForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaPublicFundForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.

unit _253_Laya_PublicFund_LCL_Frm;
// ============================================================================
//  _253_Laya_PublicFund - common-area income: where did the 690k go?
//
//  Lift advertising, parcel lockers, temporary site rental, 120 ground parking
//  bays, two rooftop telecom stations: 690 thousand CNY a year, which under
//  Article 282 of the Civil Code belongs to the owners after reasonable cost.
//  The property company posts: income 690, management fee 30%, repairs 120,
//  cleaning 80, owners activities 30, tax 40, returned to owners 213. But the
//  contract says 20%, and 50 thousand of the repairs has neither an invoice nor
//  an owners vote.
//
//  The chart is a Sankey: five sources on the left, one pool in the middle, six
//  destinations on the right, band width = money. Whichever band was quietly
//  widened shows up immediately.
//
//  Contract tiers: 20% (current) / 30% (old) / 15% (newly negotiated)
//  Rule: gap >= 50 thousand -> audit and a lawyer letter; below -> correction notice
//
//  Port notes:
//    * Slice() does not exist in FPC; the polygon is built into a dynamic array;
//    * IfThen(Boolean, Double, Double) clashes with the integer overload, so a
//      local DIf() keeps the arithmetic in Double;
//    * RGB() -> MakeRGB(), and TextWidth() is used before positioning labels, so
//      the font must be set before the measurement, exactly as the original does.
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

  NIN  = 5;
  NOUT = 6;
  HOUSE = 288;          // 6 blocks x 4 units x 6 floors x 2 flats
  AREA  = 95.0;         // square metres per flat
  ACTUALRATE = 0.30;    // what the property company actually took
  REPAIRBOOK = 12.0;    // booked repairs
  NORECEIPT  = 5.0;     // of which no invoice, no vote

  CHASE = 5.0;          // gap of 50 thousand or more -> audit

  TOPY = 62;
  BOTY = 362;           // the Sankey occupies y 62..362
  LX0 = 80;  LX1 = 106;
  PX0 = 300; PX1 = 326;
  RX0 = 540; RX1 = 566;

type
  TLayaPublicFundForm = class(TForm)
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
    btnRate: TButton;
    btnReceipt: TButton;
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
    procedure btnRateClick(Sender: TObject);
    procedure btnReceiptClick(Sender: TObject);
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

    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  RateName(const i: Integer): string;
    function  VerdictText: string;
    procedure Band(const cv: TCanvas; const x0, x1, y0a, y0b, y1a, y1b: Integer; const col: TColor);
    procedure Render;
    procedure DrawSankey(const cv: TCanvas);
    procedure DrawPerHouse(const cv: TCanvas);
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
  LayaPublicFundForm: TLayaPublicFundForm;

implementation

{$R *.lfm}

const
  INAME: array[0..NIN - 1] of string = (
    '电梯广告', '快递柜', '场地租赁', '公共停车', '通信基站');
  ONAME: array[0..NOUT - 1] of string = (
    '物业费', '维修', '保洁绿化', '业主活动', '税费', '返还业主');

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

// Double-valued IfThen: FPC's RTL overloads pick Integer here and widen silently.
function DIf(const c: Boolean; const a, b: Double): Double;
begin
  if c then Result := a else Result := b;
end;

// String-valued IfThen, kept local so the Math overloads cannot win the match.
function StIf(const c: Boolean; const a, b: string): string;
begin
  if c then Result := a else Result := b;
end;

procedure TLayaPublicFundForm.SetupData;
begin
  FIN[0] := 18.0;  // 36 lifts x 2 faces x 2500 a year
  FIN[1] := 12.0;  // 8 locker banks plus vending
  FIN[2] := 9.0;   // stalls, weddings, fit-out access
  FIN[3] := 24.0;  // 120 ground bays x 2000
  FIN[4] := 6.0;   // 2 rooftop stations plus broadband entry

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

  // the books: management fee + repairs 12 + cleaning 8 + activities 3 + tax 4
  bookOut := FMgrActual + REPAIRBOOK + 8.0 + 3.0 + 4.0;
  FReturnBook := FTotal - bookOut;

  // compliant: 50 thousand of the repairs has no invoice and no vote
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

function TLayaPublicFundForm.VerdictText: string;
begin
  if FGap >= CHASE then
    Result := Format('账上有 %.1f 万说不清 —— 够立案的线，该请审计', [FGap])
  else if FGap >= 0.5 then
    Result := Format('差 %.1f 万 —— 不到 5 万，发函让它补正就行，不必撕破脸', [FGap])
  else
    Result := '账对得上 —— 一分不差，签字公示即可';
end;

{ ------------------------------------------------------------------ sankey --- }

procedure TLayaPublicFundForm.Band(const cv: TCanvas; const x0, x1, y0a, y0b, y1a, y1b: Integer; const col: TColor);
const
  NSEG = 14;
var
  i, cx, cnt: Integer;
  t, mt, xa, ya: Double;
  pts: array[0..33] of TPoint;
  poly: array of TPoint;
begin
  cx := (x0 + x1) div 2;

  for i := 0 to NSEG do
    begin
      t := i / NSEG;
      mt := 1 - t;
      xa := mt * mt * mt * x0 + 3 * mt * mt * t * cx + 3 * mt * t * t * cx + t * t * t * x1;
      ya := (mt * mt * mt + 3 * mt * mt * t) * y0a + (3 * mt * t * t + t * t * t) * y1a;
      pts[i] := Point(Round(xa), Round(ya));
    end;
  for i := 0 to NSEG do
    begin
      t := 1 - i / NSEG;
      mt := 1 - t;
      xa := mt * mt * mt * x0 + 3 * mt * mt * t * cx + 3 * mt * t * t * cx + t * t * t * x1;
      ya := (mt * mt * mt + 3 * mt * mt * t) * y0b + (3 * mt * t * t + t * t * t) * y1b;
      pts[NSEG + 1 + i] := Point(Round(xa), Round(ya));
    end;

  // the original passed Slice(pts, 2*NSEG+1), i.e. 29 of the 30 computed points;
  // keep the same count so the silhouette is pixel-identical
  cnt := 2 * NSEG + 1;
  SetLength(poly, cnt);
  for i := 0 to cnt - 1 do poly[i] := pts[i];

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := col;
  cv.Pen.Color := col;
  cv.Polygon(poly);
  cv.Brush.Style := bsClear;
end;

procedure TLayaPublicFundForm.DrawSankey(const cv: TCanvas);
var
  i, ly, py, ry, h, h2, hh: Integer;
  k, k2, over: Double;
  s: string;
begin
  k := (BOTY - TOPY - (NIN - 1) * 8) / FTotal;
  k2 := (BOTY - TOPY - (NOUT - 1) * 6) / FTotal;

  // left: the five income sources
  ly := TOPY;
  for i := 0 to NIN - 1 do
    begin
      h := Round(FIN[i] * k);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(120, 152, 188);
      cv.FillRect(Rect(LX0, ly, LX1, ly + h));
      cv.Brush.Style := bsClear;
      cv.Pen.Color := MakeRGB(96, 126, 160);
      cv.Pen.Width := 1;
      cv.Rectangle(LX0, ly, LX1, ly + h);

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(60, 66, 76);
      cv.Brush.Style := bsClear;
      s := INAME[i] + ' ' + Format('%.1f', [FIN[i]]);
      cv.TextOut(LX0 - 6 - cv.TextWidth(s), ly + h div 2 - 6, s);

      ly := ly + h + 8;
    end;

  // middle: the common-income pool
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(74, 104, 146);
  cv.FillRect(Rect(PX0, TOPY, PX1, BOTY));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := MakeRGB(56, 82, 118);
  cv.Rectangle(PX0, TOPY, PX1, BOTY);

  // bands: sources -> pool
  py := TOPY;
  ly := TOPY;
  for i := 0 to NIN - 1 do
    begin
      h := Round(FIN[i] * k);
      Band(cv, LX1, PX0, ly, ly + h, py, py + h, MakeRGB(160, 186, 214));
      ly := ly + h + 8;
      py := py + h;
    end;

  // right: the six destinations
  py := TOPY;
  ry := TOPY;
  for i := 0 to NOUT - 1 do
    begin
      h := Round(FOut[i] * k2);
      h2 := Round(FOut[i] * k2);

      if i = 0 then
        begin
          // management fee: grey within the contract, red beyond it
          hh := Round(FMgrShould * k2);
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := MakeRGB(158, 160, 168);
          cv.FillRect(Rect(RX0, ry, RX1, ry + hh));
          if h > hh then
            begin
              cv.Brush.Color := MakeRGB(206, 88, 80);
              cv.FillRect(Rect(RX0, ry + hh, RX1, ry + h));
            end;
        end
      else if i = 1 then
        begin
          // repairs: invoiced part grey, un-invoiced part red
          hh := Round((REPAIRBOOK - NORECEIPT + DIf(FReceipt, NORECEIPT, 0)) * k2);
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := MakeRGB(180, 172, 158);
          cv.FillRect(Rect(RX0, ry, RX1, ry + h));
          if not FReceipt then
            begin
              cv.Brush.Color := MakeRGB(206, 88, 80);
              cv.FillRect(Rect(RX0, ry + hh, RX1, ry + h));
            end;
        end
      else
        begin
          cv.Brush.Style := bsSolid;
          if i = NOUT - 1 then cv.Brush.Color := MakeRGB(96, 150, 122)
          else cv.Brush.Color := MakeRGB(196, 186, 168);
          cv.FillRect(Rect(RX0, ry, RX1, ry + h));
        end;

      cv.Brush.Style := bsClear;
      cv.Pen.Color := MakeRGB(214, 208, 198);
      cv.Pen.Width := 1;
      cv.Rectangle(RX0, ry, RX1, ry + h);

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(60, 66, 76);
      if i = NOUT - 1 then cv.Font.Style := [fsBold];
      cv.Brush.Style := bsClear;
      cv.TextOut(570, ry + h div 2 - 6, ONAME[i] + ' ' + Format('%.1f', [FOut[i]]));

      // pool -> right
      Band(cv, PX1, RX0, py, py + h, ry, ry + h, MakeRGB(202, 192, 174));
      py := py + h;
      ry := ry + h + 6;
    end;

  // captions
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(52, 70, 96);
  cv.Brush.Style := bsClear;
  s := Format('公共收益池 %.1f 万', [FTotal]);
  cv.TextOut((PX0 + PX1) div 2 - cv.TextWidth(s) div 2, 42, s);

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(150, 154, 160);
  cv.TextOut(2, TOPY - 14, '收入来源（万元/年）');
  cv.TextOut(568, TOPY - 14, '去向（万元/年）');

  over := FMgrActual - FMgrShould;
  if over > 0.01 then
    begin
      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(186, 62, 56);
      cv.Brush.Style := bsClear;
      cv.TextOut(200, 368, Format('红色 = 账上说不清的钱：超出合同多提 %.1f 万 + 无票维修 %.1f 万',
        [over, DIf(FReceipt, 0.0, NORECEIPT)]));
    end;
end;

procedure TLayaPublicFundForm.DrawPerHouse(const cv: TCanvas);
var
  w1, w2: Integer;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 380, Format('应返还 %.1f 万', [FReturnShould]));
  cv.TextOut(10, 400, Format('实报 %.1f 万', [FReturnBook]));

  w1 := Round(FReturnShould / 40.0 * 330);
  w2 := Round(FReturnBook / 40.0 * 330);

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(120, 176, 146);
  cv.FillRect(Rect(120, 381, 120 + w1, 393));
  cv.Brush.Color := MakeRGB(198, 200, 206);
  cv.FillRect(Rect(120, 401, 120 + w2, 413));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(38, 108, 74);
  cv.Brush.Style := bsClear;
  cv.TextOut(126 + w1, 380, Format('每户 %.0f 元', [FPerShould]));
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(126 + w2, 400, Format('每户 %.0f 元', [FPerActual]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  if FGap >= 0.5 then cv.Font.Color := MakeRGB(186, 62, 56)
  else cv.Font.Color := MakeRGB(38, 120, 84);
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
  if FGap >= CHASE then cv.Font.Color := MakeRGB(186, 62, 56)
  else if FGap > 0.001 then cv.Font.Color := MakeRGB(176, 112, 32)
  else cv.Font.Color := MakeRGB(38, 108, 74);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 438, '结论：' + VerdictText);

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(72, 76, 84);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 458, Format('这一年：电梯广告 %.1f + 快递柜 %.1f + 场地 %.1f + 停车 %.1f + 基站 %.1f = %.1f 万。',
    [FIN[0], FIN[1], FIN[2], FIN[3], FIN[4], FTotal]));

  cv.TextOut(10, 474, Format('账面：管理费 %.1f（实提 30%%）+ 维修 %.1f（含无票 %.1f）+ 保洁 8.0 + 活动 3.0 + 税 4.0，返还 %.1f 万。',
    [FMgrActual, REPAIRBOOK, DIf(FReceipt, 0.0, NORECEIPT), FReturnBook]));

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 494, Format('三档合同：20%% 缺口 %.1f 万 / 30%% 缺口 %.1f 万 / 15%% 缺口 %.1f 万（现在是 %s，票据%s）。',
    [FTotal - FTotal * 0.20 - (REPAIRBOOK - DIf(FReceipt, 0.0, NORECEIPT) + 15.0) - FReturnBook,
     FTotal - FTotal * 0.30 - (REPAIRBOOK - DIf(FReceipt, 0.0, NORECEIPT) + 15.0) - FReturnBook,
     FTotal - FTotal * 0.15 - (REPAIRBOOK - DIf(FReceipt, 0.0, NORECEIPT) + 15.0) - FReturnBook,
     RateName(FRateIdx),
     StIf(FReceipt, '已补齐', '还差 5 万')]));

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 512, '依据：民法典 282 条 —— 利用共有部分产生的收入，扣除合理成本后属于业主共有；物业不得以"惯例"多提。');
  cv.TextOut(10, 528, '票据这一条最要命：没有发票和业主表决的支出，审计时一律不予认可 —— 补票是物业唯一能自己救自己的路。');
  cv.TextOut(10, 544, Format('判据：缺口 ≥%.0f 万走审计（律师函 + 第三方审计）；不到 %.0f 万发函补正，别为一两万撕破脸。',
    [CHASE, CHASE]));
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaPublicFundForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  公共收益 %.1f 万，应返业主 %.1f 万、实报 %.1f 万',
    [RateName(FRateIdx), FTotal, FReturnShould, FReturnBook]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 25, Format('带宽就是金额。红色那两截是"账上说不清"的钱：超出合同多提 %.1f 万 + 无票维修 %.1f 万。',
    [FMgrActual - FMgrShould, DIf(FReceipt, 0.0, NORECEIPT)]));

  FStage := 'sankey';
  DrawSankey(cv);
  FStage := 'perhouse';
  DrawPerHouse(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaPublicFundForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f 万', [FReturnShould]);
  lblV2.Caption := Format('%.1f 万', [FReturnBook]);
  lblV3.Caption := Format('%.1f 万', [FGap]);
  lblV4.Caption := Format('%.0f 元', [FPerShould - FPerActual]);

  if FGap >= CHASE then lblV3.Font.Color := MakeRGB(186, 62, 56)
  else if FGap > 0.001 then lblV3.Font.Color := MakeRGB(176, 112, 32)
  else lblV3.Font.Color := MakeRGB(38, 120, 84);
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaPublicFundForm.SaveScreenshot;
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

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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
     REPAIRBOOK, DIf(FReceipt, 0.0, NORECEIPT),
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
  FRunner.Start(@AdviceWork, @AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '一致 —— 就这么办' + LineEnding +
      '（点【换合同档】【票据】看别的档位）'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '模型这票不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '不一致 —— 由业主大会表决';
  SaveStatsCsv;
end;

procedure TLayaPublicFundForm.btnRateClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FRateIdx := (FRateIdx + 1) mod 3;
  btnRate.Caption := RateName(FRateIdx);
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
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
  SaveStatsCsv;
  LogLine(Format('receipt   : %s → 缺口 %.1f 万（本机 %s）',
    [btnReceipt.Caption, FGap, FKey]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaPublicFundForm.TimerTick(Sender: TObject);
var
  i: Integer;
  g: array[0..2] of Double;
  b0: Boolean;
begin
  if FRunner <> nil then FRunner.Tick;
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

        // three contract tiers x receipt state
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
        if (g[0] < 0) or (g[1] < 0) or (g[2] < 0) then
          LogLine('selftest  : note negative tier gap clamped to zero by Compute');

        FRateIdx := 0;
        FReceipt := b0;
        Compute;
        LogLine(Format('selftest  : 回到 %s / 票据%s → 缺口 %.1f 万、每户 %.0f 实 %.0f',
          [RateName(FRateIdx), StIf(FReceipt, '补齐', '还差5万'), FGap, FPerShould, FPerActual]));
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

procedure TLayaPublicFundForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FRateIdx := 0;
  FReceipt := False;
  FKey := 'chase';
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
    btnRate.Caption := RateName(FRateIdx);
    btnReceipt.Caption := '票据还差 5 万';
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

    LogLine(Format('start     : 收入 %.1f 万 → 应返 %.1f、实报 %.1f、缺口 %.1f 万（本机 %s）',
      [FTotal, FReturnShould, FReturnBook, FGap, FKey]));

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

procedure TLayaPublicFundForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaPublicFundForm.FormDestroy(Sender: TObject);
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

procedure TLayaPublicFundForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaPublicFundForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.

unit _270_Laya_Transfer_LCL_Frm;
// ============================================================================
//  _270_Laya_Transfer - six stores swapping stock, nobody can price the freight
//
//  A chain sells the same line in six stores. Store A sits on three months of
//  dead stock while store C has been out of the same item for two weeks. The fix
//  so far: shout in the chat group, and whichever store has stock sends a courier
//  or a van with a few dozen pieces. At month end the freight costs more than the
//  goods are worth, and no transfer note was ever entered, so the books do not
//  reconcile.
//
//  Visual: a chord diagram. Seven arcs (six stores plus the central warehouse),
//  every chord is one transfer. Point-to-point chaos and hub dispatch look
//  completely different at a glance.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding; chords are drawn as
//  quadratic Bezier curves, so no polygon slicing is needed.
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

  NN = 7;                      // six stores plus one central warehouse
  CXS = 236; CYS = 214;        // circle centre
  RAD = 116;                   // arc radius
  GAP = 2.2;                   // arc gap in degrees

  UNIT_PRICE = 45.0;           // price per unit
  GROSS_RATE = 0.30;           // gross margin
  FUND_RATE = 0.004;           // monthly capital cost of dead stock

type
  TLayaTransferForm = class(TForm)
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

    FName: array[0..NN-1] of string;
    FDemand: array[0..NN-1] of Double;
    FColor: array[0..NN-1] of TColor;

    // transfer matrix per plan
    FFlow: array[0..2, 0..NN-1, 0..NN-1] of Double;

    FShort: array[0..2] of Double;      // units short
    FFund: array[0..2] of Double;       // capital tied up in dead stock
    FFreight: array[0..2] of Double;    // monthly freight
    FLost: array[0..2] of Double;       // gross profit lost to shortage
    FTotal: array[0..2] of Double;      // monthly total cost
    FTrips: array[0..2] of Double;      // transfers this month
    FMove: array[0..2] of Double;       // units moved this month

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure ComputeAll;
    procedure ComputeOne(const m: Integer);
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  NegCost(const m: Integer): Double;
    function  WanStr(const V: Double): string;
    function  MoveOf(const m: Integer): Double;
    function  ArcA0(const i: Integer): Double;
    function  ArcA1(const i: Integer): Double;
    procedure Render;
    procedure DrawChord(const cv: TCanvas);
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
  LayaTransferForm: TLayaTransferForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

procedure TLayaTransferForm.SetupData;
var
  i, j, m: Integer;
begin
  FName[0] := '城东店'; FName[1] := '城西店'; FName[2] := '中心店';
  FName[3] := '城南店'; FName[4] := '城北店'; FName[5] := '新城店';
  FName[6] := '中心仓';

  FDemand[0] := 1200; FDemand[1] := 900; FDemand[2] := 1500;
  FDemand[3] := 700;  FDemand[4] := 1100; FDemand[5] := 600;
  FDemand[6] := 0;                        // the warehouse does not sell

  FColor[0] := MakeRGB(96, 138, 186);
  FColor[1] := MakeRGB(226, 158, 84);
  FColor[2] := MakeRGB(92, 158, 116);
  FColor[3] := MakeRGB(198, 110, 100);
  FColor[4] := MakeRGB(150, 120, 190);
  FColor[5] := MakeRGB(110, 170, 180);
  FColor[6] := MakeRGB(122, 126, 134);

  for m := 0 to 2 do
    for i := 0 to NN - 1 do
      for j := 0 to NN - 1 do
        FFlow[m, i, j] := 0;

  // 1. each store buys on its own: no transfers at all

  // 2. ad hoc swaps in the chat group: small lots, store to store
  FFlow[1, 0, 2] := 120;   // east -> centre
  FFlow[1, 1, 2] := 80;    // west -> centre
  FFlow[1, 3, 0] := 60;    // south -> east
  FFlow[1, 4, 2] := 100;   // north -> centre
  FFlow[1, 5, 4] := 40;    // new town -> north
  FFlow[1, 0, 4] := 50;    // east -> north
  FFlow[1, 1, 5] := 30;    // west -> new town
  FFlow[1, 3, 4] := 60;    // south -> north

  // 3. hub dispatch for routine replenishment, a little emergency left between stores
  FFlow[2, 6, 0] := 300;
  FFlow[2, 6, 1] := 220;
  FFlow[2, 6, 2] := 380;
  FFlow[2, 6, 3] := 180;
  FFlow[2, 6, 4] := 280;
  FFlow[2, 6, 5] := 160;
  FFlow[2, 0, 2] := 40;    // one emergency transfer
end;

function TLayaTransferForm.MoveOf(const m: Integer): Double;
var
  i, j: Integer;
begin
  Result := 0;
  for i := 0 to NN - 1 do
    for j := 0 to NN - 1 do
      Result := Result + FFlow[m, i, j];
end;

procedure TLayaTransferForm.ComputeOne(const m: Integer);
begin
  FMove[m] := MoveOf(m);

  case m of
    0: begin
         FShort[m] := 6000 * 0.08;        // 8 percent
         FFund[m]  := 720 * UNIT_PRICE;   // 720 units of dead stock
         FFreight[m] := 0;
         FTrips[m] := 0;
       end;
    1: begin
         FShort[m] := 6000 * 0.03;        // 3 percent
         FFund[m]  := 400 * UNIT_PRICE;
         FTrips[m] := 22;                 // 22 trips, about 25 units each
         FFreight[m] := FTrips[m] * 120;  // 120 CNY minimum per trip
       end;
  else
    begin
      FShort[m] := 6000 * 0.015;          // 1.5 percent
      FFund[m]  := 200 * UNIT_PRICE;
      FTrips[m] := 6;                     // one full truck a day, six stores
      FFreight[m] := FMove[m] * 1.1;      // 1.1 CNY per unit
    end;
  end;

  FLost[m] := FShort[m] * UNIT_PRICE * GROSS_RATE;
  FTotal[m] := FFreight[m] + FLost[m] + FFund[m] * FUND_RATE;
end;

procedure TLayaTransferForm.ComputeAll;
var
  m: Integer;
begin
  for m := 0 to 2 do ComputeOne(m);
  PickLocal;
end;

function TLayaTransferForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FShort[m] / 6000 <= 0.02 + 0.0001) and (FFreight[m] <= 2000 + 0.01)
            and (FFund[m] <= 12000 + 0.01);
end;

function TLayaTransferForm.NegCost(const m: Integer): Double;
begin
  case m of
    1: Result := 0;
    2: Result := 6000;          // hook into hub dispatch and rework replenishment
  else
    Result := 0;
  end;
end;

procedure TLayaTransferForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (NegCost(m) < NegCost(best)) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FTotal[m] < FTotal[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaTransferForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 群里临时互调';
    2: Result := '③ 中心仓统一配送';
  else
    Result := '① 各店自采自销';
  end;
end;

function TLayaTransferForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'wechat';
    2: Result := 'hub';
  else
    Result := 'solo';
  end;
end;

function TLayaTransferForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'wechat' then Result := 1
  else if k = 'hub' then Result := 2
  else Result := 0;
end;

function TLayaTransferForm.WanStr(const V: Double): string;
begin
  if Abs(V) >= 10000 then Result := Format('%.1f 万', [V / 10000])
  else Result := Format('%.0f 元', [V]);
end;

function TLayaTransferForm.ArcA0(const i: Integer): Double;
var
  seg: Double;
begin
  seg := 360.0 / NN;
  Result := i * seg + GAP;
end;

function TLayaTransferForm.ArcA1(const i: Integer): Double;
var
  seg: Double;
begin
  seg := 360.0 / NN;
  Result := (i + 1) * seg - GAP;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaTransferForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  缺货 %.1f%%  ·  运费 %s  ·  压货 %s  ·  月总成本 %s',
    [PlanName(FPlan), FShort[FPlan] / 60, WanStr(FFreight[FPlan]),
     WanStr(FFund[FPlan]), WanStr(FTotal[FPlan])]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '弦图：7 个弧段是 6 家店 + 1 个中心仓，中间每一条弦就是一次调拨。弦越多越乱，越集中越省。');

  FStage := 'chord';
  DrawChord(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaTransferForm.DrawChord(const cv: TCanvas);
var
  i, j, k, n, px, py: Integer;
  a0, a1, a, t, x0, y0, x1, y1, xx, yy: Double;
  w: Double;
  lx, ly: Integer;
  txt: string;
begin
  // arcs
  cv.Pen.Width := 15;
  for i := 0 to NN - 1 do
    begin
      cv.Pen.Color := FColor[i];
      a0 := ArcA0(i); a1 := ArcA1(i);
      n := 24;
      for k := 0 to n do
        begin
          a := (a0 + (a1 - a0) * k / n) * Pi / 180;
          px := CXS + Round(RAD * Cos(a));
          py := CYS - Round(RAD * Sin(a));
          if k = 0 then cv.MoveTo(px, py) else cv.LineTo(px, py);
        end;
    end;
  cv.Pen.Width := 1;

  // inner thin ring
  cv.Pen.Color := MakeRGB(228, 231, 236);
  cv.Brush.Style := bsClear;
  cv.Ellipse(CXS - RAD + 14, CYS - RAD + 14, CXS + RAD - 14, CYS + RAD - 14);

  // chords
  for i := 0 to NN - 1 do
    for j := 0 to NN - 1 do
      if (i <> j) and (FFlow[FPlan, i, j] > 0.1) then
        begin
          w := FFlow[FPlan, i, j];
          if w > 380 then cv.Pen.Width := 5
          else if w > 250 then cv.Pen.Width := 4
          else if w > 100 then cv.Pen.Width := 3
          else if w > 50 then cv.Pen.Width := 2
          else cv.Pen.Width := 1;
          cv.Pen.Color := FColor[i];

          a0 := (ArcA0(i) + ArcA1(i)) / 2 * Pi / 180;
          a1 := (ArcA0(j) + ArcA1(j)) / 2 * Pi / 180;
          x0 := CXS + RAD * Cos(a0); y0 := CYS - RAD * Sin(a0);
          x1 := CXS + RAD * Cos(a1); y1 := CYS - RAD * Sin(a1);

          n := 36;
          for k := 0 to n do
            begin
              t := k / n;
              xx := (1 - t) * (1 - t) * x0 + 2 * (1 - t) * t * CXS + t * t * x1;
              yy := (1 - t) * (1 - t) * y0 + 2 * (1 - t) * t * CYS + t * t * y1;
              if k = 0 then cv.MoveTo(Round(xx), Round(yy))
              else cv.LineTo(Round(xx), Round(yy));
            end;
        end;
  cv.Pen.Width := 1;

  // node labels
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Brush.Style := bsClear;
  for i := 0 to NN - 1 do
    begin
      a := (ArcA0(i) + ArcA1(i)) / 2 * Pi / 180;
      lx := CXS + Round((RAD + 34) * Cos(a));
      ly := CYS - Round((RAD + 34) * Sin(a));
      if Sin(a) > 0.45 then Dec(ly, 10)
      else if Sin(a) < -0.45 then Inc(ly, 8);

      // total traffic in and out of this node
      w := 0;
      for j := 0 to NN - 1 do
        begin
          w := w + FFlow[FPlan, i, j];
          w := w + FFlow[FPlan, j, i];
        end;

      if i < 6 then
        txt := Format('%s %.0f', [FName[i], FDemand[i]])
      else
        txt := Format('%s 发 %.0f 件', [FName[i], w]);
      cv.Font.Color := FColor[i];
      cv.TextOut(lx - 34, ly - 7, txt);
    end;

  // note for the empty hub-and-spoke hole
  if FPlan = 0 then
    begin
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(198, 96, 86);
      cv.Brush.Style := bsClear;
      cv.TextOut(CXS - 92, CYS - 8, '一条弦都没有 ——');
      cv.TextOut(CXS - 92, CYS + 8, '谁也不管谁的缺货');
    end;
end;

procedure TLayaTransferForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(20, 388, '三种调法：月总成本（运费 + 缺货损失 + 压货资金占用）');

  for m := 0 to 2 do
    begin
      y0 := 404 + m * 24;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(20, y0 + 2, PlanName(m));

      w := Round(FTotal[m] / 8000 * 190);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(186, y0, 186 + w, y0 + 18));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      cv.TextOut(186 + w + 5, y0 + 1, Format('%s · 缺货 %.0f 件 · 运费 %s · 压货 %s',
        [WanStr(FTotal[m]), FShort[m], WanStr(FFreight[m]), WanStr(FFund[m])]));
    end;
end;

procedure TLayaTransferForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00686868);
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(20, 486, Format('结论：各店按上月销量自采，需求一波动就缺 %.0f 件、同时压着 %s 的库存 —— 缺的和压的不是同一款。',
      [FShort[0], WanStr(FFund[0])]))
  else if FPlan = 1 then
    cv.TextOut(20, 486, Format('结论：群里喊一嗓子，%.0f 趟小批量跑完 %.0f 件，运费 %s（%s/件）—— 运费比缺货损失还贵，账还对不上。',
      [FTrips[1], FMove[1], WanStr(FFreight[1]), Format('%.0f 元', [FFreight[1] / Max(FMove[1], 1)])]))
  else
    cv.TextOut(20, 486, Format('结论：中心仓一天一趟整车配 6 店，%.0f 件运费只要 %s（%.1f 元/件），缺货降到 %.1f%%，压货降到 %s。',
      [FMove[2], WanStr(FFreight[2]), FFreight[2] / Max(FMove[2], 1), FShort[2] / 60, WanStr(FFund[2])]));

  cv.TextOut(20, 504, '判据：缺货率 ≤2% 且 月运费 ≤2000 元 且 压货资金 ≤1.2 万 —— 只有 ③ 三条都过。');
  cv.TextOut(20, 522, Format('月总成本：① %s / ② %s / ③ %s。',
    [WanStr(FTotal[0]), WanStr(FTotal[1]), WanStr(FTotal[2])]));
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaTransferForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.1f%%', [FShort[m] / 60]);
  lblV2.Caption := WanStr(FFreight[m]);
  lblV3.Caption := WanStr(FFund[m]);
  lblV4.Caption := WanStr(FTotal[m]);
  if OkPlan(m) then lblV1.Font.Color := MakeRGB(28, 118, 74)
  else lblV1.Font.Color := MakeRGB(178, 62, 52);

  lblRule.Caption :=
    '为什么"群里喊一嗓子"最贵：' + LineEnding +
    '· 运费不是按件算，是按趟算 —— 一趟起步 120 元，25 件和 5 件一个价；' + LineEnding +
    '· 22 趟 = 2640 元，摊到 540 件上 4.9 元/件，比货的毛利（13.5 元）还占三分之一；' + LineEnding +
    '· 中心仓整车配 6 店，1520 件只要 1672 元 —— 1.1 元/件，因为车装满了；' + LineEnding +
    '· 更关键的是账：店对店调拨没有单据，月底盘亏全算"损耗"；' + LineEnding +
    '· 弦图上一看就明白 —— ② 是一团乱麻，③ 是一把伞。';
end;

procedure TLayaTransferForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i, j: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for m := 0 to 2 do
      begin
        sl.Add(Format('short_%s|%.1f', [KeyOf(m), FShort[m]]));
        sl.Add(Format('freight_%s|%.1f', [KeyOf(m), FFreight[m]]));
        sl.Add(Format('fund_%s|%.1f', [KeyOf(m), FFund[m]]));
        sl.Add(Format('lost_%s|%.1f', [KeyOf(m), FLost[m]]));
        sl.Add(Format('total_%s|%.1f', [KeyOf(m), FTotal[m]]));
        sl.Add(Format('move_%s|%.1f', [KeyOf(m), FMove[m]]));
        sl.Add(Format('trips_%s|%.0f', [KeyOf(m), FTrips[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    for m := 0 to 2 do
      for i := 0 to NN - 1 do
        for j := 0 to NN - 1 do
          if FFlow[m, i, j] > 0.1 then
            sl.Add(Format('flow_%s|%s>%s|%.1f', [KeyOf(m), FName[i], FName[j], FFlow[m, i, j]]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaTransferForm.SaveScreenshot;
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

procedure TLayaTransferForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaTransferForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaTransferForm.AttachService;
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

procedure TLayaTransferForm.AttachWork;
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

procedure TLayaTransferForm.AttachDone;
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

procedure TLayaTransferForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaTransferForm.btnAdviceClick(Sender: TObject);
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

  state :=
    'A chain of six stores sells a line of goods, total monthly demand 6000 units at 45 CNY ' +
    'each with a 30 percent gross margin. Today each store buys on its own based on last ' +
    'month sales. Because demand swings between stores, the chain ends up short 8 percent of ' +
    'demand while simultaneously holding 720 units of dead stock worth 32400 CNY, so the ' +
    'shortage and the surplus are never the same item. ' +
    'Option wechat lets store managers shout in a chat group and ship to each other: 540 units ' +
    'move in 22 small trips at a 120 CNY minimum charge, so freight reaches 2640 CNY, shortage ' +
    'drops to 3 percent and dead stock to 18000 CNY, but the transfers are never booked and ' +
    'the monthly cost is still high. ' +
    'Option hub routes all replenishment through the central warehouse, one full truck a day ' +
    'covering six stores at 1.1 CNY per unit plus 6000 CNY to set up the system: 1520 units ' +
    'move, freight 1672 CNY, shortage 1.5 percent, dead stock 9000 CNY. ' +
    'The chain requires a shortage of at most 2 percent, monthly freight at most 2000 CNY and ' +
    'dead stock at most 12000 CNY. ' +
    'Question: which replenishment plan should the chain adopt?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the replenishment plan the chain should adopt.');
  LayaChoiceOption(FQuestions.O['act'], 'solo',
    'Keep letting each store buy on its own, accepting an 8 percent shortage plus heavy dead ' +
    'stock');
  LayaChoiceOption(FQuestions.O['act'], 'wechat',
    'Let stores ship to each other through the chat group, which cuts shortage but racks up ' +
    'small-trip freight and leaves the books untraceable');
  LayaChoiceOption(FQuestions.O['act'], 'hub',
    'Route all replenishment through the central warehouse with one full truck a day, the only ' +
    'plan meeting shortage, freight and dead-stock targets at once');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 缺货 %.1f%% / 运费 %.0f / 压货 %.0f（达标 %d）',
    [FKey, FShort[mi] / 60, FFreight[mi], FFund[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这张弦图…）';
  TLayaBusy.Show(Self, '正在算调拨…', '6 家店 + 1 个中心仓');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaTransferForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaTransferForm.AdviceDone;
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '不一致 —— 由运营最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaTransferForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → 缺货 %.1f%% / 运费 %.0f / 总成本 %.0f',
    [PlanName(FPlan), FShort[FPlan] / 60, FFreight[FPlan], FTotal[FPlan]]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaTransferForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine('selftest  : 6 家店共 6000 件/月，单件 45 元，毛利 30%');
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → 缺货 %.0f 件（%.1f%%），运费 %s，压货 %s，调拨 %.0f 件/%d 趟，总成本 %s（达标 %d）',
            [PlanName(m), FShort[m], FShort[m] / 60, WanStr(FFreight[m]), WanStr(FFund[m]),
             FMove[m], Round(FTrips[m]), WanStr(FTotal[m]), Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 0;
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

procedure TLayaTransferForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 2;
  FKey := 'hub';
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
    ComputeAll;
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

    LogLine(Format('start     : ①缺 %.0f / ②缺 %.0f / ③缺 %.0f（本机 %s）',
      [FShort[0], FShort[1], FShort[2], FKey]));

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

procedure TLayaTransferForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaTransferForm.FormDestroy(Sender: TObject);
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

procedure TLayaTransferForm.LayoutAll;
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

procedure TLayaTransferForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.

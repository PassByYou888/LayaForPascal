unit Laya_OrderMatch_Frm;
// ============================================================================
//  _243_Laya_OrderMatch - 电子盘限价撮合：这单为什么没成交
//
//  行业痛点：钢贸/化工的电子交易盘上，客户天天问"我出价一样，为什么没成交"。
//  只按价格优先，同价里大单会插到小单前面（客户投诉"大单压小单"）；按价格+
//  时间优先最公平，但同一家的买卖会自己跟自己成交（自成交，合规红线）。
//  三条规则各跑一遍同一批委托，成交量与自成交笔数摆在一起看。
//
//  规则：
//    0 价格优先（同价大单先） —— 最省事，最容易招投诉
//    1 价格 + 时间优先      —— 先来先配，最公平
//    2 价格 + 时间 + 禁自成交 —— 碰上自己家的单就跳过，找下一家
//
//  画面：双侧委托簿深度梯（左买右卖）+ 逐笔成交 + 成交量按价分布；
//  点某一行价位可看该档所有挂单明细。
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
  NORD = 16;
  NPRICE = 10;         // 3597..3606
  PXMAX = 3606;
  NRULE = 3;
  NTRMAX = 96;

type
  TOrderRec = record
    Side, Price, Qty, Sec, Client, Id: Integer;   // Side 0 买 1 卖
  end;

  TTradeRec = record
    Price, Qty, Sec, BuyId, SellId, BuyC, SellC: Integer;
  end;

  TResult = record
    Vol, Amount, SelfN, PushN, Rest, FillN, TrN: Integer;
    RestBid, RestAsk: array[0..NPRICE - 1] of Integer;
    Traded: array[0..NPRICE - 1] of Integer;
    Trades: array[0..NTRMAX - 1] of TTradeRec;
  end;

  TLayaMatchForm = class(TForm)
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

    FOrd: array[0..NORD - 1] of TOrderRec;
    FOut: array[0..NRULE - 1] of TResult;
    FRule: Integer;

    FLayaPick: string;
    FTopProb: Double;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    btnR0, btnR1, btnR2, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule: TLabel;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure BuildOrders;
    procedure Simulate(const Rule: Integer; var R: TResult);
    procedure RunAll;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    function  LocalKey: string;
    function  VerdictText: string;
    function  RuleName(const R: Integer): string;
    function  VWAPOf(const R: TResult): Double;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure CanvasMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnR0Click(Sender: TObject);
    procedure btnR1Click(Sender: TObject);
    procedure btnR2Click(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaMatchForm: TLayaMatchForm;

implementation

{$R *.dfm}

const
  //              买(0)/卖(1), 价,   量, 秒, 客户
  ORD_SIDE: array[0..NORD - 1] of Integer = (1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0);
  ORD_PRICE: array[0..NORD - 1] of Integer = (3597, 3598, 3599, 3599, 3600, 3601, 3602, 3603, 3606, 3605, 3604, 3603, 3602, 3601, 3600, 3599);
  ORD_QTY: array[0..NORD - 1] of Integer = (45, 70, 30, 70, 90, 60, 40, 85, 60, 90, 40, 70, 50, 80, 30, 65);
  ORD_SEC: array[0..NORD - 1] of Integer = (1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17);
  ORD_CLI: array[0..NORD - 1] of Integer = (2, 1, 3, 2, 2, 1, 3, 2, 1, 3, 1, 3, 1, 2, 1, 3);

  CLINAME: array[0..3] of string = ('—', '甲', '乙', '丙');

function PI(const Price: Integer): Integer;
begin
  Result := PXMAX - Price;
end;

procedure TLayaMatchForm.BuildOrders;
var
  i: Integer;
begin
  for i := 0 to NORD - 1 do
    begin
      FOrd[i].Side := ORD_SIDE[i];
      FOrd[i].Price := ORD_PRICE[i];
      FOrd[i].Qty := ORD_QTY[i];
      FOrd[i].Sec := ORD_SEC[i];
      FOrd[i].Client := ORD_CLI[i];
      FOrd[i].Id := i + 1;
    end;
end;

procedure TLayaMatchForm.Simulate(const Rule: Integer; var R: TResult);
var
  left: array[0..NORD - 1] of Integer;
  seen: array[0..NORD - 1] of Boolean;
  done: array[0..NORD - 1] of Boolean;
  idx: array[0..NORD - 1] of Integer;
  i, j, t, q, lvl, pick, inIdx, earlier: Integer;
  isBuy: Boolean;
begin
  FillChar(R, SizeOf(R), 0);
  for i := 0 to NORD - 1 do
    begin
      left[i] := FOrd[i].Qty;
      done[i] := False;
      seen[i] := False;
      idx[i] := i;
    end;
  // 按到达时间排序
  for i := 0 to NORD - 2 do
    for j := i + 1 to NORD - 1 do
      if FOrd[idx[j]].Sec < FOrd[idx[i]].Sec then
        begin t := idx[i]; idx[i] := idx[j]; idx[j] := t; end;

  for t := 0 to NORD - 1 do
    begin
      inIdx := idx[t];
      seen[inIdx] := True;
      isBuy := FOrd[inIdx].Side = 0;
      while left[inIdx] > 0 do
        begin
          // 1) 找最优可配价位（对手方、量>0、价格可成交、规则 2 还要排除自家）
          lvl := -1;
          for i := 0 to NORD - 1 do
            if (i <> inIdx) and seen[i] and (not done[i]) and (left[i] > 0)
              and (FOrd[i].Side <> FOrd[inIdx].Side)
              and ((Rule <> 2) or (FOrd[i].Client <> FOrd[inIdx].Client)) then
              begin
                if isBuy then
                  begin
                    if (FOrd[i].Price <= FOrd[inIdx].Price) and ((lvl < 0) or (FOrd[i].Price < lvl)) then
                      lvl := FOrd[i].Price;
                  end
                else
                  begin
                    if (FOrd[i].Price >= FOrd[inIdx].Price) and ((lvl < 0) or (FOrd[i].Price > lvl)) then
                      lvl := FOrd[i].Price;
                  end;
              end;
          if lvl < 0 then Break;

          // 2) 在该价位挑一单：规则 0 量大先，规则 1/2 先来先
          pick := -1;
          for i := 0 to NORD - 1 do
            if (i <> inIdx) and seen[i] and (not done[i]) and (left[i] > 0)
              and (FOrd[i].Side <> FOrd[inIdx].Side) and (FOrd[i].Price = lvl)
              and ((Rule <> 2) or (FOrd[i].Client <> FOrd[inIdx].Client)) then
              begin
                if pick < 0 then pick := i
                else if Rule = 0 then
                  begin
                    if (left[i] > left[pick])
                      or ((left[i] = left[pick]) and (FOrd[i].Sec < FOrd[pick].Sec)) then pick := i;
                  end
                else if FOrd[i].Sec < FOrd[pick].Sec then pick := i;
              end;
          if pick < 0 then Break;

          // 3) 记录"大单插队"：规则 0 且该档有更早的单被跳过
          if Rule = 0 then
            begin
              earlier := 0;
              for i := 0 to NORD - 1 do
                if (i <> inIdx) and (i <> pick) and seen[i] and (not done[i]) and (left[i] > 0)
                  and (FOrd[i].Side <> FOrd[inIdx].Side) and (FOrd[i].Price = lvl)
                  and (FOrd[i].Sec < FOrd[pick].Sec) then Inc(earlier);
              if earlier > 0 then Inc(R.PushN);
            end;

          q := Min(left[inIdx], left[pick]);
          Inc(R.Vol, q);
          Inc(R.Amount, q * FOrd[pick].Price);
          Inc(R.Traded[PI(FOrd[pick].Price)], q);
          Inc(R.FillN);
          if FOrd[pick].Client = FOrd[inIdx].Client then Inc(R.SelfN);
          if R.TrN < NTRMAX then
            begin
              R.Trades[R.TrN].Price := FOrd[pick].Price;
              R.Trades[R.TrN].Qty := q;
              R.Trades[R.TrN].Sec := FOrd[inIdx].Sec;
              if isBuy then
                begin
                  R.Trades[R.TrN].BuyId := FOrd[inIdx].Id;
                  R.Trades[R.TrN].SellId := FOrd[pick].Id;
                  R.Trades[R.TrN].BuyC := FOrd[inIdx].Client;
                  R.Trades[R.TrN].SellC := FOrd[pick].Client;
                end
              else
                begin
                  R.Trades[R.TrN].BuyId := FOrd[pick].Id;
                  R.Trades[R.TrN].SellId := FOrd[inIdx].Id;
                  R.Trades[R.TrN].BuyC := FOrd[pick].Client;
                  R.Trades[R.TrN].SellC := FOrd[inIdx].Client;
                end;
              Inc(R.TrN);
            end;
          left[inIdx] := left[inIdx] - q;
          left[pick] := left[pick] - q;
          if left[pick] = 0 then done[pick] := True;
        end;
      if left[inIdx] = 0 then done[inIdx] := True;
    end;

  // 剩余挂单
  for i := 0 to NORD - 1 do
    if (left[i] > 0) and (not done[i]) then
      begin
        Inc(R.Rest, left[i]);
        if FOrd[i].Side = 0 then Inc(R.RestBid[PI(FOrd[i].Price)], left[i])
        else Inc(R.RestAsk[PI(FOrd[i].Price)], left[i]);
      end;
end;

procedure TLayaMatchForm.RunAll;
var
  r: Integer;
begin
  for r := 0 to NRULE - 1 do Simulate(r, FOut[r]);
end;

function TLayaMatchForm.VWAPOf(const R: TResult): Double;
begin
  if R.Vol = 0 then Result := 0
  else Result := R.Amount / R.Vol;
end;

function TLayaMatchForm.RuleName(const R: Integer): string;
begin
  case R of
    0: Result := '价格优先';
    1: Result := '价+时间';
  else
    Result := '禁自成交';
  end;
end;

function TLayaMatchForm.LocalKey: string;
var
  r: Integer;
begin
  // 合规优先：自成交必须为 0；在自成交为 0 的规则里取成交量最大
  Result := 'time_priority';
  for r := 0 to NRULE - 1 do
    if FOut[r].SelfN = 0 then
      begin
        if r = 0 then Result := 'price_only'
        else if r = 1 then Result := 'time_priority'
        else Result := 'no_self_trade';
        Break;
      end;
  if FOut[2].SelfN = 0 then Result := 'no_self_trade';
end;

function TLayaMatchForm.VerdictText: string;
var
  R: TResult;
begin
  R := FOut[FRule];
  Result := Format('%s：成交 %d 股、均价 %.2f、自成交 %d 笔、大单插队 %d 次、剩余 %d 股',
    [RuleName(FRule), R.Vol, VWAPOf(R), R.SelfN, R.PushN, R.Rest]);
end;

{ ------------------------------------------------------------------ 绘制 --- }

procedure TLayaMatchForm.Render;
var
  cv: TCanvas;
  R: TResult;
  i, k, x, y, row, bx, by, bw, w, mx, px, py: Integer;
  txt: string;
  vmax: Integer;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := $002B2B2B;
  R := FOut[FRule];

  cv.Font.Size := 13; cv.Font.Style := [fsBold];
  cv.TextOut(16, 4, '撮合 —— 一样的价，为什么没成交');
  cv.Font.Size := 9; cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(16, 28, Format('16 笔委托 / 规则：%s；左=买盘 右=卖盘，条长=剩余量；点价位看该档挂单',
    [RuleName(FRule)]));

  // ---------------- 委托簿深度梯 ----------------
  cv.Font.Size := 9;
  cv.Font.Color := $00808080;
  cv.TextOut(60, 50, '买盘 剩余');
  cv.TextOut(430, 50, '卖盘 剩余');
  cv.Font.Color := $00606060;
  cv.TextOut(292, 50, '价位');

  mx := 320;                       // 中轴
  bw := 200;                       // 单侧最大长度
  vmax := 1;
  for k := 0 to NPRICE - 1 do
    vmax := Max(vmax, Max(R.RestBid[k], R.RestAsk[k]));

  for k := 0 to NPRICE - 1 do
    begin
      row := PXMAX - k;
      y := 68 + k * 25;
      if Odd(k) then
        begin
          cv.Brush.Color := $00FAFAFB;
          cv.Pen.Color := $00FAFAFB;
          cv.Rectangle(20, y - 12, 620, y + 10);
        end;
      // 价位
      cv.Font.Color := $00505050; cv.Font.Size := 9;
      txt := IntToStr(row);
      cv.TextOut(mx - cv.TextWidth(txt) div 2, y - 6, txt);

      // 买盘条（向左）
      if R.RestBid[k] > 0 then
        begin
          w := Round(R.RestBid[k] / vmax * bw);
          cv.Brush.Color := $00E8D8C8;
          cv.Pen.Color := $00C0A080;
          cv.Rectangle(mx - 24 - w, y - 8, mx - 24, y + 8);
          cv.Brush.Style := bsClear;
          cv.Font.Color := $00604020;
          txt := IntToStr(R.RestBid[k]);
          cv.TextOut(mx - 28 - w - cv.TextWidth(txt) - 4, y - 6, txt);
        end;
      // 卖盘条（向右）
      if R.RestAsk[k] > 0 then
        begin
          w := Round(R.RestAsk[k] / vmax * bw);
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := $00C8E0C8;
          cv.Pen.Color := $0080B080;
          cv.Rectangle(mx + 24, y - 8, mx + 24 + w, y + 8);
          cv.Brush.Style := bsClear;
          cv.Font.Color := $00406040;
          cv.TextOut(mx + 28 + w, y - 6, IntToStr(R.RestAsk[k]));
        end;
      // 该价成交过就点一个小圆
      if R.Traded[k] > 0 then
        begin
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := $002020C0;
          cv.Pen.Color := $002020C0;
          cv.Ellipse(mx - 3, y - 3, mx + 3, y + 3);
          cv.Brush.Style := bsClear;
        end;
    end;

  // ---------------- 逐笔成交 ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 328, Format('逐笔成交（最近 %d 笔，蓝字=自成交）', [Min(R.TrN, 8)]));
  cv.Font.Size := 9; cv.Font.Style := [];

  k := 0;
  if R.TrN > 8 then i := R.TrN - 8 else i := 0;
  while (i < R.TrN) and (k < 8) do
    begin
      x := 24 + (k mod 4) * 152;
      y := 352 + (k div 4) * 26;
      txt := Format('%s×%d @%d（%d-%d）', ['', R.Trades[i].Qty, R.Trades[i].Price,
        R.Trades[i].BuyId, R.Trades[i].SellId]);
      cv.Brush.Style := bsSolid;
      if R.Trades[i].BuyC = R.Trades[i].SellC then cv.Brush.Color := $00DCD8F4
      else cv.Brush.Color := $00F2F4F7;
      cv.Pen.Color := $00E0E2E6;
      cv.Rectangle(x - 4, y - 4, x + 140, y + 16);
      cv.Brush.Style := bsClear;
      if R.Trades[i].BuyC = R.Trades[i].SellC then cv.Font.Color := $00A02060
      else cv.Font.Color := $00505050;
      cv.TextOut(x, y, Format('%d 手 @%d', [R.Trades[i].Qty, R.Trades[i].Price]));
      Inc(i); Inc(k);
    end;

  // ---------------- 成交量按价分布 ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 402, '成交量按价分布（同一批委托，三条规则的成交量差多少）');
  cv.Font.Size := 9; cv.Font.Style := [];

  bx := 96; by := 430; bw := 480;
  vmax := 1;
  for k := 0 to NPRICE - 1 do vmax := Max(vmax, R.Traded[k]);
  for k := 0 to NPRICE - 1 do
    begin
      x := bx + k * (bw div NPRICE);
      w := 24;
      px := 3597 + k;
      if R.Traded[PI(px)] > 0 then
        begin
          py := Round(R.Traded[PI(px)] / vmax * 48);
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := $00E0C8A0;
          cv.Pen.Color := $00B09070;
          cv.Rectangle(x + 6, by + 66 - py, x + 6 + w, by + 66);
          cv.Brush.Style := bsClear;
          cv.Font.Color := $00706040; cv.Font.Size := 8;
          cv.TextOut(x + 4, by + 66 - py - 14, IntToStr(R.Traded[PI(px)]));
        end;
      cv.Font.Color := $00909090; cv.Font.Size := 8;
      cv.TextOut(x + 4, by + 74, IntToStr(px));
    end;
  cv.Pen.Color := $00D0D0D0;
  cv.MoveTo(bx, by + 68); cv.LineTo(bx + bw, by + 68);

  // 三条规则对比条
  cv.Font.Size := 9;
  y := 540;
  for i := 0 to NRULE - 1 do
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := $00F2F4F7;
      cv.Pen.Color := $00E0E2E6;
      cv.Rectangle(24 + i * 200, y - 12, 216 + i * 200, y + 12);
      cv.Brush.Style := bsClear;
      cv.Font.Color := $00505050;
      if i = FRule then cv.Font.Style := [fsBold] else cv.Font.Style := [];
      cv.TextOut(32 + i * 200, y - 8, Format('%s  %d 股 / 自成交 %d',
        [RuleName(i), FOut[i].Vol, FOut[i].SelfN]));
      cv.Font.Style := [];
    end;

  imgBoard.Picture.Bitmap.Width := PW;
  imgBoard.Picture.Bitmap.Height := PH;
  imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
end;

procedure TLayaMatchForm.UpdateKpi;
var
  R: TResult;
begin
  R := FOut[FRule];
  lblV1.Caption := Format('%d 股', [R.Vol]);
  lblV2.Caption := Format('%.2f', [VWAPOf(R)]);
  lblV3.Caption := Format('%d 笔', [R.SelfN]);
  lblV4.Caption := Format('%d 股', [R.Rest]);
end;

procedure TLayaMatchForm.SaveStatsCsv;
var
  sl: TStringList;
  i, r: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('rule|%d', [FRule]));
    for r := 0 to NRULE - 1 do
      begin
        sl.Add(Format('r%d_vol|%d', [r, FOut[r].Vol]));
        sl.Add(Format('r%d_vwap|%.2f', [r, VWAPOf(FOut[r])]));
        sl.Add(Format('r%d_self|%d', [r, FOut[r].SelfN]));
        sl.Add(Format('r%d_push|%d', [r, FOut[r].PushN]));
        sl.Add(Format('r%d_rest|%d', [r, FOut[r].Rest]));
      end;
    for i := 0 to NPRICE - 1 do
      sl.Add(Format('traded%d|%d', [3597 + i, FOut[FRule].Traded[i]]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add(Format('laya_pick|%s', [FLayaPick]));
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaMatchForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ ------------------------------------------------------------------ 界面 --- }

procedure TLayaMatchForm.BuildUi;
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
      Caption := '撮合 · 限价盘怎么配';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 18; Top := 36; Width := 1010; AutoSize := False;
      Caption := '用途：客户天天问"我出价一样为什么没成交"。只按价格优先，同价里大单插到小单前面；' +
        '按时间优先最公平，但同一家的买卖会自己成交（合规红线）。同一批 16 笔委托，三条规则各配一遍，成交量与自成交摆在一起。';
      Font.Size := 9; Font.Color := $00505050;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 18; Top := 62; Width := 1010; AutoSize := False;
      Caption := '操作：①【价格优先】【价+时间】【禁自成交】切换规则看委托簿与成交分布 → ② 点左侧任一价位行，看该档所有挂单明细 → ③ 连服务后【让 laya 判】';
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
      Parent := Self; Left := 10; Top := 100; Width := 724; Height := 612;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 6; Top := 2;
      Caption := '委托簿深度 / 逐笔成交 / 成交量分布';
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
      Parent := Self; Left := 738; Top := 100; Width := 312; Height := 616;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '成交量'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 150; Top := 8; Caption := '成交均价'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 150; Top := 26; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '自成交'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $00803060; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 150; Top := 74; Caption := '未成交挂单'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 150; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnR0 := TButton.Create(Self);
  with btnR0 do begin Parent := pnlRight; Left := 16; Top := 128; Width := 88; Height := 28; Caption := '价格优先'; OnClick := btnR0Click; Font.Size := 9; end;
  btnR1 := TButton.Create(Self);
  with btnR1 do begin Parent := pnlRight; Left := 110; Top := 128; Width := 88; Height := 28; Caption := '价+时间'; OnClick := btnR1Click; Font.Size := 9; end;
  btnR2 := TButton.Create(Self);
  with btnR2 do begin Parent := pnlRight; Left := 204; Top := 128; Width := 92; Height := 28; Caption := '禁自成交'; OnClick := btnR2Click; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 164; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 164; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 202; Width := 284; Height := 92; AutoSize := False;
      WordWrap := True; Caption := '（laya 只判"用哪条规则"；成交量、自成交由本机重配）';
      Font.Size := 9; Font.Color := $00808080;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 300; Width := 284; Height := 308; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := $00808080;
      Caption := '口径：' + sLineBreak +
        '16 笔限价委托（买 8 卖 8），价格 3597–3606，同一批、同一到达时刻，' +
        '只在三条规则下各配一遍。客户甲/乙/丙各自既有买单也有卖单。' + sLineBreak + sLineBreak +
        '三条规则：' + sLineBreak +
        '· 价格优先：先比价，同价里量大者先配（现场最常见，也最容易招"大单压小单"的投诉）。' + sLineBreak +
        '· 价 + 时间：先比价，同价里先来先配，最公平。' + sLineBreak +
        '· 禁自成交：在价+时间基础上，撞上同一客户的单就跳过，找下一家。' + sLineBreak + sLineBreak +
        '为什么三条都要跑：禁自成交会少成交一点（同一家的量配不出去），' +
        '但只要自成交不为 0，交易所就认违规 —— 所以合规是硬约束，成交量才是第二目标。' + sLineBreak +
        '自成交在逐笔区用紫底标出来。';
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

procedure TLayaMatchForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaMatchForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

{ ------------------------------------------------------------------ 交互 --- }

procedure TLayaMatchForm.CanvasMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  k, row, i: Integer;
  txt: string;
  R: TResult;
begin
  if Button <> mbLeft then Exit;
  if (Y < 56) or (Y > 68 + NPRICE * 25) then Exit;
  k := (Y - 68 + 12) div 25;
  if (k < 0) or (k > NPRICE - 1) then Exit;
  row := PXMAX - k;
  R := FOut[FRule];

  txt := '';
  for i := 0 to NORD - 1 do
    if (FOrd[i].Price = row) and (FOrd[i].Side = 0) then
      txt := txt + Format('B%d/%s/%d手 ', [FOrd[i].Id, CLINAME[FOrd[i].Client], FOrd[i].Qty]);
  for i := 0 to NORD - 1 do
    if (FOrd[i].Price = row) and (FOrd[i].Side = 1) then
      txt := txt + Format('S%d/%s/%d手 ', [FOrd[i].Id, CLINAME[FOrd[i].Client], FOrd[i].Qty]);

  LogLine(Format('档位 %d：剩余买 %d / 卖 %d，该价成交 %d 股；挂单 %s',
    [row, R.RestBid[PI(row)], R.RestAsk[PI(row)], R.Traded[PI(row)], Trim(txt)]));
end;

procedure TLayaMatchForm.btnR0Click(Sender: TObject);
begin
  FRule := 0; Render; UpdateKpi;
  LogLine('rule      : ' + VerdictText);
end;

procedure TLayaMatchForm.btnR1Click(Sender: TObject);
begin
  FRule := 1; Render; UpdateKpi;
  LogLine('rule      : ' + VerdictText);
end;

procedure TLayaMatchForm.btnR2Click(Sender: TObject);
begin
  FRule := 2; Render; UpdateKpi;
  LogLine('rule      : ' + VerdictText);
end;

{ ------------------------------------------------------------------ 服务 --- }

procedure TLayaMatchForm.AttachService;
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

procedure TLayaMatchForm.AttachWork;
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

procedure TLayaMatchForm.AttachDone;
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

procedure TLayaMatchForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaMatchForm.btnAdviceClick(Sender: TObject);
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
    'A steel trading venue matches %d limit orders from three clients on one book. ' +
    'Rule A price-only (largest order first at a price): %d lots traded, %d self-trades, ' +
    '%d times a later big order jumped ahead of an earlier small one. ' +
    'Rule B price plus time: %d lots traded, %d self-trades. ' +
    'Rule C price plus time with self-trade prevention: %d lots traded, %d self-trades. ' +
    'Clients keep asking why their order at the same price did not fill, and compliance treats ' +
    'self-trade as a hard violation. Question: which matching rule should the venue use?',
    [NORD, FOut[0].Vol, FOut[0].SelfN, FOut[0].PushN, FOut[1].Vol, FOut[1].SelfN,
     FOut[2].Vol, FOut[2].SelfN]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'rule',
    'Pick the matching rule a regulated venue should run. Self-trade is a hard violation, so trade volume comes second.');
  LayaChoiceOption(FQuestions.O['rule'], 'price_only', 'Keep price-only matching');
  LayaChoiceOption(FQuestions.O['rule'], 'time_priority', 'Switch to price plus time');
  LayaChoiceOption(FQuestions.O['rule'], 'no_self_trade', 'Price plus time with self-trade prevention');

  LogLine('advice    : 本机 ' + LocalKey + '（' + VerdictText + '）');
  lblAdvice.Caption := '（laya 正在看三条规则的成交与自成交…）';
  TLayaBusy.Show(Self, '正在判撮合规则…', '模型看对比，本机重配一遍');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaMatchForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaMatchForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('rule');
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
      '本机：' + LocalKey + sLineBreak + '不一致 → 以合规为前提：' + VerdictText;
  SaveStatsCsv;
end;

{ ------------------------------------------------------------------ 启动 --- }

procedure TLayaMatchForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 价格优先 %d 股/自成交 %d/插队 %d/剩 %d',
          [FOut[0].Vol, FOut[0].SelfN, FOut[0].PushN, FOut[0].Rest]));
        LogLine(Format('selftest  : 价+时间 %d 股/自成交 %d/插队 %d/剩 %d',
          [FOut[1].Vol, FOut[1].SelfN, FOut[1].PushN, FOut[1].Rest]));
        LogLine(Format('selftest  : 禁自成交 %d 股/自成交 %d/插队 %d/剩 %d',
          [FOut[2].Vol, FOut[2].SelfN, FOut[2].PushN, FOut[2].Rest]));
        FRule := 2;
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

procedure TLayaMatchForm.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '撮合 · 限价盘怎么配（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildOrders;
  RunAll;
  FRule := 1;
  FLog.Write_('step       : sim ok');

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

  LogLine(Format('start     : 价格优先 %d 股/自成交 %d；价+时间 %d/%d；禁自成交 %d/%d；本机 %s',
    [FOut[0].Vol, FOut[0].SelfN, FOut[1].Vol, FOut[1].SelfN, FOut[2].Vol, FOut[2].SelfN, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaMatchForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaMatchForm.FormDestroy(Sender: TObject);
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

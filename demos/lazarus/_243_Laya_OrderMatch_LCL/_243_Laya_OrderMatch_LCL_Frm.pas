unit _243_Laya_OrderMatch_LCL_Frm;
// ============================================================================
//  _243_Laya_OrderMatch - limit order book: why did my order not fill
//  (Lazarus/LCL port).
//
//  Why this demo exists: on a steel or chemical trading venue the same question
//  arrives every day - "my price was the same, why did I miss the fill?".
//  Price-only matching lets a bigger order jump ahead of an earlier small one
//  (the classic complaint), while strict price+time is fair but lets one client
//  trade with itself - a hard compliance violation. The same 16 orders are
//  matched under three rules and the volume and self-trade counts are shown
//  side by side.
//
//  Rules:
//    0 price only              - biggest order first at a price, complaint magnet
//    1 price + time            - first come, first matched, fairest
//    2 price + time, no self   - skip your own client, take the next one
//
//  Port notes:
//    * the whole book is integer data, so the three matching runs reproduce the
//      Delphi results exactly; the only Double is the VWAP;
//    * FillChar(R, SizeOf(R), 0) stays valid because TResult holds no managed
//      types (strings live only in TOrderRec), so nothing leaks or dangles;
//    * PI() maps a price to a depth-ladder row and is used identically for the
//      traded histogram and for the residual ladders;
//    * offline stats leave laya_pick / laya_prob empty - the golden pair was
//      captured with the model attached, so use "-selftest -attach";
//    * selftest ends on rule 2 (self-trade prevention) because that is the rule
//      a regulated venue must run; the stats therefore describe rule 2.
//
//  Files next to the exe (relative names only):
//      _243_Laya_OrderMatch_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest            log all three rules, snapshot, exit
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
  NORD = 16;
  NPRICE = 10;         // 3597..3606
  PXMAX = 3606;
  NRULE = 3;
  NTRMAX = 96;

type
  TOrderRec = record
    Side, Price, Qty, Sec, Client, Id: Integer;   // Side 0 = bid, 1 = ask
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
    btnR0: TButton;
    btnR1: TButton;
    btnR2: TButton;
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
    procedure btnR0Click(Sender: TObject);
    procedure btnR1Click(Sender: TObject);
    procedure btnR2Click(Sender: TObject);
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

    FOrd: array[0..NORD - 1] of TOrderRec;
    FOut: array[0..NRULE - 1] of TResult;
    FRule: Integer;

    FLayaPick: string;
    FTopProb: Double;

    procedure LayoutAll;
    procedure BuildOrders;
    procedure Simulate(const Rule: Integer; var R: TResult);
    procedure RunAll;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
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
    procedure ServiceProbe;
    function  BuildAdviceState: string;
  end;

var
  LayaMatchForm: TLayaMatchForm;

implementation

{$R *.lfm}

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
// Arrival-ordered continuous matching. A taker walks the book while it has
// quantity left: best price first, then the rule decides who wins ties.
var
  rem: array[0..NORD - 1] of Integer;
  seen: array[0..NORD - 1] of Boolean;
  done: array[0..NORD - 1] of Boolean;
  idx: array[0..NORD - 1] of Integer;
  i, j, t, q, lvl, pick, inIdx, earlier: Integer;
  isBuy: Boolean;
begin
  FillChar(R, SizeOf(R), 0);
  for i := 0 to NORD - 1 do
    begin
      rem[i] := FOrd[i].Qty;
      done[i] := False;
      seen[i] := False;
      idx[i] := i;
    end;
  // arrival order
  for i := 0 to NORD - 2 do
    for j := i + 1 to NORD - 1 do
      if FOrd[idx[j]].Sec < FOrd[idx[i]].Sec then
        begin t := idx[i]; idx[i] := idx[j]; idx[j] := t; end;

  for t := 0 to NORD - 1 do
    begin
      inIdx := idx[t];
      seen[inIdx] := True;
      isBuy := FOrd[inIdx].Side = 0;
      while rem[inIdx] > 0 do
        begin
          // 1) best tradable price on the other side (rule 2 also excludes own client)
          lvl := -1;
          for i := 0 to NORD - 1 do
            if (i <> inIdx) and seen[i] and (not done[i]) and (rem[i] > 0)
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

          // 2) pick one order at that price: rule 0 takes the largest, rules 1/2 the oldest
          pick := -1;
          for i := 0 to NORD - 1 do
            if (i <> inIdx) and seen[i] and (not done[i]) and (rem[i] > 0)
              and (FOrd[i].Side <> FOrd[inIdx].Side) and (FOrd[i].Price = lvl)
              and ((Rule <> 2) or (FOrd[i].Client <> FOrd[inIdx].Client)) then
              begin
                if pick < 0 then pick := i
                else if Rule = 0 then
                  begin
                    if (rem[i] > rem[pick])
                      or ((rem[i] = rem[pick]) and (FOrd[i].Sec < FOrd[pick].Sec)) then pick := i;
                  end
                else if FOrd[i].Sec < FOrd[pick].Sec then pick := i;
              end;
          if pick < 0 then Break;

          // 3) count "big order jumped the queue": rule 0 skipping an earlier order
          if Rule = 0 then
            begin
              earlier := 0;
              for i := 0 to NORD - 1 do
                if (i <> inIdx) and (i <> pick) and seen[i] and (not done[i]) and (rem[i] > 0)
                  and (FOrd[i].Side <> FOrd[inIdx].Side) and (FOrd[i].Price = lvl)
                  and (FOrd[i].Sec < FOrd[pick].Sec) then Inc(earlier);
              if earlier > 0 then Inc(R.PushN);
            end;

          q := Min(rem[inIdx], rem[pick]);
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
          rem[inIdx] := rem[inIdx] - q;
          rem[pick] := rem[pick] - q;
          if rem[pick] = 0 then done[pick] := True;
        end;
      if rem[inIdx] = 0 then done[inIdx] := True;
    end;

  // leftovers
  for i := 0 to NORD - 1 do
    if (rem[i] > 0) and (not done[i]) then
      begin
        Inc(R.Rest, rem[i]);
        if FOrd[i].Side = 0 then Inc(R.RestBid[PI(FOrd[i].Price)], rem[i])
        else Inc(R.RestAsk[PI(FOrd[i].Price)], rem[i]);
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
  // Compliance first: self-trade must be zero; among the clean rules take volume.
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

{ ------------------------------------------------------------------- draw --- }

procedure TLayaMatchForm.Render;
var
  cv: TCanvas;
  R: TResult;
  i, k, x, y, row, bx, by, bw, w, mx, px, py: Integer;
  txt: string;
  vmax: Integer;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := TColor($002B2B2B);
  R := FOut[FRule];

  cv.Font.Size := 13;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 4, '撮合 —— 一样的价，为什么没成交');
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(16, 28, Format('16 笔委托 / 规则：%s；左=买盘 右=卖盘，条长=剩余量；点价位看该档挂单',
    [RuleName(FRule)]));

  // ---------------- depth ladder ----------------
  cv.Font.Size := 9;
  cv.Font.Color := TColor($00808080);
  cv.TextOut(60, 50, '买盘 剩余');
  cv.TextOut(430, 50, '卖盘 剩余');
  cv.Font.Color := TColor($00606060);
  cv.TextOut(292, 50, '价位');

  mx := 320;                       // centre axis
  bw := 200;                       // max half-width
  vmax := 1;
  for k := 0 to NPRICE - 1 do
    vmax := Max(vmax, Max(R.RestBid[k], R.RestAsk[k]));

  for k := 0 to NPRICE - 1 do
    begin
      row := PXMAX - k;
      y := 68 + k * 25;
      if Odd(k) then
        begin
          cv.Brush.Color := TColor($00FAFAFB);
          cv.Pen.Color := TColor($00FAFAFB);
          cv.Rectangle(20, y - 12, 620, y + 10);
        end;
      cv.Font.Color := TColor($00505050);
      cv.Font.Size := 9;
      txt := IntToStr(row);
      cv.TextOut(mx - cv.TextWidth(txt) div 2, y - 6, txt);

      // bid bar grows left
      if R.RestBid[k] > 0 then
        begin
          w := Round(R.RestBid[k] / vmax * bw);
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := TColor($00E8D8C8);
          cv.Pen.Color := TColor($00C0A080);
          cv.Rectangle(mx - 24 - w, y - 8, mx - 24, y + 8);
          cv.Brush.Style := bsClear;
          cv.Font.Color := TColor($00604020);
          txt := IntToStr(R.RestBid[k]);
          cv.TextOut(mx - 28 - w - cv.TextWidth(txt) - 4, y - 6, txt);
        end;
      // ask bar grows right
      if R.RestAsk[k] > 0 then
        begin
          w := Round(R.RestAsk[k] / vmax * bw);
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := TColor($00C8E0C8);
          cv.Pen.Color := TColor($0080B080);
          cv.Rectangle(mx + 24, y - 8, mx + 24 + w, y + 8);
          cv.Brush.Style := bsClear;
          cv.Font.Color := TColor($00406040);
          cv.TextOut(mx + 28 + w, y - 6, IntToStr(R.RestAsk[k]));
        end;
      // dot = this price did trade
      if R.Traded[k] > 0 then
        begin
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := TColor($002020C0);
          cv.Pen.Color := TColor($002020C0);
          cv.Ellipse(mx - 3, y - 3, mx + 3, y + 3);
          cv.Brush.Style := bsClear;
        end;
    end;

  // ---------------- tape ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.TextOut(16, 328, Format('逐笔成交（最近 %d 笔，蓝字=自成交）', [Min(R.TrN, 8)]));
  cv.Font.Size := 9;
  cv.Font.Style := [];

  k := 0;
  if R.TrN > 8 then i := R.TrN - 8 else i := 0;
  while (i < R.TrN) and (k < 8) do
    begin
      x := 24 + (k mod 4) * 152;
      y := 352 + (k div 4) * 26;
      cv.Brush.Style := bsSolid;
      if R.Trades[i].BuyC = R.Trades[i].SellC then cv.Brush.Color := TColor($00DCD8F4)
      else cv.Brush.Color := TColor($00F2F4F7);
      cv.Pen.Color := TColor($00E0E2E6);
      cv.Rectangle(x - 4, y - 4, x + 140, y + 16);
      cv.Brush.Style := bsClear;
      if R.Trades[i].BuyC = R.Trades[i].SellC then cv.Font.Color := TColor($00A02060)
      else cv.Font.Color := TColor($00505050);
      cv.TextOut(x, y, Format('%d 手 @%d', [R.Trades[i].Qty, R.Trades[i].Price]));
      Inc(i); Inc(k);
    end;

  // ---------------- traded volume by price ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.TextOut(16, 402, '成交量按价分布（同一批委托，三条规则的成交量差多少）');
  cv.Font.Size := 9;
  cv.Font.Style := [];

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
          cv.Brush.Color := TColor($00E0C8A0);
          cv.Pen.Color := TColor($00B09070);
          cv.Rectangle(x + 6, by + 66 - py, x + 6 + w, by + 66);
          cv.Brush.Style := bsClear;
          cv.Font.Color := TColor($00706040);
          cv.Font.Size := 8;
          cv.TextOut(x + 4, by + 66 - py - 14, IntToStr(R.Traded[PI(px)]));
        end;
      cv.Font.Color := TColor($00909090);
      cv.Font.Size := 8;
      cv.TextOut(x + 4, by + 74, IntToStr(px));
    end;
  cv.Pen.Color := TColor($00D0D0D0);
  cv.MoveTo(bx, by + 68);
  cv.LineTo(bx + bw, by + 68);

  // three-rule summary strip
  cv.Font.Size := 9;
  y := 540;
  for i := 0 to NRULE - 1 do
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := TColor($00F2F4F7);
      cv.Pen.Color := TColor($00E0E2E6);
      cv.Rectangle(24 + i * 200, y - 12, 216 + i * 200, y + 12);
      cv.Brush.Style := bsClear;
      cv.Font.Color := TColor($00505050);
      if i = FRule then cv.Font.Style := [fsBold] else cv.Font.Style := [];
      cv.TextOut(32 + i * 200, y - 8, Format('%s  %d 股 / 自成交 %d',
        [RuleName(i), FOut[i].Vol, FOut[i].SelfN]));
      cv.Font.Style := [];
    end;

  imgBoard.Picture.Assign(FChart);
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

{ --------------------------------------------------------------- interaction --- }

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
  SaveStatsCsv;
end;

procedure TLayaMatchForm.btnR1Click(Sender: TObject);
begin
  FRule := 1; Render; UpdateKpi;
  LogLine('rule      : ' + VerdictText);
  SaveStatsCsv;
end;

procedure TLayaMatchForm.btnR2Click(Sender: TObject);
begin
  FRule := 2; Render; UpdateKpi;
  LogLine('rule      : ' + VerdictText);
  SaveStatsCsv;
end;

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
end;

function TLayaMatchForm.BuildAdviceState: string;
begin
  Result := Format(
    'A steel trading venue matches %d limit orders from three clients on one book. ' +
    'Rule A price-only (largest order first at a price): %d lots traded, %d self-trades, ' +
    '%d times a later big order jumped ahead of an earlier small one. ' +
    'Rule B price plus time: %d lots traded, %d self-trades. ' +
    'Rule C price plus time with self-trade prevention: %d lots traded, %d self-trades. ' +
    'Clients keep asking why their order at the same price did not fill, and compliance treats ' +
    'self-trade as a hard violation. Question: which matching rule should the venue use?',
    [NORD, FOut[0].Vol, FOut[0].SelfN, FOut[0].PushN, FOut[1].Vol, FOut[1].SelfN,
     FOut[2].Vol, FOut[2].SelfN]);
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

  state := BuildAdviceState;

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
  FRunner.Start(@AdviceWork, @AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '不一致 → 以合规为前提：' + VerdictText;
  SaveStatsCsv;
end;

// -selftest -attach only: attach and ask once, synchronously, so the two golden
// lines recorded with the model online can be reproduced.
procedure TLayaMatchForm.ServiceProbe;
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
    LayaAddChoice(FQuestions, 'rule',
      'Pick the matching rule a regulated venue should run. Self-trade is a hard violation, so trade volume comes second.');
    LayaChoiceOption(FQuestions.O['rule'], 'price_only', 'Keep price-only matching');
    LayaChoiceOption(FQuestions.O['rule'], 'time_priority', 'Switch to price plus time');
    LayaChoiceOption(FQuestions.O['rule'], 'no_self_trade', 'Price plus time with self-trade prevention');
    AdviceWork;
    AdviceDone;
  except
    on E: Exception do LogLine('probe error: ' + E.ClassName + ': ' + E.Message);
  end;
end;

{ ------------------------------------------------------------------- files --- }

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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaMatchForm.SaveScreenshot;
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

procedure TLayaMatchForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaMatchForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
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
        Render;
        UpdateKpi;
        if FWantService then
          begin
            ServiceProbe;
            FRule := 2;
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

procedure TLayaMatchForm.FormCreate(Sender: TObject);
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

  BuildOrders;
  RunAll;
  FRule := 1;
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

  LogLine(Format('start     : 价格优先 %d 股/自成交 %d；价+时间 %d/%d；禁自成交 %d/%d；本机 %s',
    [FOut[0].Vol, FOut[0].SelfN, FOut[1].Vol, FOut[1].SelfN, FOut[2].Vol, FOut[2].SelfN, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaMatchForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaMatchForm.FormDestroy(Sender: TObject);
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

procedure TLayaMatchForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaMatchForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.

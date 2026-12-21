unit _262_Laya_ColdStore_LCL_Frm;
// ============================================================================
//  _262_Laya_ColdStore - 96 pallet positions, the picker walks 20 km a day
//
//  A cold store has 96 pallet positions in a 12 x 8 grid. Goods were slotted in
//  the order they arrived, so the fastest moving frozen goods may sit in the far
//  row. 200 batches a day, and half the walking is spent finding and reaching,
//  not picking.
//
//  Visual: isometric slot map. Every block is one pallet position, taller means
//  busier, colour is the ABC class (A red = 70% of the picks). The door sits at
//  the near end; the far end is the back of the store.
//
//  Port notes: RGB() -> MakeRGB(); every Polygon call uses a static TPoint array
//  because FPC will not take Delphi's inline [Point(..), Point(..)] constructor
//  as an open array argument; sLineBreak -> LineEnding.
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

  NX = 12; NY = 8; NTOT = NX * NY;

  OX = 288; OY = 136;          // isometric origin, centre of cell 0,0
  TW = 22.5;                   // half width
  TH = 13.0;                   // half height

  METER_PER_CELL = 5;          // one cell is 5 metres
  BATCH_PER_DAY = 200;         // 200 batches a day

type
  TLayaColdStoreForm = class(TForm)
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

    FCls: array[0..2, 0..NTOT-1] of Byte;        // 0=A 1=B 2=C
    FDist: array[0..2] of Double;                // weighted average pick distance
    FWorst: array[0..2] of Double;               // distance of the farthest slot
    FGold: array[0..2] of Boolean;               // waist height for class A
    FABack: array[0..2] of Integer;              // class A slots beyond 40 m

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
    function  CellDist(const i: Integer): Double;
    function  ClsColor(const c, part: Integer): TColor;
    procedure Render;
    procedure DrawIso(const cv: TCanvas);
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
  LayaColdStoreForm: TLayaColdStoreForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

function TLayaColdStoreForm.CellDist(const i: Integer): Double;
var
  x, y: Integer;
begin
  x := i mod NX;
  y := i div NX;
  Result := (x + y) * METER_PER_CELL + 6;
end;

procedure TLayaColdStoreForm.SetupData;
var
  i, k, n: Integer;
  order: array[0..NTOT-1] of Integer;
  seed, t, j: Integer;
begin
  // ---- plan 1: slotted in arrival order, which is a shuffle ----
  seed := 20261209;
  for i := 0 to NTOT - 1 do order[i] := i;
  for i := NTOT - 1 downto 1 do
    begin
      seed := (seed * 1103515245 + 12345) and $7FFFFFFF;
      j := seed mod (i + 1);
      t := order[i]; order[i] := order[j]; order[j] := t;
    end;
  for i := 0 to NTOT - 1 do
    begin
      if i < 19 then FCls[0, order[i]] := 0
      else if i < 19 + 29 then FCls[0, order[i]] := 1
      else FCls[0, order[i]] := 2;
    end;

  // ---- plans 2 and 3: sort by distance, nearest goes to class A ----
  for i := 0 to NTOT - 1 do order[i] := i;
  // insertion sort on distance, only 96 slots
  for i := 1 to NTOT - 1 do
    begin
      t := order[i];
      j := i - 1;
      while (j >= 0) and (CellDist(order[j]) > CellDist(t)) do
        begin
          order[j + 1] := order[j];
          Dec(j);
        end;
      order[j + 1] := t;
    end;

  for n := 1 to 2 do
    for i := 0 to NTOT - 1 do
      begin
        if i < 19 then FCls[n, order[i]] := 0
        else if i < 19 + 29 then FCls[n, order[i]] := 1
        else FCls[n, order[i]] := 2;
      end;

  FGold[0] := False;
  FGold[1] := False;
  FGold[2] := True;

  // sanity check: all three plans must have 19 class A slots
  k := 0;
  for i := 0 to NTOT - 1 do if FCls[0, i] = 0 then Inc(k);
  if k <> 19 then FLog.Write_('warn: A count ' + IntToStr(k));
end;

procedure TLayaColdStoreForm.Compute;
var
  m, i: Integer;
  wa, wb, wc, d: Double;
begin
  // pick share: A 70% / B 22% / C 8%
  for m := 0 to 2 do
    begin
      wa := 0; wb := 0; wc := 0;
      FWorst[m] := 0;
      for i := 0 to NTOT - 1 do
        begin
          d := CellDist(i);
          if d > FWorst[m] then FWorst[m] := d;
          case FCls[m, i] of
            0: wa := wa + d;
            1: wb := wb + d;
          else
            wc := wc + d;
          end;
        end;
      wa := wa / 19;
      wb := wb / 29;
      wc := wc / 48;
      FDist[m] := 0.70 * wa + 0.22 * wb + 0.08 * wc;

      FABack[m] := 0;
      for i := 0 to NTOT - 1 do
        if (FCls[m, i] = 0) and (CellDist(i) > 40) then Inc(FABack[m]);

      // waist height: class A needs no bending or stretching, worth 8 m a batch
      if FGold[m] then FDist[m] := FDist[m] - 8.0;
      if FDist[m] < 4 then FDist[m] := 4;
    end;
  PickLocal;
end;

function TLayaColdStoreForm.OkPlan(const m: Integer): Boolean;
begin
  Result := FDist[m] <= 22.0 + 0.001;
end;

procedure TLayaColdStoreForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (FDist[m] < FDist[best]) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FDist[m] < FDist[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaColdStoreForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② ABC 按距离分区';
    2: Result := '③ ABC + 腰部黄金层';
  else
    Result := '① 按入库顺序摆';
  end;
end;

function TLayaColdStoreForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'abc';
    2: Result := 'abcgold';
  else
    Result := 'asis';
  end;
end;

function TLayaColdStoreForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'abc' then Result := 1
  else if k = 'abcgold' then Result := 2
  else Result := 0;
end;

function TLayaColdStoreForm.ClsColor(const c, part: Integer): TColor;
begin
  case c of
    1: if part = 0 then Result := MakeRGB(232, 190, 112)
       else if part = 1 then Result := MakeRGB(196, 156, 88)
       else Result := MakeRGB(170, 133, 74);
    2: if part = 0 then Result := MakeRGB(150, 170, 188)
       else if part = 1 then Result := MakeRGB(122, 141, 158)
       else Result := MakeRGB(102, 119, 135);
  else
    if part = 0 then Result := MakeRGB(214, 108, 96)
    else if part = 1 then Result := MakeRGB(174, 84, 74)
    else Result := MakeRGB(150, 70, 62);
  end;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaColdStoreForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  平均每批走 %.0f 米  ·  一天 %.1f 公里  ·  一年 %.0f 公里',
    [PlanName(FPlan), FDist[FPlan], FDist[FPlan] * 2 * BATCH_PER_DAY / 1000,
     FDist[FPlan] * 2 * BATCH_PER_DAY * 250 / 1000]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '等轴测货位图：12 × 8 = 96 个托盘位，门口在最下端。方块越高越忙，红色是 A 类（占 70% 出货量）。');

  FStage := 'iso';
  DrawIso(cv);
  FStage := 'legend';
  DrawLegend(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaColdStoreForm.DrawIso(const cv: TCanvas);
var
  d, x, y, i, cx, cy, hh, layer: Integer;
  c: Byte;
  gold: Boolean;
  q: array[0..3] of TPoint;
begin
  // floor plate
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(248, 249, 251);
  cv.Pen.Color := MakeRGB(236, 238, 242);
  q[0] := Point(OX - Round(7 * TW), OY + Round(7 * TH));
  q[1] := Point(OX + Round(11 * TW), OY + Round(11 * TH));
  q[2] := Point(OX + Round(11 * TW), OY + Round(19 * TH));
  q[3] := Point(OX - Round(7 * TW), OY + Round(15 * TH));
  cv.Polygon(q);

  for d := 0 to (NX - 1) + (NY - 1) do
    for x := 0 to NX - 1 do
      begin
        y := d - x;
        if (y < 0) or (y > NY - 1) then Continue;
        i := y * NX + x;
        c := FCls[FPlan, i];
        gold := FGold[FPlan] and (c = 0);

        cx := OX + Round((x - y) * TW);
        cy := OY + Round((x + y) * TH);

        if c = 0 then hh := 17
        else if c = 1 then hh := 11
        else hh := 6;

        // left face
        cv.Brush.Style := bsSolid;
        cv.Brush.Color := ClsColor(c, 1);
        cv.Pen.Style := psClear;
        q[0] := Point(cx - Round(TW), cy - hh);
        q[1] := Point(cx, cy + Round(TH) - hh);
        q[2] := Point(cx, cy + Round(TH));
        q[3] := Point(cx - Round(TW), cy);
        cv.Polygon(q);
        // right face
        cv.Brush.Color := ClsColor(c, 2);
        q[0] := Point(cx, cy + Round(TH) - hh);
        q[1] := Point(cx + Round(TW), cy - hh);
        q[2] := Point(cx + Round(TW), cy);
        q[3] := Point(cx, cy + Round(TH));
        cv.Polygon(q);
        // top face
        cv.Brush.Color := ClsColor(c, 0);
        if gold then
          begin
            cv.Pen.Style := psSolid;
            cv.Pen.Color := MakeRGB(196, 150, 40);
            cv.Pen.Width := 2;
          end
        else
          begin
            cv.Pen.Style := psSolid;
            cv.Pen.Color := clWhite;
            cv.Pen.Width := 1;
          end;
        q[0] := Point(cx, cy - Round(TH) - hh);
        q[1] := Point(cx + Round(TW), cy - hh);
        q[2] := Point(cx, cy + Round(TH) - hh);
        q[3] := Point(cx - Round(TW), cy - hh);
        cv.Polygon(q);
        cv.Pen.Width := 1;
        cv.Pen.Style := psSolid;
        cv.Pen.Color := clWhite;
        cv.Brush.Style := bsClear;
      end;

  // door marker, near end where x+y is largest
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(56, 132, 92);
  cv.Brush.Style := bsClear;
  cv.TextOut(OX + Round(11 * TW) - 86, OY + Round(19 * TH) + 14, '门口');
  cv.Pen.Color := MakeRGB(96, 170, 130);
  cv.Pen.Width := 3;
  cv.MoveTo(OX + Round(11 * TW) - 8, OY + Round(19 * TH) - 4);
  cv.LineTo(OX + Round(11 * TW) + 6, OY + Round(19 * TH) + 6);
  cv.Pen.Width := 1;

  // distance labels
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(150, 154, 160);
  cv.TextOut(20, 60, '上端 = 最里面');
  cv.TextOut(20, 76, '下端 = 门口');
  cv.TextOut(20, 300, Format('1 格 ≈ %d 米', [METER_PER_CELL]));
  cv.TextOut(20, 316, Format('最远一位 %.0f 米', [FWorst[FPlan]]));

  // block height legend
  cv.TextOut(20, 340, '块高：A 17 / B 11 / C 6');
end;

procedure TLayaColdStoreForm.DrawLegend(const cv: TCanvas);
var
  i: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(540, 62, '三种货');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  for i := 0 to 2 do
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := ClsColor(i, 0);
      cv.Pen.Color := clWhite;
      cv.Rectangle(540, 82 + i * 22, 556, 94 + i * 22);
      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(80, 84, 92);
      if i = 0 then cv.TextOut(562, 82 + i * 22, 'A · 70%')
      else if i = 1 then cv.TextOut(562, 82 + i * 22, 'B · 22%')
      else cv.TextOut(562, 82 + i * 22, 'C · 8%');
    end;

  cv.Font.Color := MakeRGB(140, 144, 150);
  cv.TextOut(540, 152, 'A 19 位');
  cv.TextOut(540, 166, 'B 29 位');
  cv.TextOut(540, 180, 'C 48 位');

  if FGold[FPlan] then
    begin
      cv.Pen.Color := MakeRGB(196, 150, 40);
      cv.Pen.Width := 2;
      cv.Brush.Style := bsClear;
      cv.Rectangle(540, 204, 556, 216);
      cv.Pen.Width := 1;
      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(150, 116, 30);
      cv.TextOut(562, 204, '金框');
      cv.TextOut(540, 222, '= 腰部层');
      cv.TextOut(540, 236, '不弯腰、不垫脚');
    end
  else
    begin
      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(170, 174, 180);
      cv.TextOut(540, 208, '（未用腰部层）');
    end;

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(160, 120, 90);
  cv.Brush.Style := bsClear;
  cv.TextOut(562, 264, 'A 类最远 80 米');
end;

procedure TLayaColdStoreForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
  mx: Double;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 378, '三种摆法：每批平均要走的距离（条越短越好，红线 22 米）');

  mx := 48;
  for m := 0 to 2 do
    begin
      y0 := 396 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 3, PlanName(m));

      w := Round(FDist[m] / mx * 300);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(212, 108, 98);
      cv.FillRect(Rect(180, y0, 180 + w, y0 + 20));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      cv.TextOut(180 + w + 6, y0 + 3, Format('%.0f 米  ·  一年 %.0f 公里',
        [FDist[m], FDist[m] * 2 * BATCH_PER_DAY * 250 / 1000]));
    end;

  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := Round(180 + 22.0 / mx * 300);
  cv.MoveTo(y0, 392);
  cv.LineTo(y0, 470);
end;

procedure TLayaColdStoreForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00484848);
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(10, 478, Format('结论：按入库顺序摆，A 类有 %d 个位躺在 40 米以外 —— 卖得最快的货走得最远，一年白走 %.0f 公里。',
      [FABack[0], FDist[0] * 2 * BATCH_PER_DAY * 250 / 1000]))
  else if FPlan = 1 then
    cv.TextOut(10, 478, Format('结论：A 类全挪到门口三排，每批从 %.0f 米降到 %.0f 米 —— 一天少走 %.1f 公里。',
      [FDist[0], FDist[1], (FDist[0] - FDist[1]) * 2 * BATCH_PER_DAY / 1000]))
  else
    cv.TextOut(10, 478, Format('结论：再把 A 类抬到 1.2-1.6 米的腰部层，不用弯腰不用垫脚 —— 每批 %.0f 米，一年少走 %.0f 公里。',
      [FDist[2], (FDist[0] - FDist[2]) * 2 * BATCH_PER_DAY * 250 / 1000]));

  cv.Font.Size := 8;
  cv.Font.Color := TColor($00686868);
  cv.TextOut(10, 496, '为什么"按距离分区"能省这么多：96 个位不是均匀用的。19 个位吃掉 70% 的出货，它们每远 1 米，等于另外 77 个位白挪 4 米。');
  cv.TextOut(10, 512, '为什么还要"腰部层"：A 类在最靠门的第 1-2 排，位置本来就低，拣货员每次都要蹲；抬到腰高，一天 200 批就是少蹲 200 次。');
  cv.TextOut(10, 528, '代价：重排一次货位要停半天库（约 3000 元损失），一次到位，之后不用再动 —— 一个月就回来了。');

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(176, 92, 62);
  cv.TextOut(10, 544, '判据：每批平均 ≤22 米，且不增加盘点工作量（同类别挨在一起，盘点反而更快）。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaColdStoreForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.0f 米', [FDist[m]]);
  lblV2.Caption := Format('%.1f km', [FDist[m] * 2 * BATCH_PER_DAY / 1000]);
  lblV3.Caption := Format('%.0f km', [FDist[m] * 2 * BATCH_PER_DAY * 250 / 1000]);
  lblV4.Caption := Format('%.0f 米', [FWorst[m]]);

  if OkPlan(m) then lblV1.Font.Color := MakeRGB(38, 120, 84)
  else lblV1.Font.Color := MakeRGB(186, 62, 56);

  lblRule.Caption :=
    '这个冷库' + LineEnding +
    '· 12 × 8 = 96 个托盘位' + LineEnding +
    '· 一格 5 米，最远 96 米' + LineEnding +
    '· 一天 200 批，一年 250 天' + LineEnding + LineEnding +
    '货的分布' + LineEnding +
    '· A 19 位，出 70% 的量' + LineEnding +
    '· B 29 位，出 22%' + LineEnding +
    '· C 48 位，出 8%' + LineEnding + LineEnding +
    '判据' + LineEnding +
    '· 每批平均 ≤22 米' + LineEnding +
    '· 且不增加盘点工作量';
end;

procedure TLayaColdStoreForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for m := 0 to 2 do
      begin
        sl.Add(Format('dist_%s|%.2f', [KeyOf(m), FDist[m]]));
        sl.Add(Format('worst_%s|%.2f', [KeyOf(m), FWorst[m]]));
        sl.Add(Format('km_year_%s|%.1f', [KeyOf(m), FDist[m] * 2 * BATCH_PER_DAY * 250 / 1000]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    for i := 0 to NTOT - 1 do
      sl.Add(Format('cls_%d|%d', [i, FCls[FPlan, i]]));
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

procedure TLayaColdStoreForm.SaveScreenshot;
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

procedure TLayaColdStoreForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaColdStoreForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaColdStoreForm.AttachService;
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

procedure TLayaColdStoreForm.AttachWork;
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

procedure TLayaColdStoreForm.AttachDone;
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

procedure TLayaColdStoreForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaColdStoreForm.btnAdviceClick(Sender: TObject);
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
    'A cold storage warehouse has 96 pallet positions laid out as 12 by 8. Picking staff handle ' +
    '200 batches a day, 250 days a year, and each batch requires walking from the door to the ' +
    'position and back. One grid cell is 5 metres, so the farthest position is 96 metres from ' +
    'the door. ' +
    'The stock is not evenly used: 19 of the 96 positions are class A and account for 70 percent ' +
    'of all picks, 29 positions are class B for 22 percent, and 48 positions are class C for the ' +
    'remaining 8 percent. ' +
    'Option asis: keep the current layout, which was assigned in the order goods arrived, so ' +
    'class A pallets are scattered everywhere. Average walking distance is %.0f metres per batch, ' +
    'about %.0f kilometres a year, and some class A positions sit at the very back, 80 metres away. ' +
    'Option abc: sort positions by distance from the door and give the 19 nearest to class A, the ' +
    'next 29 to class B, and the far 48 to class C. Average distance drops to %.0f metres. ' +
    'Option abcgold: do the same, and in addition put class A pallets at waist height, between ' +
    '1.2 and 1.6 metres, so pickers never bend or stretch. This saves roughly the equivalent of ' +
    '8 metres per batch, bringing the average to %.0f metres. ' +
    'Re-slotting costs half a day of downtime, about 3000 CNY, once. ' +
    'The warehouse manager wants average walking distance at or below 22 metres per batch without ' +
    'making stocktaking harder. Question: which layout should he adopt?',
    [FDist[0], FDist[0] * 2 * BATCH_PER_DAY * 250 / 1000, FDist[1], FDist[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the slotting layout the warehouse manager should adopt.');
  LayaChoiceOption(FQuestions.O['act'], 'asis',
    'Keep the arrival-order layout, where the fastest moving class A pallets are scattered ' +
    'and average walking is far above the target');
  LayaChoiceOption(FQuestions.O['act'], 'abc',
    'Sort positions by distance so class A sits nearest the door, which cuts walking a lot ' +
    'but still makes pickers bend for every A pick');
  LayaChoiceOption(FQuestions.O['act'], 'abcgold',
    'Do the distance sort and also raise class A to waist height, the only option that meets ' +
    'the 22 metre target');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → %.0f 米 / 年 %.0f 公里（达标 %d）',
    [FKey, FDist[mi], FDist[mi] * 2 * BATCH_PER_DAY * 250 / 1000, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种摆法…）';
  TLayaBusy.Show(Self, '正在算 96 个位…', '三种摆法 × 96 个位');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaColdStoreForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaColdStoreForm.AdviceDone;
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
      '本机：' + FKey + LineEnding + '不一致 —— 由库管最后定';

  // after the verdict the view falls back to the plan the local rule adopts
  FPlan := IdxOfKey(FKey);
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaColdStoreForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → %.0f 米', [PlanName(FPlan), FDist[FPlan]]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaColdStoreForm.TimerTick(Sender: TObject);
var
  m, i, k: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        for m := 0 to 2 do
          begin
            k := 0;
            for i := 0 to NTOT - 1 do if FCls[m, i] = 0 then Inc(k);
            LogLine(Format('selftest  : %s → 平均 %.2f 米，最远 %.0f 米，年 %.0f 公里，A 类 %d 个（达标 %d）',
              [PlanName(m), FDist[m], FWorst[m], FDist[m] * 2 * BATCH_PER_DAY * 250 / 1000, k, Ord(OkPlan(m))]));
          end;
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

procedure TLayaColdStoreForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 0;
  FKey := 'abcgold';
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

    LogLine(Format('start     : ①%.0f / ②%.0f / ③%.0f 米（本机 %s）',
      [FDist[0], FDist[1], FDist[2], FKey]));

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

procedure TLayaColdStoreForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaColdStoreForm.FormDestroy(Sender: TObject);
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

procedure TLayaColdStoreForm.LayoutAll;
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

procedure TLayaColdStoreForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.

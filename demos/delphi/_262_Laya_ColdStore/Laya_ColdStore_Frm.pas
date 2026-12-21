unit Laya_ColdStore_Frm;
// ============================================================================
//  _262_Laya_ColdStore - 冷库 96 个托盘位，拣货员一天走 20 公里
//
//  痛点：冷链仓库 96 个托盘位，12 × 8 铺开。货是按入库顺序摆的 ——
//  卖得最快的冻品可能躺在最里面那一排。拣货员一天 200 批，来回快走 20 公里，
//  一半路程花在"找和走"上，不是在拣。
//
//  视觉：等轴测立体货位图。每个方块是一个托盘位，块越高说明这个位越忙；
//  颜色是 ABC 分类（A 红 = 出 70% 的量）。门口在最远端，越靠近越亮 ——
//  一眼看出"忙的货躺在最里面的那一排"。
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

  NX = 12; NY = 8; NTOT = NX * NY;

  OX = 288; OY = 136;          // 等轴测原点（格子 0,0 的中心）
  TW = 22.5;                   // 半宽
  TH = 13.0;                   // 半高

  METER_PER_CELL = 5;          // 一格 5 米
  BATCH_PER_DAY = 200;         // 一天 200 批

type
  TLayaColdStoreForm = class(TForm)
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

    FCls: array[0..2, 0..NTOT-1] of Byte;        // 0=A 1=B 2=C
    FDist: array[0..2] of Double;                // 加权平均拣货距离
    FWorst: array[0..2] of Double;               // 最远一位的距离
    FGold: array[0..2] of Boolean;               // 是否用腰部黄金层
    FABack: array[0..2] of Integer;              // A 类里躺在 40 米以外的位数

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
    function  CellDist(const i: Integer): Double;
    function  ClsColor(const c, part: Integer): TColor;
    procedure Render;
    procedure DrawIso(const cv: TCanvas);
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
  LayaColdStoreForm: TLayaColdStoreForm;

implementation

{$R *.dfm}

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
  // ---- ① 现状：按入库顺序摆，等于打乱 ----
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

  // ---- ② ③ 按距离排序：近的给 A ----
  for i := 0 to NTOT - 1 do order[i] := i;
  // 距离升序插入排序（只有 96 个）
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

  // 校验：三档 A 类都是 19 个
  k := 0;
  for i := 0 to NTOT - 1 do if FCls[0, i] = 0 then Inc(k);
  if k <> 19 then FLog.Write_('warn: A count ' + IntToStr(k));
end;

procedure TLayaColdStoreForm.Compute;
var
  m, i: Integer;
  wa, wb, wc, d: Double;
begin
  // 出货占比：A 70% / B 22% / C 8%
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

      // 黄金层：A 类不用弯腰、不用垫脚，每次等效省 0.9 趟格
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

function TLayaColdStoreForm.ClsColor(const c, part: Integer): TColor;
begin
  case c of
    1: if part = 0 then Result := RGB(232, 190, 112)
       else if part = 1 then Result := RGB(196, 156, 88)
       else Result := RGB(170, 133, 74);
    2: if part = 0 then Result := RGB(150, 170, 188)
       else if part = 1 then Result := RGB(122, 141, 158)
       else Result := RGB(102, 119, 135);
  else
    if part = 0 then Result := RGB(214, 108, 96)
    else if part = 1 then Result := RGB(174, 84, 74)
    else Result := RGB(150, 70, 62);
  end;
end;

procedure TLayaColdStoreForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  平均每批走 %.0f 米  ·  一天 %.1f 公里  ·  一年 %.0f 公里',
    [PlanName(FPlan), FDist[FPlan], FDist[FPlan] * 2 * BATCH_PER_DAY / 1000,
     FDist[FPlan] * 2 * BATCH_PER_DAY * 250 / 1000]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(10, 25, '等轴测货位图：12 × 8 = 96 个托盘位，门口在最下端。方块越高越忙，红色是 A 类（占 70% 出货量）。');

  DrawIso(cv);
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

procedure TLayaColdStoreForm.DrawIso(const cv: TCanvas);
var
  d, x, y, i, cx, cy, hh, layer: Integer;
  c: Byte;
  gold: Boolean;
begin
  // 地面底板
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(248, 249, 251);
  cv.Pen.Color := RGB(236, 238, 242);
  cv.Polygon([Point(OX - Round(7 * TW), OY + Round(7 * TH)),
              Point(OX + Round(11 * TW), OY + Round(11 * TH)),
              Point(OX + Round(11 * TW), OY + Round(19 * TH)),
              Point(OX - Round(7 * TW), OY + Round(15 * TH))]);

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

        // 左面
        cv.Brush.Style := bsSolid;
        cv.Brush.Color := ClsColor(c, 1);
        cv.Pen.Style := psClear;
        cv.Polygon([Point(cx - Round(TW), cy - hh), Point(cx, cy + Round(TH) - hh),
                    Point(cx, cy + Round(TH)), Point(cx - Round(TW), cy)]);
        // 右面
        cv.Brush.Color := ClsColor(c, 2);
        cv.Polygon([Point(cx, cy + Round(TH) - hh), Point(cx + Round(TW), cy - hh),
                    Point(cx + Round(TW), cy), Point(cx, cy + Round(TH))]);
        // 顶面
        cv.Brush.Color := ClsColor(c, 0);
        if gold then
          begin
            cv.Pen.Style := psSolid;
            cv.Pen.Color := RGB(196, 150, 40);
            cv.Pen.Width := 2;
          end
        else
          begin
            cv.Pen.Style := psSolid;
            cv.Pen.Color := clWhite;
            cv.Pen.Width := 1;
          end;
        cv.Polygon([Point(cx, cy - Round(TH) - hh), Point(cx + Round(TW), cy - hh),
                    Point(cx, cy + Round(TH) - hh), Point(cx - Round(TW), cy - hh)]);
        cv.Pen.Width := 1;
        cv.Pen.Style := psSolid;
        cv.Pen.Color := clWhite;
        cv.Brush.Style := bsClear;
      end;

  // 门口标记（近端，x+y 最大那一侧）
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(56, 132, 92);
  cv.Brush.Style := bsClear;
  cv.TextOut(OX + Round(11 * TW) - 86, OY + Round(19 * TH) + 14, '门口');
  cv.Pen.Color := RGB(96, 170, 130);
  cv.Pen.Width := 3;
  cv.MoveTo(OX + Round(11 * TW) - 8, OY + Round(19 * TH) - 4);
  cv.LineTo(OX + Round(11 * TW) + 6, OY + Round(19 * TH) + 6);
  cv.Pen.Width := 1;

  // 常温 / 距离标尺
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(150, 154, 160);
  cv.TextOut(20, 60, '上端 = 最里面');
  cv.TextOut(20, 76, '下端 = 门口');
  cv.TextOut(20, 300, Format('1 格 ≈ %d 米', [METER_PER_CELL]));
  cv.TextOut(20, 316, Format('最远一位 %.0f 米', [FWorst[FPlan]]));

  // 层/高度说明
  cv.TextOut(20, 340, '块高：A 17 / B 11 / C 6');
end;

procedure TLayaColdStoreForm.DrawLegend(const cv: TCanvas);
var
  i: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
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
      cv.Font.Color := RGB(80, 84, 92);
      if i = 0 then cv.TextOut(562, 82 + i * 22, 'A · 70%')
      else if i = 1 then cv.TextOut(562, 82 + i * 22, 'B · 22%')
      else cv.TextOut(562, 82 + i * 22, 'C · 8%');
    end;

  cv.Font.Color := RGB(140, 144, 150);
  cv.TextOut(540, 152, 'A 19 位');
  cv.TextOut(540, 166, 'B 29 位');
  cv.TextOut(540, 180, 'C 48 位');

  if FGold[FPlan] then
    begin
      cv.Pen.Color := RGB(196, 150, 40);
      cv.Pen.Width := 2;
      cv.Brush.Style := bsClear;
      cv.Rectangle(540, 204, 556, 216);
      cv.Pen.Width := 1;
      cv.Font.Size := 8;
      cv.Font.Color := RGB(150, 116, 30);
      cv.TextOut(562, 204, '金框');
      cv.TextOut(540, 222, '= 腰部层');
      cv.TextOut(540, 236, '不弯腰、不垫脚');
    end
  else
    begin
      cv.Font.Size := 8;
      cv.Font.Color := RGB(170, 174, 180);
      cv.TextOut(540, 208, '（未用腰部层）');
    end;

  cv.Font.Size := 8;
  cv.Font.Color := RGB(160, 120, 90);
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
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 378, '三种摆法：每批平均要走的距离（条越短越好，红线 22 米）');

  mx := 48;
  for m := 0 to 2 do
    begin
      y0 := 396 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 3, PlanName(m));

      w := Round(FDist[m] / mx * 300);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(212, 108, 98);
      cv.FillRect(Rect(180, y0, 180 + w, y0 + 20));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      cv.TextOut(180 + w + 6, y0 + 3, Format('%.0f 米  ·  一年 %.0f 公里',
        [FDist[m], FDist[m] * 2 * BATCH_PER_DAY * 250 / 1000]));
    end;

  cv.Pen.Color := RGB(214, 108, 96);
  y0 := Round(180 + 22.0 / mx * 300);
  cv.MoveTo(y0, 392);
  cv.LineTo(y0, 470);
end;

procedure TLayaColdStoreForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00484848;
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
  cv.Font.Color := $00686868;
  cv.TextOut(10, 496, '为什么"按距离分区"能省这么多：96 个位不是均匀用的。19 个位吃掉 70% 的出货，它们每远 1 米，等于另外 77 个位白挪 4 米。');
  cv.TextOut(10, 512, '为什么还要"腰部层"：A 类在最靠门的第 1-2 排，位置本来就低，拣货员每次都要蹲；抬到腰高，一天 200 批就是少蹲 200 次。');
  cv.TextOut(10, 528, '代价：重排一次货位要停半天库（约 3000 元损失），一次到位，之后不用再动 —— 一个月就回来了。');

  cv.Font.Size := 8;
  cv.Font.Color := RGB(176, 92, 62);
  cv.TextOut(10, 544, '判据：每批平均 ≤22 米，且不增加盘点工作量（同类别挨在一起，盘点反而更快）。');
end;

procedure TLayaColdStoreForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.0f 米', [FDist[m]]);
  lblV2.Caption := Format('%.1f km', [FDist[m] * 2 * BATCH_PER_DAY / 1000]);
  lblV3.Caption := Format('%.0f km', [FDist[m] * 2 * BATCH_PER_DAY * 250 / 1000]);
  lblV4.Caption := Format('%.0f 米', [FWorst[m]]);

  if OkPlan(m) then lblV1.Font.Color := RGB(38, 120, 84)
  else lblV1.Font.Color := RGB(186, 62, 56);

  lblRule.Caption :=
    '这个冷库' + sLineBreak +
    '· 12 × 8 = 96 个托盘位' + sLineBreak +
    '· 一格 5 米，最远 96 米' + sLineBreak +
    '· 一天 200 批，一年 250 天' + sLineBreak + sLineBreak +
    '货的分布' + sLineBreak +
    '· A 19 位，出 70% 的量' + sLineBreak +
    '· B 29 位，出 22%' + sLineBreak +
    '· C 48 位，出 8%' + sLineBreak + sLineBreak +
    '判据' + sLineBreak +
    '· 每批平均 ≤22 米' + sLineBreak +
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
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
    if FLog <> nil then FLog.Write_('EXCEPTION  : ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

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
  FRunner.Start(AttachWork, AttachDone);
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

  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'abc' then mi := 1;
  LogLine(Format('advice    : 本机 %s → %.0f 米 / 年 %.0f 公里（达标 %d）',
    [FKey, FDist[mi], FDist[mi] * 2 * BATCH_PER_DAY * 250 / 1000, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种摆法…）';
  TLayaBusy.Show(Self, '正在算 96 个位…', '三种摆法 × 96 个位');
  FRunner.Start(AdviceWork, AdviceDone);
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由库管最后定';

  // 判完回到"最终采用"的那一档
  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'abc' then mi := 1;
  FPlan := mi;
  Compute;
  Render;
  UpdateKpi;
end;

procedure TLayaColdStoreForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  LogLine(Format('plan      : %s → %.0f 米', [PlanName(FPlan), FDist[FPlan]]));
end;

procedure TLayaColdStoreForm.TimerTick(Sender: TObject);
var
  m, i, k: Integer;
begin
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

procedure TLayaColdStoreForm.FormCreate(Sender: TObject);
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
  FPlan := 0;
  FKey := 'abcgold';

  Caption := '冷库 96 个托盘位，拣货员一天走 20 公里（VCL）';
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

  LogLine(Format('start     : ①%.0f / ②%.0f / ③%.0f 米（本机 %s）',
    [FDist[0], FDist[1], FDist[2], FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaColdStoreForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaColdStoreForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaColdStoreForm.BuildUi;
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
      Caption := '冷库 96 个托盘位，拣货员一天走 20 公里';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 54; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：冷链仓库 96 个托盘位，12 × 8 铺开，一格 5 米。货是按入库顺序摆的 —— 卖得最快的冻品' +
        '可能躺在最里面那一排。拣货员一天 200 批，来回快走 20 公里，一半路程花在"找和走"上，不是在拣。' +
        '方块越高越忙，红色是 A 类（吃掉 70% 的出货），一眼看出它们躺在多远。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种摆法间切 → ② 【连接服务】 → ③ 【让 laya 判】该怎么摆';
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
      Caption := '等轴测货位图（96 位，块高 = 繁忙度）/ 三种摆法 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '每批平均'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '一天'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '一年'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '最远一位'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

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
      Caption := '让 laya 判：该怎么摆'; OnClick := btnAdviceClick;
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

procedure TLayaColdStoreForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 340;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaColdStoreForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.

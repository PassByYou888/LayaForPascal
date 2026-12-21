unit Laya_CellPack_Frm;
// ============================================================================
//  _237_Laya_CellPack - 电芯分档配组：组内极差 vs 成组率
//
//  行业痛点：电池包是 16 串，木桶效应下整包容量由最弱那串决定。来料 240 颗，
//  容量/内阻/自放电都有分布，配组时"卡太紧"→ 剩一堆甩尾料，"放太松"→ 组内
//  极差大、循环几圈就木桶塌。真正的决策是：极差上限放在哪，成组率与质量才平衡。
//
//  这台把三件事摆一起：
//    1. 来料散点（容量 × 内阻），按容量档上色，配上的圈出来；
//    2. 每个电池包 16 串的容量条，直接看组内极差和木桶容量；
//    3. 极差上限 → 可成组数 的台阶曲线，找"再松一点也换不来一组"的拐点。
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
  NCELL = 240;             // 来料颗数
  NSERIES = 16;            // 每包串数
  NSCEN = 22;              // 极差上限档数（0.20..1.25 Ah）
  RMIN = 0.20;
  RSTEP = 0.05;
  CAP_MU = 52.0;  CAP_SD = 0.55;
  IR_MU = 18.5;   IR_SD = 1.20;

type
  TCell = record
    Cap, IR: Double;
    Grp: Integer;          // -1 = 未成组
  end;

  TLayaCellForm = class(TForm)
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

    FCells: array[0..NCELL - 1] of TCell;
    FPackIdx: array[0..NCELL - 1] of Integer;   // 每个 cell 属于第几组（-1 无）
    FPackCap: array[0..NCELL div NSERIES] of array[0..NSERIES - 1] of Double;
    NPack, NSingle: Integer;                     // 成组数 / 甩尾颗数
    FAvgRange, FBucket, FCapMin, FCapMax: Double;
    FScene: Integer;                             // 当前极差上限档
    FScPack, FScSingle: array[0..NSCEN - 1] of Integer;
    FScRange: array[0..NSCEN - 1] of Double;
    FLayaPick: string;
    FTopProb: Double;
    FDragging: Boolean;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    btnLoose, btnTight, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure BuildCells;
    function  SceneLimit(const i: Integer): Double;
    procedure PackAt(const i: Integer);
    procedure ScanScenes;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    function  LocalKey: string;
    function  VerdictText: string;
    function  ScPx(const i: Integer): Integer;
    function  ScFromPx(const X: Integer): Integer;
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnLooseClick(Sender: TObject);
    procedure btnTightClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaCellForm: TLayaCellForm;

implementation

{$R *.dfm}

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

function Lcg01(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFFFF) / 16777216.0;
end;

function GaussRnd(var s: Cardinal; const Mean, Sd: Double): Double;
var
  u1, u2: Double;
begin
  u1 := Lcg01(s);
  if u1 < 1E-12 then u1 := 1E-12;
  u2 := Lcg01(s);
  Result := Mean + Sd * Sqrt(-2 * Ln(u1)) * Cos(2 * Pi * u2);
end;

function TLayaCellForm.SceneLimit(const i: Integer): Double;
begin
  Result := RMIN + i * RSTEP;
end;

procedure TLayaCellForm.BuildCells;
var
  i: Integer;
  rnd: Cardinal;
begin
  rnd := 20261209;
  for i := 0 to NCELL - 1 do
    begin
      FCells[i].Cap := GaussRnd(rnd, CAP_MU, CAP_SD);
      FCells[i].IR := GaussRnd(rnd, IR_MU, IR_SD);
      FCells[i].Grp := -1;
      FPackIdx[i] := -1;
    end;
end;

// 配组：容量按 limit 宽切档（同档才能同包），档内按容量升序每 16 串成一包，
// 档内凑不满 16 串的整批退回，成为甩尾料。上限越宽 → 档越少 → 成组率越高、极差越大。
procedure TLayaCellForm.PackAt(const i: Integer);
var
  order: array[0..NCELL - 1] of Integer;
  binOf: array[0..NCELL - 1] of Integer;
  j, k, b, n, nb, npk, nm, lo, hi, side: Integer;
  mem: array[0..NCELL - 1] of Integer;
  tmp: Integer;
  lim, cmin, cmax, mn, mx, sumRange: Double;
begin
  // 容量升序（插入排序，240 个无所谓）
  for j := 0 to NCELL - 1 do
    begin
      order[j] := j;
      FPackIdx[j] := -1;
    end;
  for j := 1 to NCELL - 1 do
    begin
      tmp := order[j];
      k := j - 1;
      while (k >= 0) and (FCells[order[k]].Cap > FCells[tmp].Cap) do
        begin
          order[k + 1] := order[k];
          Dec(k);
        end;
      order[k + 1] := tmp;
    end;

  lim := SceneLimit(i);
  cmin := FCells[order[0]].Cap;
  cmax := FCells[order[NCELL - 1]].Cap;
  nb := Trunc((cmax - cmin) / lim) + 1;
  if nb > 96 then nb := 96;
  for j := 0 to NCELL - 1 do
    begin
      b := Trunc((FCells[j].Cap - cmin) / lim);
      if b < 0 then b := 0;
      if b > nb - 1 then b := nb - 1;
      binOf[j] := b;
    end;

  npk := 0;
  for b := 0 to nb - 1 do
    begin
      // 先把这一档的成员按容量升序收进 mem
      nm := 0;
      for j := 0 to NCELL - 1 do
        begin
          k := order[j];
          if binOf[k] = b then
            begin
              mem[nm] := k;
              Inc(nm);
            end;
        end;
      // 再从两头往中间取：一包故意吃满这一档的上下限，极差才真的等于档宽
      lo := 0; hi := nm - 1; n := 0; side := 0;
      while lo <= hi do
        begin
          if side = 0 then
            begin
              k := mem[lo]; Inc(lo);
            end
          else
            begin
              k := mem[hi]; Dec(hi);
            end;
          side := 1 - side;
          FPackCap[npk][n] := FCells[k].Cap;
          FPackIdx[k] := npk;
          Inc(n);
          if n >= NSERIES then
            begin
              Inc(npk);
              n := 0;
              if npk >= NCELL div NSERIES then Break;
            end;
        end;
      // 这一档剩下的零头凑不满一包：整批退回当甩尾
      if n > 0 then
        for j := 0 to NCELL - 1 do
          begin
            k := order[j];
            if (binOf[k] = b) and (FPackIdx[k] = npk) then FPackIdx[k] := -1;
          end;
    end;

  NPack := npk;
  NSingle := 0;
  for j := 0 to NCELL - 1 do
    if FPackIdx[j] < 0 then Inc(NSingle);

  sumRange := 0;
  FBucket := 1E9;
  for k := 0 to NPack - 1 do
    begin
      mn := FPackCap[k][0]; mx := FPackCap[k][0];
      for n := 1 to NSERIES - 1 do
        begin
          if FPackCap[k][n] < mn then mn := FPackCap[k][n];
          if FPackCap[k][n] > mx then mx := FPackCap[k][n];
        end;
      sumRange := sumRange + (mx - mn);
      if mn < FBucket then FBucket := mn;
    end;
  if NPack > 0 then FAvgRange := sumRange / NPack
  else
    begin
      FAvgRange := 0;
      FBucket := 0;
    end;
end;
procedure TLayaCellForm.ScanScenes;
var
  i: Integer;
begin
  for i := 0 to NSCEN - 1 do
    begin
      PackAt(i);
      FScPack[i] := NPack;
      FScSingle[i] := NSingle;
      FScRange[i] := FAvgRange;
    end;
  PackAt(FScene);
end;

function TLayaCellForm.LocalKey: string;
var
  best, i: Integer;
begin
  // 拐点：再放宽一档也换不来一组，就该收手
  best := 0;
  for i := 1 to NSCEN - 1 do
    if FScPack[i] > FScPack[best] then best := i;
  // 档位越小 = 上限卡得越紧；越大 = 放得越松
  if FScene <= best - 3 then Result := 'tight'
  else if FScene >= best + 3 then Result := 'loose'
end;

function TLayaCellForm.VerdictText: string;
var
  gainOne, i: Integer;
  extra: Double;
begin
  gainOne := 0;
  for i := FScene + 1 to NSCEN - 1 do
    if FScPack[i] > FScPack[FScene] then
      begin
        gainOne := i;
        Break;
      end;
  if FScene >= NSCEN - 1 then
    Result := Format('极差上限 %.2f Ah：已放到全量最松，成组 %d，甩尾 %d 颗', [SceneLimit(FScene), NPack, NSingle])
  else if gainOne = 0 then
  begin
    extra := FScPack[NSCEN - 1] - FScPack[FScene];
    Result := Format('极差上限 %.2f Ah：再放宽到底也只多 %d 组，已经卡到边际上了', [SceneLimit(FScene), Round(extra)]);
  end
  else
    Result := Format('极差上限 %.2f Ah：成组 %d（甩尾 %d 颗）；放宽到 %.2f 才多 1 组，代价是极差 +%.2f Ah',
      [SceneLimit(FScene), NPack, NSingle, SceneLimit(gainOne), FScRange[gainOne] - FScRange[FScene]]);
end;

{ ------------------------------------------------------------------ 画 --- }

procedure TLayaCellForm.Render;
var
  cv: TCanvas;
  i, j, p, n, x, y, x0, x1, y0, y1, base, top, bx, bw: Integer;
  cmn, cmx, imn, imx, v, mn, mx: Double;
  ymin, ymax: Integer;
  r: TRect;
  col: TColor;
begin
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 9;
  cv.Font.Color := $002B2B2B;

  cv.Font.Size := 12; cv.Font.Style := [fsBold];
  cv.TextOut(16, 6, '电芯分档配组 —— 卡太紧剩料，放太松木桶塌');
  cv.Font.Size := 8; cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(16, 28, Format('来料 %d 颗，每包 %d 串；容量 N(%.1f, %.2f) Ah，内阻 N(%.1f, %.1f) mΩ；当前极差上限 %.2f Ah',
    [NCELL, NSERIES, CAP_MU, CAP_SD, IR_MU, IR_SD, SceneLimit(FScene)]));

  // ---------------- 左：来料散点 ----------------
  cv.Font.Size := 9; cv.Font.Style := [fsBold];
  cv.TextOut(16, 46, '来料散点（容量 × 内阻）');
  cv.Font.Size := 8; cv.Font.Style := [];

  x0 := 62; x1 := 300; y0 := 80; y1 := 292;
  cmn := CAP_MU - 3 * CAP_SD; cmx := CAP_MU + 3 * CAP_SD;
  imn := IR_MU - 3 * IR_SD; imx := IR_MU + 3 * IR_SD;
  cv.Pen.Color := $00E8E8E8;
  for i := 0 to 3 do
    begin
      y := y1 - Round(i / 3 * (y1 - y0));
      cv.MoveTo(x0, y); cv.LineTo(x1, y);
      x := x0 + Round(i / 3 * (x1 - x0));
      cv.MoveTo(x, y0); cv.LineTo(x, y1);
    end;
  cv.Font.Color := $00A0A0A0;
  cv.TextOut(28, y1 - 6, Format('%.0f', [imn]));
  cv.TextOut(28, y0 - 6, Format('%.0f', [imx]));
  cv.TextOut(x0 - 4, y1 + 4, Format('%.1f', [cmn]));
  cv.TextOut(x1 - 24, y1 + 4, Format('%.1f', [cmx]));
  cv.TextOut(24, 64, '内阻 mΩ');

  for i := 0 to NCELL - 1 do
    begin
      x := x0 + Round((FCells[i].Cap - cmn) / (cmx - cmn) * (x1 - x0));
      y := y1 - Round((FCells[i].IR - imn) / (imx - imn) * (y1 - y0));
      if FPackIdx[i] >= 0 then
        begin
          // 已配组：按组号换色，圈实心
          p := FPackIdx[i];
          case p mod 5 of
            0: col := $0030A040;
            1: col := $003090C0;
            2: col := $00B08030;
            3: col := $007040A0;
          else
            col := $00505050;
          end;
          cv.Brush.Color := col; cv.Brush.Style := bsSolid;
          cv.Ellipse(x - 3, y - 3, x + 3, y + 3);
        end
      else
        begin
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := $00D8D8D8;
          cv.Ellipse(x - 2, y - 2, x + 2, y + 2);
        end;
    end;
  cv.Brush.Style := bsClear;
  cv.Font.Color := $00808080;
  cv.TextOut(24, 314, '灰点 = 甩尾未成组；彩点 = 已配入某包（同色一包）');

  // ---------------- 右：每包 16 串 ----------------
  cv.Font.Size := 9; cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(330, 46, Format('前 %d 包：每包 16 串容量', [Min(NPack, 8)]));
  cv.Font.Size := 8; cv.Font.Style := [];
  if NPack = 0 then
    begin
      cv.Font.Color := $002020C0;
      cv.TextOut(340, 130, '这一档一组都配不出来：极差上限太紧了。');
      cv.TextOut(340, 150, '往右拖曲线放松一点，或直接点【放宽】。');
    end;
  for p := 0 to Min(NPack, 8) - 1 do
    begin
      bx := 330 + p * 37;
      // 该包的容量范围映射到 70..300
      mn := FPackCap[p][0]; mx := FPackCap[p][0];
      for n := 1 to NSERIES - 1 do
        begin
          if FPackCap[p][n] < mn then mn := FPackCap[p][n];
          if FPackCap[p][n] > mx then mx := FPackCap[p][n];
        end;
      for n := 0 to NSERIES - 1 do
        begin
          v := (FPackCap[p][n] - (CAP_MU - 1.1)) / 2.2;     // 纵轴只放大到 50.9..53.1，包间可比
          if v < 0 then v := 0;
          if v > 1 then v := 1;
          y := 288 - Round(v * 208);
          cv.Brush.Color := $0090B8A0;
          cv.Brush.Style := bsSolid;
          cv.FillRect(Rect(bx, y, bx + 20, 288));
        end;
      // 极差标记：min-max 竖线
      cv.Pen.Color := $003030C0; cv.Pen.Width := 2;
      y := 288 - Round((mx - (CAP_MU - 1.1)) / 2.2 * 208);
      cv.MoveTo(bx - 2, y); cv.LineTo(bx + 22, y);
      y := 288 - Round((mn - (CAP_MU - 1.1)) / 2.2 * 208);
      cv.MoveTo(bx - 2, y); cv.LineTo(bx + 22, y);
      cv.Pen.Width := 1;
      cv.Brush.Style := bsClear;
      cv.Font.Color := $00484848;
      cv.TextOut(bx - 2, 292, Format('P%d', [p + 1]));
      cv.Font.Color := $003030C0;
      cv.TextOut(bx - 6, 304, Format('%.2f', [mx - mn]));
    end;
  if NPack > 0 then
    begin
      cv.Font.Color := $00808080;
      cv.TextOut(330, 320, '蓝线 = 组内最高/最低，间距即极差（Ah）');
    end;

  // ---------------- 下：极差上限 → 成组数 ----------------
  cv.Font.Size := 9; cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 340, '极差上限 → 可成组数（台阶曲线），拐点之后再加宽也换不来一组');
  cv.Font.Size := 8; cv.Font.Style := [];
  base := 456; top := 366;
  // 纵轴跟着台阶的实际范围走，否则 12–14 包挤成一条直线，看不出台阶
  ymin := FScPack[0]; ymax := FScPack[0];
  for i := 1 to NSCEN - 1 do
    begin
      if FScPack[i] < ymin then ymin := FScPack[i];
      if FScPack[i] > ymax then ymax := FScPack[i];
    end;
  ymin := Max(0, ymin - 2);
  ymax := ymax + 1;
  if ymax <= ymin then ymax := ymin + 2;
  cv.Pen.Color := $00E0E0E0;
  for i := 0 to 3 do
    begin
      y := base - Round(i / 3 * (base - top));
      cv.MoveTo(70, y); cv.LineTo(610, y);
      cv.Font.Color := $00A0A0A0;
      cv.TextOut(26, y - 7, IntToStr(ymin + Round(i / 3 * (ymax - ymin))));
    end;
  cv.Font.Color := $00A0A0A0;
  for i := 0 to NSCEN - 1 do
    if (i mod 4) = 0 then
      begin
        x := ScPx(i);
        cv.MoveTo(x, base); cv.LineTo(x, base + 4);
        cv.TextOut(x - 10, base + 5, Format('%.2f', [SceneLimit(i)]));
      end;
  cv.Font.Color := $00808080;
  cv.TextOut(520, 342, Format('纵轴 %d–%d 包', [ymin, ymax]));

  cv.Pen.Color := $003030A0; cv.Pen.Width := 2;
  for i := 0 to NSCEN - 1 do
    begin
      x := ScPx(i);
      y := base - Round((FScPack[i] - ymin) / (ymax - ymin) * (base - top));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;

  // 当前档竖线
  x := ScPx(FScene);
  cv.Pen.Color := $00B07030; cv.Pen.Width := 2;
  cv.MoveTo(x, top); cv.LineTo(x, base);
  cv.Pen.Width := 1;
  y := base - Round((FScPack[FScene] - ymin) / (ymax - ymin) * (base - top));
  cv.Brush.Color := $00B07030; cv.Brush.Style := bsSolid;
  cv.Ellipse(x - 4, y - 4, x + 4, y + 4);
  cv.Brush.Style := bsClear;
  cv.Font.Color := $00B07030;
  cv.TextOut(x - 20, base + 18, Format('当前 %.2f', [SceneLimit(FScene)]));

  // ---------------- 结论 ----------------
  r := Rect(16, 494, 624, 556);
  cv.Brush.Color := $00F3F6F9;
  cv.FillRect(r);
  cv.Brush.Style := bsClear;
  FramePx(cv, r, $00CCD4DC, 1);
  cv.Font.Size := 10; cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(26, 500, VerdictText);
  cv.Font.Size := 8; cv.Font.Style := [];
  cv.Font.Color := $00484848;
  cv.TextOut(26, 522, Format('成组 %d 包 / 甩尾 %d 颗；平均组内极差 %.2f Ah；全场木桶容量 %.2f Ah（所有包里最弱那串）',
    [NPack, NSingle, FAvgRange, FBucket]));
  cv.TextOut(26, 538, '口径：按容量升序贪心装箱，极差上限即一包内最高−最低容量；真实产线还要叠内阻/自放电双筛，这里只演极差这一维。');
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaCellForm.UpdateKpi;
begin
  lblV1.Caption := Format('%d 包', [NPack]);
  lblV2.Caption := Format('%.2f', [FAvgRange]);
  lblV3.Caption := Format('%.2f', [FBucket]);
  lblV4.Caption := Format('%d', [NSingle]);
  if NSingle > NCELL div 4 then lblV4.Font.Color := $002020C0
  else lblV4.Font.Color := $00407A3C;
end;

procedure TLayaCellForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('range_limit|%.2f', [SceneLimit(FScene)]));
    sl.Add(Format('packs|%d', [NPack]));
    sl.Add(Format('singles|%d', [NSingle]));
    sl.Add(Format('avg_range|%.3f', [FAvgRange]));
    sl.Add(Format('bucket_cap|%.3f', [FBucket]));
    for i := 0 to NSCEN - 1 do
      sl.Add(Format('scene_%.2f|packs=%d,singles=%d,range=%.3f',
        [SceneLimit(i), FScPack[i], FScSingle[i], FScRange[i]]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaCellForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

function TLayaCellForm.ScPx(const i: Integer): Integer;
begin
  Result := 70 + Round(i / (NSCEN - 1) * 540);
end;

function TLayaCellForm.ScFromPx(const X: Integer): Integer;
var
  i: Integer;
begin
  i := Round((X - 70) / 540 * (NSCEN - 1));
  if i < 0 then i := 0;
  if i > NSCEN - 1 then i := NSCEN - 1;
  Result := i;
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaCellForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y < 366) or (Y > 492) then Exit;
  FDragging := True;
  BoardMouseMove(Sender, Shift, X, Y);
end;

procedure TLayaCellForm.BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  i: Integer;
begin
  if not FDragging then Exit;
  i := ScFromPx(X);
  if i = FScene then Exit;
  FScene := i;
  PackAt(FScene);
  Render; UpdateKpi;
end;

procedure TLayaCellForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  lblAdvice.Caption := '（档位改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('limit      : %.2f Ah → %d 包，甩尾 %d 颗，极差 %.2f（本机 %s）',
    [SceneLimit(FScene), NPack, NSingle, FAvgRange, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaCellForm.btnLooseClick(Sender: TObject);
var
  best, i: Integer;
begin
  best := 0;
  for i := 1 to NSCEN - 1 do
    if FScPack[i] > FScPack[best] then best := i;
  FScene := best;
  PackAt(FScene); Render; UpdateKpi;
  lblAdvice.Caption := '（档位改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset     : 放宽到 %.2f → %d 包，甩尾 %d 颗，极差 %.2f',
    [SceneLimit(FScene), NPack, NSingle, FAvgRange]));
  SaveStatsCsv;
end;

procedure TLayaCellForm.btnTightClick(Sender: TObject);
begin
  FScene := 0;
  PackAt(FScene); Render; UpdateKpi;
  lblAdvice.Caption := '（档位改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset     : 卡紧到 %.2f → %d 包，甩尾 %d 颗，极差 %.2f',
    [SceneLimit(FScene), NPack, NSingle, FAvgRange]));
  SaveStatsCsv;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaCellForm.AttachService;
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

procedure TLayaCellForm.AttachWork;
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

procedure TLayaCellForm.AttachDone;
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

procedure TLayaCellForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaCellForm.btnAdviceClick(Sender: TObject);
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
    'A battery pack line sorts incoming cells. 240 cells arrive with capacity about %.1f Ah. ' +
    'Each pack needs %d series cells, and the pack capacity is limited by its weakest cell. ' +
    'A cell may only join a pack if the spread between the highest and lowest capacity in that pack ' +
    'stays under a limit. Current limit %.2f Ah packs %d cells into %d packs and leaves %d cells unused, ' +
    'average in-pack spread %.2f Ah, weakest cell in the line %.2f Ah. ' +
    'Scanning limits from %.2f to %.2f Ah, the most packs achievable is %d. ' +
    'Question: should the limit be loosened, kept, or tightened?',
    [CAP_MU, NSERIES, SceneLimit(FScene), NPack * NSERIES, NPack, NSingle, FAvgRange, FBucket,
     SceneLimit(0), SceneLimit(NSCEN - 1), FScPack[NSCEN - 1]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'move',
    'Compare current pack count with the maximum achievable. If loosening would add packs without ' +
    'wrecking the spread, answer loose; if already at the knee, answer keep; if the spread is the problem, answer tight.');
  LayaChoiceOption(FQuestions.O['move'], 'loose', 'Loosen the limit');
  LayaChoiceOption(FQuestions.O['move'], 'keep', 'Keep this limit');
  LayaChoiceOption(FQuestions.O['move'], 'tight', 'Tighten the limit');

  LogLine(Format('advice     : 本机 %s（%.2f Ah，%d 包）', [LocalKey, SceneLimit(FScene), NPack]));
  lblAdvice.Caption := '（laya 正在看台阶曲线…）';
  TLayaBusy.Show(Self, '正在判配组口径…', '模型看台阶，本机重新装箱');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaCellForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaCellForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('move');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, LocalKey]));
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '一致 → 照这个方向动。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '不一致 → 以台阶拐点为准（成组率是数出来的）。';
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaCellForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 92;
      BevelOuter := bvNone; Color := $00F1F3F6; ParentBackground := False;
    end;
  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 6;
      Caption := '电芯配组 · 极差与成组率';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 18; Top := 36; Width := 1006; AutoSize := False;
      Caption := '用途：电池包是 16 串，整包容量由最弱那串决定。来料 240 颗，极差卡太紧剩一堆甩尾料，' +
        '放太松木桶塌——这台把"极差上限 → 成组数"的台阶画出来，找那个再放宽也换不来一组的拐点。';
      Font.Size := 9; Font.Color := $00505050;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 18; Top := 62; Width := 1006; AutoSize := False;
      Caption := '操作：① 在底部台阶曲线上左右拖改极差上限 → 散点里被圈进包的点、右侧每包 16 串的蓝线会跟着变 → ②【放宽】看最多能成几包 → ③【卡紧】看剩料 → ④ 连服务后【让 laya 判】';
      Font.Size := 9; Font.Color := $00707070;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 18; Top := 78; Width := 1006; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 8; Font.Color := $00808080;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 724; Height := 614;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 6; Top := 2;
      Caption := '来料散点 / 每包 16 串 / 台阶曲线';
      Font.Size := 9; Font.Color := $00808080;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      OnMouseDown := BoardMouseDown;
      OnMouseMove := BoardMouseMove;
      OnMouseUp := BoardMouseUp;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '可成组'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 148; Top := 8; Caption := '平均极差'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 148; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $003030C0; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '木桶容量 Ah'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 148; Top := 74; Caption := '甩尾颗数'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 148; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $00407A3C; end;

  btnLoose := TButton.Create(Self);
  with btnLoose do begin Parent := pnlRight; Left := 16; Top := 140; Width := 132; Height := 28; Caption := '放宽（最多包）'; OnClick := btnLooseClick; Font.Size := 9; end;
  btnTight := TButton.Create(Self);
  with btnTight do begin Parent := pnlRight; Left := 154; Top := 140; Width := 132; Height := 28; Caption := '卡紧（0.20）'; OnClick := btnTightClick; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 174; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 174; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 212; Width := 282; Height := 74; AutoSize := False;
      WordWrap := True; Caption := '（laya 只判"放宽 / 维持 / 卡紧"；成组数由本机重新装箱）';
      Font.Size := 9; Font.Color := $00808080;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 296; Width := 282; Height := 312; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := $00808080;
      Caption := '口径：' + sLineBreak +
        '240 颗，容量 N(52.0, 0.55) Ah、内阻 N(18.5, 1.2) mΩ；每包 16 串。' + sLineBreak + sLineBreak +
        '装箱：按容量升序，从最小未用起往后收，极差（包内最高−最低）不超过上限；' +
        '凑不满 16 串就整批退回，那颗成甩尾料，再从下一颗起。' + sLineBreak + sLineBreak +
        '为什么会有台阶：上限跨过某个档位时，原本凑不满的尾巴突然能凑成一包，' +
        '成组数就跳一格。拐点之后再加宽，台阶不再升——再放宽只是白送极差。' + sLineBreak + sLineBreak +
        '木桶容量：所有包里"最弱那串"的最小值，这是整批货的门面指标，' +
        '客户抽检就看这个数。' + sLineBreak + sLineBreak +
        '现实里还要叠内阻、自放电、K 值三筛；这里只演容量极差这一维，' +
        '但拐点的逻辑一样：先看台阶，再谈工艺。';
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150;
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

procedure TLayaCellForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaCellForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaCellForm.FormCreate(Sender: TObject);
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FDragging := False;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '电芯配组 · 极差与成组率（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildCells;
  FScene := 6;                 // 0.50 Ah 起步
  ScanScenes;
  FLog.Write_('step       : cells+scan ok');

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

  LogLine(Format('start      : 上限 %.2f Ah → %d 包，甩尾 %d 颗，极差 %.2f，木桶 %.2f',
    [SceneLimit(FScene), NPack, NSingle, FAvgRange, FBucket]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaCellForm.TimerTick(Sender: TObject);
var
  i, best: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        best := 0;
        for i := 1 to NSCEN - 1 do
          if FScPack[i] > FScPack[best] then best := i;
        FScene := best;
        PackAt(FScene);
        LogLine(Format('selftest   : 最松 %.2f → %d 包，甩尾 %d 颗，极差 %.2f，木桶 %.2f',
          [SceneLimit(FScene), NPack, NSingle, FAvgRange, FBucket]));
        FScene := 6;
        PackAt(FScene);
        LogLine(Format('selftest   : 默认 %.2f → %d 包，甩尾 %d 颗，极差 %.2f，木桶 %.2f',
          [SceneLimit(FScene), NPack, NSingle, FAvgRange, FBucket]));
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

procedure TLayaCellForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaCellForm.FormDestroy(Sender: TObject);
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

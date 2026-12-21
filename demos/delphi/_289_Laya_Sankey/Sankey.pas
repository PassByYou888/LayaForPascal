unit Sankey;
// ============================================================================
//  _289_Laya_Sankey - 车间月电费 62 万 kWh，真正做进产品的只有 73%
//
//  痛点：能管看到的是总表一个数（月 62 万 kWh，电费 40 多万）。想知道钱漏在哪，
//  报表给不出来 —— 分项表只有"注塑/空压/冷冻/照明"四行，看不出这些电最后
//  是变成了产品，还是吹进了厂房。
//
//  桑基图把电量一路分到三堆：有效产出、可回收损失（泄露/散热/门帘）、
//  纯浪费（长明/卸载空转/线损）。带宽就是电量，越粗越费钱。
//  空压管网泄露 3.9 万 kWh/月，一年 47 万度电直接吹进车间，这笔钱不换设备、
//  只查接口就能捞回来 —— 但它在分项表里长得和"正常用气"一模一样。
//
//  三种打法的效果差 7 倍：换 LED 省 0.8 万，加空压泄露普查累计省 3.5 万，
//  再把冷冻门帘和卸载空转管起来累计省 5.7 万，单位电耗才达标。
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
  NPLAN = 3;
  NSYS = 5;      // 注塑 / 空压 / 冷冻 / 照明 / 线损
  NDST = 3;      // 有效产出 / 可回收 / 纯浪费

  SAN_X0 = 54;   SAN_W0 = 64;
  SAN_X1 = 206;  SAN_W1 = 52;
  SAN_X2 = 360;  SAN_W2 = 54;
  SAN_TOP = 98;
  SAN_H = 276;      // 620,000 kWh 对应的高度
  SAN_GAP = 5;

  BASE_KWH = 620000.0;   // 现状月总电量
  OUT_PCS = 120000.0;    // 月产量（件）
  CAP_E = 4.75;          // 判据：单位电耗 ≤ 4.75 kWh/件
  TBL_Y = 424;

type
  TLayaSankeyForm = class(TForm)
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

    FSys: array[0..NSYS-1] of Double;     // 当前方案下各系统电量
    FDst: array[0..NDST-1] of Double;     // 当前方案下三堆去向
    FE: array[0..NPLAN-1] of Double;      // 单位电耗
    FSave: array[0..NPLAN-1] of Double;   // 月省电量
    FTot: Double;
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
    procedure ComputeAll;
    procedure PickLocal;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    function  OkPlan(const m: Integer): Boolean;
    function  PXH(const v: Double): Integer;
    procedure Band(const cv: TCanvas; x1, x2, yt1, yb1, yt2, yb2: Integer; col: TColor);
    procedure Render;
    procedure DrawSankey(const cv: TCanvas);
    procedure DrawTable(const cv: TCanvas);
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
  end;

var
  LayaSankeyForm: TLayaSankeyForm;

implementation

const
  SYS_NAME: array[0..NSYS-1] of string =
    ('注塑车间', '空压站', '冷冻空调', '照明办公', '变压器线损');
  // 各方案下四项损失（万 kWh 级别，单位 kWh）：泄露、卸载空转、门帘管损、长明待机
  LOSS_LEAK: array[0..NPLAN-1] of Double = (39000, 11700, 11700);
  LOSS_IDLE: array[0..NPLAN-1] of Double = (15000, 15000, 6000);
  LOSS_DOOR: array[0..NPLAN-1] of Double = (26000, 26000, 13000);
  LOSS_STBY: array[0..NPLAN-1] of Double = (4000, 4000, 2400);

  EFF_PROD = 453000.0;   // 有效产出（不随方案变）
  MOLD_HEAT = 35000.0;   // 注塑模具散热（可回收）
  LINE_LOSS = 40000.0;   // 变压器线损（纯浪费）

{$R *.dfm}

function TLayaSankeyForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 加空压泄露普查';
    2: Result := '③ 管网 + 门帘 + 卸载空转一起管';
  else
    Result := '① 换 LED、贴关灯贴';
  end;
end;

function TLayaSankeyForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 加空压泄露普查';
    2: Result := '③ 管网+门帘+空转';
  else
    Result := '① 换 LED';
  end;
end;

function TLayaSankeyForm.OkPlan(const m: Integer): Boolean;
begin
  Result := FE[m] <= CAP_E;
end;

function TLayaSankeyForm.PXH(const v: Double): Integer;
begin
  Result := Round(v / BASE_KWH * SAN_H);
  if Result < 2 then Result := 2;
end;

procedure TLayaSankeyForm.ComputeAll;
var
  m, i: Integer;
  leak, idle, door, stby: Double;
begin
  for m := 0 to NPLAN - 1 do
    begin
      leak := LOSS_LEAK[m];
      idle := LOSS_IDLE[m];
      door := LOSS_DOOR[m];
      stby := LOSS_STBY[m];
      FSys[0] := 205000.0 + MOLD_HEAT;      // 注塑 24.0 万
      FSys[1] := 96000.0 + leak + idle;     // 空压
      FSys[2] := 104000.0 + door;           // 冷冻
      FSys[3] := 48000.0 + stby;            // 照明
      FSys[4] := LINE_LOSS;                 // 线损
      FTot := 0;
      for i := 0 to NSYS - 1 do FTot := FTot + FSys[i];
      FE[m] := FTot / OUT_PCS;
      FSave[m] := BASE_KWH - FTot;
    end;

  // 当前方案的三堆去向
  leak := LOSS_LEAK[FPlan];
  idle := LOSS_IDLE[FPlan];
  door := LOSS_DOOR[FPlan];
  stby := LOSS_STBY[FPlan];
  FSys[0] := 205000.0 + MOLD_HEAT;
  FSys[1] := 96000.0 + leak + idle;
  FSys[2] := 104000.0 + door;
  FSys[3] := 48000.0 + stby;
  FSys[4] := LINE_LOSS;
  FTot := 0;
  for i := 0 to NSYS - 1 do FTot := FTot + FSys[i];

  FDst[0] := EFF_PROD;
  FDst[1] := MOLD_HEAT + leak + door;
  FDst[2] := LINE_LOSS + idle + stby;
end;

procedure TLayaSankeyForm.PickLocal;
begin
  FKey := 'leak';
end;

procedure TLayaSankeyForm.Band(const cv: TCanvas; x1, x2, yt1, yb1, yt2, yb2: Integer; col: TColor);
var
  x, ay, by: Integer;
  t: Double;
  span: Integer;
begin
  cv.Pen.Width := 1;
  cv.Pen.Color := col;
  span := x2 - x1;
  if span <= 0 then Exit;
  for x := x1 to x2 do
    begin
      t := (x - x1) / span;
      t := t * t * (3 - 2 * t);
      ay := Round(yt1 + (yt2 - yt1) * t);
      by := Round(yb1 + (yb2 - yb1) * t);
      if by <= ay then by := ay + 1;
      cv.MoveTo(x, ay);
      cv.LineTo(x, by);
    end;
end;

procedure TLayaSankeyForm.Render;
var
  cv: TCanvas;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Brush.Style := bsClear;

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(10, 6, '车间月电 62 万 kWh，真正做进产品的只有 73%');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 26, '桑基图把总表电量一路分到「有效产出 / 可回收损失 / 纯浪费」三堆，带宽就是电量，越粗越费钱。');
  cv.TextOut(10, 40, '空压管网泄露 3.9 万 kWh 一个月（一年 47 万度）直接吹进车间 —— 分项表里它和正常用气长得一模一样。');

  DrawSankey(cv);
  DrawTable(cv);

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

procedure TLayaSankeyForm.DrawSankey(const cv: TCanvas);
var
  sTop, sBot, dTop, dBot, lTop, lBot: array[0..NSYS-1] of Integer;
  dSTop, dSBot: array[0..NDST-1] of Integer;
  i, k, y, cur, curD: Integer;
  v: Double;
  // 每条流在中节点内的起止，以及右列落点
  fSrc: array[0..NSYS-1, 0..NDST-1] of Double;
  sCum: array[0..NSYS-1] of Integer;
  dCum: array[0..NDST-1] of Integer;
  col: TColor;
begin
  // ---- 中列：五个系统 ----
  y := SAN_TOP;
  for i := 0 to NSYS - 1 do
    begin
      sTop[i] := y;
      sBot[i] := y + PXH(FSys[i]);
      y := sBot[i] + SAN_GAP;
    end;

  // ---- 右列：三堆去向 ----
  y := SAN_TOP;
  for k := 0 to NDST - 1 do
    begin
      dSTop[k] := y;
      dSBot[k] := y + PXH(FDst[k]);
      y := dSBot[k] + SAN_GAP;
    end;

  // 左节点（总进线）高度 = 当前总量
  lTop[0] := SAN_TOP;
  lBot[0] := SAN_TOP + PXH(FTot);
  sTop[0] := SAN_TOP;

  // ---- 流带 1：总进线 → 五个系统（垂直位置一一对应）----
  cur := SAN_TOP;
  for i := 0 to NSYS - 1 do
    begin
      v := FSys[i];
      Band(cv, SAN_X0 + SAN_W0, SAN_X1,
        cur, cur + PXH(v), sTop[i], sBot[i], RGB(206, 210, 220));
      cur := cur + PXH(v);
    end;

  // ---- 中节点 ----
  for i := 0 to NSYS - 1 do
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(120, 132, 152);
      cv.FillRect(Rect(SAN_X1, sTop[i], SAN_X1 + SAN_W1, sBot[i]));
      cv.Brush.Style := bsClear;
      if sBot[i] - sTop[i] >= 30 then
        begin
          cv.Font.Size := 7;
          cv.Font.Style := [fsBold];
          cv.Font.Color := clWhite;
          cv.TextOut(SAN_X1 + 3, sTop[i] + 2, SYS_NAME[i]);
          cv.Font.Style := [];
          cv.TextOut(SAN_X1 + 3, sTop[i] + 14, Format('%.1f万', [FSys[i] / 10000]));
        end
      else if sBot[i] - sTop[i] >= 13 then
        begin
          cv.Font.Size := 7;
          cv.Font.Style := [fsBold];
          cv.Font.Color := clWhite;
          cv.TextOut(SAN_X1 + 2, sTop[i] + 2, SYS_NAME[i]);
        end;
    end;

  // ---- 右节点 ----
  for k := 0 to NDST - 1 do
    begin
      case k of
        0: col := RGB(74, 138, 102);
        1: col := RGB(190, 132, 62);
      else
        col := RGB(176, 82, 74);
      end;
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := col;
      cv.FillRect(Rect(SAN_X2, dSTop[k], SAN_X2 + SAN_W2, dSBot[k]));
      cv.Brush.Style := bsClear;
      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := clWhite;
      if k = 0 then cv.TextOut(SAN_X2 + 3, dSTop[k] + 2, '有效产出')
      else if k = 1 then cv.TextOut(SAN_X2 + 3, dSTop[k] + 2, '可回收')
      else cv.TextOut(SAN_X2 + 3, dSTop[k] + 2, '纯浪费');
      if dSBot[k] - dSTop[k] >= 30 then
        begin
          cv.Font.Style := [];
          cv.TextOut(SAN_X2 + 3, dSTop[k] + 14, Format('%.1f万', [FDst[k] / 10000]));
        end;
    end;

  // ---- 流带 2：五个系统 → 三堆 ----
  for i := 0 to NSYS - 1 do
    begin
      fSrc[i, 0] := 0; fSrc[i, 1] := 0; fSrc[i, 2] := 0;
      case i of
        0: begin fSrc[i, 0] := 205000.0; fSrc[i, 1] := MOLD_HEAT; end;
        1: begin
             fSrc[i, 0] := 96000.0;
             fSrc[i, 1] := LOSS_LEAK[FPlan];
             fSrc[i, 2] := LOSS_IDLE[FPlan];
           end;
        2: begin fSrc[i, 0] := 104000.0; fSrc[i, 1] := LOSS_DOOR[FPlan]; end;
        3: begin fSrc[i, 0] := 48000.0; fSrc[i, 2] := LOSS_STBY[FPlan]; end;
        4: begin fSrc[i, 2] := LINE_LOSS; end;
      end;
      sCum[i] := sTop[i];
      for k := 0 to NDST - 1 do
        if fSrc[i, k] > 0 then
          begin
            if sCum[i] + PXH(fSrc[i, k]) > sBot[i] then
              sBot[i] := sCum[i] + PXH(fSrc[i, k]);
            sCum[i] := sCum[i] + PXH(fSrc[i, k]);
          end;
    end;

  // 右列落点累积
  for k := 0 to NDST - 1 do dCum[k] := dSTop[k];
  for i := 0 to NSYS - 1 do
    begin
      cur := sTop[i];
      for k := 0 to NDST - 1 do
        if fSrc[i, k] > 0 then
          begin
            case k of
              0: col := RGB(132, 180, 154);
              1: col := RGB(212, 174, 124);
            else
              col := RGB(200, 136, 132);
            end;
            Band(cv, SAN_X1 + SAN_W1, SAN_X2,
              cur, cur + PXH(fSrc[i, k]),
              dCum[k], dCum[k] + PXH(fSrc[i, k]), col);
            cur := cur + PXH(fSrc[i, k]);
            dCum[k] := dCum[k] + PXH(fSrc[i, k]);
          end;
    end;

  // ---- 左节点最后画，压在流带上 ----
  k := 0;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(58, 66, 84);
  cv.FillRect(Rect(SAN_X0, lTop[0], SAN_X0 + SAN_W0, lBot[0]));
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := clWhite;
  cv.TextOut(SAN_X0 + 3, lTop[0] + 2, '总进线');
  cv.Font.Style := [];
  cv.TextOut(SAN_X0 + 3, lTop[0] + 14, Format('%.1f万', [FTot / 10000]));

  // ---- 列头 ----
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(SAN_X0 + 2, SAN_TOP - 16, '总表');
  cv.TextOut(SAN_X1 + 4, SAN_TOP - 16, '系统');
  cv.TextOut(SAN_X2 + 2, SAN_TOP - 16, '去向');

  // ---- 底部说明 ----
  y := sBot[NSYS - 1];
  if dSBot[NDST - 1] > y then y := dSBot[NDST - 1];
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(SAN_X0, y + 16,
    Format('带宽 = 电量，1 px ≈ %.0f kWh；当前方案总电 %.1f 万 kWh', [BASE_KWH / SAN_H, FTot / 10000]));
  cv.Font.Color := RGB(74, 138, 102);
  cv.TextOut(SAN_X2, y + 16,
    Format('有效占比 %.1f%%', [EFF_PROD / FTot * 100]));
end;

procedure TLayaSankeyForm.DrawTable(const cv: TCanvas);
var
  m, y0, w: Integer;
  s: string;
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(226, 230, 236);
  cv.FillRect(Rect(10, TBL_Y - 8, PW - 10, TBL_Y - 7));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, TBL_Y, '三种省电打法（判据：单位电耗 ≤ 4.75 kWh/件）');

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(536, TBL_Y + 2, 'kWh/件');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := TBL_Y + 18 + m * 24;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(10, y0 + 3, ShortName(m));

      w := Round(FSave[m] / 60000 * 300);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(206, 150, 140);
      cv.FillRect(Rect(232, y0, 232 + w, y0 + 12));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(56, 60, 70);
      cv.TextOut(540, y0 + 3, Format('%.2f', [FE[m]]));
      if OkPlan(m) then cv.Font.Color := RGB(46, 122, 86)
      else cv.Font.Color := RGB(176, 82, 74);
      s := Format('%.1f万', [FSave[m] / 10000]);
      cv.TextOut(600, y0 + 3, s);
    end;

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, TBL_Y + 96,
    '顺序错了就等于白花钱：泄露、长明、空转这三样「不换设备就能省」的，加起来是换 LED 的 7 倍。');
end;

procedure TLayaSankeyForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f', [FE[FPlan]]);
  lblV2.Caption := Format('%.1f%%', [EFF_PROD / FTot * 100]);
  lblV3.Caption := Format('%.1f 万', [FSave[FPlan] / 10000]);
  lblV4.Caption := ShortName(FPlan);
end;

procedure TLayaSankeyForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('#base_kwh,out_pcs,cap_kwh_per_pc');
    sl.Add(Format('%.0f,%.0f,%.2f', [BASE_KWH, OUT_PCS, CAP_E]));
    sl.Add('#plan,sys,name,kwh');
    for m := 0 to NPLAN - 1 do
      begin
        sl.Add(Format('%d,0,leak,%.0f', [m + 1, LOSS_LEAK[m]]));
        sl.Add(Format('%d,1,idle,%.0f', [m + 1, LOSS_IDLE[m]]));
        sl.Add(Format('%d,2,door,%.0f', [m + 1, LOSS_DOOR[m]]));
        sl.Add(Format('%d,3,standby,%.0f', [m + 1, LOSS_STBY[m]]));
      end;
    sl.Add('#plan,total_kwh,kwh_per_pc,efficiency_pct,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%.0f,%.4f,%.2f,%d',
        [m + 1, BASE_KWH - FSave[m], FE[m], EFF_PROD / (BASE_KWH - FSave[m]) * 100, Ord(OkPlan(m))]));
    for i := 0 to NDST - 1 do
      sl.Add(Format('#dst,%d,%.0f', [i + 1, FDst[i]]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaSankeyForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaSankeyForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 基准 %.0f kWh / 产量 %.0f 件 / 判据 %.2f kWh/件',
          [BASE_KWH, OUT_PCS, CAP_E]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 总量 %.0f / %.4f kWh/件 / 判定 %d',
            [PlanName(m), BASE_KWH - FSave[m], FE[m], Ord(OkPlan(m))]));
        LogLine(Format('selftest  : 三堆 有效 %.0f / 可回收 %.0f / 纯浪费 %.0f',
          [FDst[0], FDst[1], FDst[2]]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 2;
        ComputeAll;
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
            FLog.Write_('---- shut-down ----');
            Close;
          end;
      end;
    end;
end;

procedure TLayaSankeyForm.AttachService;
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

procedure TLayaSankeyForm.AttachWork;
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

procedure TLayaSankeyForm.AttachDone;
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

procedure TLayaSankeyForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaSankeyForm.btnAdviceClick(Sender: TObject);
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
    'A small parts factory pays about four hundred thousand yuan a month for six hundred and twenty ' +
    'thousand kilowatt hours. Its energy manager has only one number on the meter and a four line ' +
    'breakdown by workshop, which tells him nothing about where the money leaks. A sankey diagram ' +
    'splits the total into three piles: energy that ends up in the product, recoverable losses such ' +
    'as compressed air leaks and cooling door losses, and pure waste such as idling compressors, ' +
    'lights left on and transformer losses. Only seventy three percent of the electricity reaches the ' +
    'product. The compressed air network alone leaks thirty nine thousand kilowatt hours a month, ' +
    'which is four hundred and seventy thousand kilowatt hours a year blown into the workshop, and in ' +
    'the breakdown table it looks exactly like normal air consumption. Replacing lamps saves eight ' +
    'thousand kilowatt hours a month. An air leak survey on top of that saves thirty five thousand. ' +
    'Fixing door curtains and compressor idling as well saves fifty seven thousand, which is what ' +
    'finally reaches the target of four point seven five kilowatt hours per piece. ' +
    'Question: which saving action should be funded first?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the action to fund first.');
  LayaChoiceOption(FQuestions.O['act'], 'led',
    'Replace lamps with LED and put up switch off reminder stickers');
  LayaChoiceOption(FQuestions.O['act'], 'survey',
    'Add an ultrasonic air leak survey of the compressed air network');
  LayaChoiceOption(FQuestions.O['act'], 'leak',
    'Fix the air network, the cooling door curtains and the compressor idling together');

  mi := 2;
  if FKey = 'led' then mi := 0
  else if FKey = 'survey' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 判定 %d', [FKey, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判该先动哪…）';
  TLayaBusy.Show(Self, '正在判省电方向…', '桑基图 × 三种打法');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaSankeyForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaSankeyForm.AdviceDone;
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由能源委员会最后定';

  mi := 2;
  if FKey = 'led' then mi := 0
  else if FKey = 'survey' then mi := 1;
  FPlan := mi;
  ComputeAll;
  Render;
  UpdateKpi;
end;

procedure TLayaSankeyForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  ComputeAll;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaSankeyForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'leak';
  FPlan := 0;

  Caption := '车间月电 62 万 kWh，真正做进产品的只有 73%（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  ComputeAll;
  PickLocal;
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

  for m := 0 to NPLAN - 1 do
    LogLine(Format('start     : %s → 判定 %d', [PlanName(m), Ord(OkPlan(m))]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaSankeyForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaSankeyForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
end;

procedure TLayaSankeyForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 120;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8;
      Caption := '车间月电 62 万 kWh，真正做进产品的只有 73%';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：能管只看得到总表，分项表只有"注塑/空压/冷冻/照明"四行，看不出电最后是变成产品还是吹进厂房。' +
        '桑基图把每度电的去向画成带宽，一眼看到有效产出 73%、可回收 16%、纯浪费 11%。' +
        '空压泄露 3.9 万 kWh/月在分项表里和正常用气毫无区别 —— 但它一年烧掉 47 万度电。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】先动哪一项 ③【换方案】看换 LED / 加泄露普查 / 管网冷冻一起管的电量差别';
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
      Parent := Self; Left := 10; Top := 120; Width := 716; Height := 602;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3;
      Caption := '桑基图：左 = 总表，中 = 五个系统，右 = 三堆去向；带宽就是电量';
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
      Parent := Self; Left := 738; Top := 120; Width := 312; Height := 604;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '单位电耗'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 130; Top := 8; Caption := '有效占比'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 130; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 218; Top := 8; Caption := '月省电量'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 218; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前打法'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnPlan := TButton.Create(Self);
  with btnPlan do
    begin
      Parent := pnlRight; Left := 16; Top := 130; Width := 274; Height := 28;
      Caption := '换方案'; OnClick := btnPlanClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 166; Width := 274; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;

  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 202; Width := 274; Height := 28;
      Caption := '让 laya 判：先动哪一项'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 238; Width := 280; Height := 92;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 338; Width := 280; Height := 260;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '桑基图怎么读：' + sLineBreak +
        '· 带宽 = 电量，越粗越费钱；' + sLineBreak +
        '· 三堆：有效产出 / 可回收 / 纯浪费；' + sLineBreak +
        '· 可回收 = 花钱能捞回来的（泄露、散热、门帘）；' + sLineBreak +
        '· 纯浪费 = 花不花都得先停掉的（长明、空转、线损）；' + sLineBreak +
        '· 制造业有效占比常见 60%~80%；' + sLineBreak +
        '· 顺序：先查「不用换设备就能省」的，再谈买设备。';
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

  LayoutAll;
end;

procedure TLayaSankeyForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaSankeyForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.

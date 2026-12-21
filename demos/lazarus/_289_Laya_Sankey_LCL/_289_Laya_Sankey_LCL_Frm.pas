unit _289_Laya_Sankey_LCL_Frm;
// ============================================================================
//  _289_Laya_Sankey - the shop burns 620,000 kWh a month and only 73% of it
//                     reaches the product
//
//  The energy manager has one number on the meter and a four line breakdown by
//  workshop, which never says whether the electricity became product or was
//  blown into the hall. A sankey diagram splits the total into three piles:
//  product, recoverable losses (leaks, mould heat, door losses) and pure waste
//  (lights left on, idling compressors, transformer losses). Band width is
//  energy, so the fat bands are where the money goes.
//
//  The compressed air network alone leaks 39,000 kWh a month, 470,000 kWh a
//  year blown into the shop, and in the breakdown table it looks exactly like
//  normal air consumption.
//
//  Three actions differ seven fold: LED saves 8,000, an air leak survey brings
//  the cumulative saving to 35,000, and adding door curtains plus idling control
//  reaches 57,000 and finally meets the kWh per piece target.
//
//  Port notes: pure arithmetic, no RNG. RGB() -> MakeRGB(), sLineBreak ->
//  LineEnding, the .dfm became an .lfm so the UI stays designed, not coded.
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
  NPLAN = 3;
  NSYS = 5;      // injection / compressed air / cooling / lighting / line loss
  NDST = 3;      // product / recoverable / pure waste

  SAN_X0 = 54;   SAN_W0 = 64;
  SAN_X1 = 206;  SAN_W1 = 52;
  SAN_X2 = 360;  SAN_W2 = 54;
  SAN_TOP = 98;
  SAN_H = 276;      // height that stands for 620,000 kWh
  SAN_GAP = 5;

  BASE_KWH = 620000.0;   // current monthly total
  OUT_PCS = 120000.0;    // monthly output, pieces
  CAP_E = 4.75;          // criterion: at most 4.75 kWh per piece
  TBL_Y = 424;

type
  TLayaSankeyForm = class(TForm)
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

    FSys: array[0..NSYS-1] of Double;     // system energy under the current plan
    FDst: array[0..NDST-1] of Double;     // the three destination piles
    FE: array[0..NPLAN-1] of Double;      // kWh per piece
    FSave: array[0..NPLAN-1] of Double;   // monthly kWh saved
    FTot: Double;
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure ComputeAll;
    procedure PickLocal;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  OkPlan(const m: Integer): Boolean;
    function  PXH(const v: Double): Integer;
    procedure Band(const cv: TCanvas; x1, x2, yt1, yb1, yt2, yb2: Integer; col: TColor);
    procedure Render;
    procedure DrawSankey(const cv: TCanvas);
    procedure DrawTable(const cv: TCanvas);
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
  LayaSankeyForm: TLayaSankeyForm;

implementation

{$R *.lfm}

const
  SYS_NAME: array[0..NSYS-1] of string =
    ('注塑车间', '空压站', '冷冻空调', '照明办公', '变压器线损');
  // the four loss streams per plan, kWh
  LOSS_LEAK: array[0..NPLAN-1] of Double = (39000, 11700, 11700);
  LOSS_IDLE: array[0..NPLAN-1] of Double = (15000, 15000, 6000);
  LOSS_DOOR: array[0..NPLAN-1] of Double = (26000, 26000, 13000);
  LOSS_STBY: array[0..NPLAN-1] of Double = (4000, 4000, 2400);

  EFF_PROD = 453000.0;   // energy that reaches the product, plan independent
  MOLD_HEAT = 35000.0;   // mould heat from injection, recoverable
  LINE_LOSS = 40000.0;   // transformer losses, pure waste

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ ------------------------------------------------------------------ models --- }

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

function TLayaSankeyForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'led' then Result := 0
  else if k = 'survey' then Result := 1
  else Result := 2;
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
      FSys[0] := 205000.0 + MOLD_HEAT;
      FSys[1] := 96000.0 + leak + idle;
      FSys[2] := 104000.0 + door;
      FSys[3] := 48000.0 + stby;
      FSys[4] := LINE_LOSS;
      FTot := 0;
      for i := 0 to NSYS - 1 do FTot := FTot + FSys[i];
      FE[m] := FTot / OUT_PCS;
      FSave[m] := BASE_KWH - FTot;
    end;

  // rebuild the current plan's systems and the three destination piles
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

// one flow ribbon, drawn column by column with a smoothstep vertical ease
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

{ -------------------------------------------------------------------- draw --- }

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
  cv.Font.Color := TColor($002B2B2B);
  cv.TextOut(10, 6, '车间月电 62 万 kWh，真正做进产品的只有 73%');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 26, '桑基图把总表电量一路分到「有效产出 / 可回收损失 / 纯浪费」三堆，带宽就是电量，越粗越费钱。');
  cv.TextOut(10, 40, '空压管网泄露 3.9 万 kWh 一个月（一年 47 万度）直接吹进车间 —— 分项表里它和正常用气长得一模一样。');

  FStage := 'sankey';
  DrawSankey(cv);
  FStage := 'table';
  DrawTable(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaSankeyForm.DrawSankey(const cv: TCanvas);
var
  sTop, sBot, dTop, dBot, lTop, lBot: array[0..NSYS-1] of Integer;
  dSTop, dSBot: array[0..NDST-1] of Integer;
  i, k, y, cur: Integer;
  v: Double;
  fSrc: array[0..NSYS-1, 0..NDST-1] of Double;   // stream size inside a node
  sCum: array[0..NSYS-1] of Integer;
  dCum: array[0..NDST-1] of Integer;
  col: TColor;
begin
  // middle column, the five systems
  y := SAN_TOP;
  for i := 0 to NSYS - 1 do
    begin
      sTop[i] := y;
      sBot[i] := y + PXH(FSys[i]);
      y := sBot[i] + SAN_GAP;
    end;

  // right column, the three destinations
  y := SAN_TOP;
  for k := 0 to NDST - 1 do
    begin
      dSTop[k] := y;
      dSBot[k] := y + PXH(FDst[k]);
      y := dSBot[k] + SAN_GAP;
    end;

  // left node, height equals the current total
  lTop[0] := SAN_TOP;
  lBot[0] := SAN_TOP + PXH(FTot);
  sTop[0] := SAN_TOP;

  // ribbon 1: total feed into the five systems, straight across
  cur := SAN_TOP;
  for i := 0 to NSYS - 1 do
    begin
      v := FSys[i];
      Band(cv, SAN_X0 + SAN_W0, SAN_X1,
        cur, cur + PXH(v), sTop[i], sBot[i], MakeRGB(206, 210, 220));
      cur := cur + PXH(v);
    end;

  // middle nodes
  for i := 0 to NSYS - 1 do
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(120, 132, 152);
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

  // right nodes
  for k := 0 to NDST - 1 do
    begin
      case k of
        0: col := MakeRGB(74, 138, 102);
        1: col := MakeRGB(190, 132, 62);
      else
        col := MakeRGB(176, 82, 74);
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

  // split each system into its three destination streams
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

  // ribbon 2: systems into the three piles
  for k := 0 to NDST - 1 do dCum[k] := dSTop[k];
  for i := 0 to NSYS - 1 do
    begin
      cur := sTop[i];
      for k := 0 to NDST - 1 do
        if fSrc[i, k] > 0 then
          begin
            case k of
              0: col := MakeRGB(132, 180, 154);
              1: col := MakeRGB(212, 174, 124);
            else
              col := MakeRGB(200, 136, 132);
            end;
            Band(cv, SAN_X1 + SAN_W1, SAN_X2,
              cur, cur + PXH(fSrc[i, k]),
              dCum[k], dCum[k] + PXH(fSrc[i, k]), col);
            cur := cur + PXH(fSrc[i, k]);
            dCum[k] := dCum[k] + PXH(fSrc[i, k]);
          end;
    end;

  // left node last, so it sits on top of the ribbons
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(58, 66, 84);
  cv.FillRect(Rect(SAN_X0, lTop[0], SAN_X0 + SAN_W0, lBot[0]));
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := clWhite;
  cv.TextOut(SAN_X0 + 3, lTop[0] + 2, '总进线');
  cv.Font.Style := [];
  cv.TextOut(SAN_X0 + 3, lTop[0] + 14, Format('%.1f万', [FTot / 10000]));

  // column headers
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(SAN_X0 + 2, SAN_TOP - 16, '总表');
  cv.TextOut(SAN_X1 + 4, SAN_TOP - 16, '系统');
  cv.TextOut(SAN_X2 + 2, SAN_TOP - 16, '去向');

  // footnote
  y := sBot[NSYS - 1];
  if dSBot[NDST - 1] > y then y := dSBot[NDST - 1];
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(SAN_X0, y + 16,
    Format('带宽 = 电量，1 px ≈ %.0f kWh；当前方案总电 %.1f 万 kWh', [BASE_KWH / SAN_H, FTot / 10000]));
  cv.Font.Color := MakeRGB(74, 138, 102);
  cv.TextOut(SAN_X2, y + 16,
    Format('有效占比 %.1f%%', [EFF_PROD / FTot * 100]));
end;

procedure TLayaSankeyForm.DrawTable(const cv: TCanvas);
var
  m, y0, w: Integer;
  s: string;
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(226, 230, 236);
  cv.FillRect(Rect(10, TBL_Y - 8, PW - 10, TBL_Y - 7));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, TBL_Y, '三种省电打法（判据：单位电耗 ≤ 4.75 kWh/件）');

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(536, TBL_Y + 2, 'kWh/件');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := TBL_Y + 18 + m * 24;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(10, y0 + 3, ShortName(m));

      w := Round(FSave[m] / 60000 * 300);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(206, 150, 140);
      cv.FillRect(Rect(232, y0, 232 + w, y0 + 12));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(56, 60, 70);
      cv.TextOut(540, y0 + 3, Format('%.2f', [FE[m]]));
      if OkPlan(m) then cv.Font.Color := MakeRGB(46, 122, 86)
      else cv.Font.Color := MakeRGB(176, 82, 74);
      s := Format('%.1f万', [FSave[m] / 10000]);
      cv.TextOut(600, y0 + 3, s);
    end;

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, TBL_Y + 96,
    '顺序错了就等于白花钱：泄露、长明、空转这三样「不换设备就能省」的，加起来是换 LED 的 7 倍。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaSankeyForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f', [FE[FPlan]]);
  lblV2.Caption := Format('%.1f%%', [EFF_PROD / FTot * 100]);
  lblV3.Caption := Format('%.1f 万', [FSave[FPlan] / 10000]);
  lblV4.Caption := ShortName(FPlan);

  lblRule.Caption :=
    '桑基图怎么读：' + LineEnding +
    '· 带宽 = 电量，越粗越费钱；' + LineEnding +
    '· 三堆：有效产出 / 可回收 / 纯浪费；' + LineEnding +
    '· 可回收 = 花钱能捞回来的（泄露、散热、门帘）；' + LineEnding +
    '· 纯浪费 = 花不花都得先停掉的（长明、空转、线损）；' + LineEnding +
    '· 制造业有效占比常见 60%~80%；' + LineEnding +
    '· 顺序：先查「不用换设备就能省」的，再谈买设备。';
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaSankeyForm.SaveScreenshot;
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

procedure TLayaSankeyForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaSankeyForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 判定 %d', [FKey, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判该先动哪…）';
  TLayaBusy.Show(Self, '正在判省电方向…', '桑基图 × 三种打法');
  FRunner.Start(@AdviceWork, @AdviceDone);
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
      '本机：' + FKey + LineEnding + '不一致 —— 由能源委员会最后定';

  FPlan := IdxOfKey(FKey);
  ComputeAll;
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaSankeyForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  ComputeAll;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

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

procedure TLayaSankeyForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'leak';
  FPlan := 0;
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    ComputeAll;
    PickLocal;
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

    for m := 0 to NPLAN - 1 do
      LogLine(Format('start     : %s → 判定 %d', [PlanName(m), Ord(OkPlan(m))]));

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

procedure TLayaSankeyForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
  FLog.Write_('---- shut-down ----');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaSankeyForm.FormDestroy(Sender: TObject);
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

procedure TLayaSankeyForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 120;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaSankeyForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.

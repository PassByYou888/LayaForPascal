unit Radar;
// ============================================================================
//  _271_Laya_Radar - 6 家维保商评标，平均分最高的那家最坑
//
//  痛点：工厂把 12 台空压机 + 冷水机组的维保外包出去，6 家来投标。评标表上
//  六项打分，最常见的做法是把六项加起来取平均 —— 平均分最高的那家中标。
//  可"平均"会把一个塌陷的角抹平：那家六项里五项接近满分，唯独价格最贵，
//  或者唯独备件最差。平均分 85.5 听起来很美，真出事时备件等一个月。
//
//  视觉：雷达图。6 条轴 = 6 项服务能力，一个多边形 = 一家服务商。
//  平均分看不出的"塌角"，在多边形形状上一眼就看得出 —— 面积不等于平均分。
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

  NV = 6;                       // 6 家服务商
  ND = 6;                       // 6 个维度

  IX_RESP  = 0;                 // 响应速度
  IX_SPARE = 1;                 // 备件保障
  IX_ENG   = 2;                 // 工程师
  IX_PRICE = 3;                 // 价格优势（分越高越便宜）
  IX_FAIL  = 4;                 // 故障率（分越高越可靠）
  IX_COMP  = 5;                 // 合规

  CX = 182; CY = 202;           // 雷达圆心
  RAD = 108;                    // 雷达外半径

  NUNIT = 12;                   // 12 台设备
  FAILS = 3.2;                  // 每台每年故障次数（满分口径）
  DOWNTIME = 8000.0;            // 单次停机损失 元
  FEE_BASE = 18.0;              // 年费 = 18 + (100-价格分)*0.38
  FEE_SLOPE = 0.38;
  COST_MAX = 55.0;              // 成本条满量程（万元）

type
  TLayaRadarForm = class(TForm)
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

    FName: array[0..NV-1] of string;
    FFull: array[0..NV-1] of string;
    FColor: array[0..NV-1] of TColor;
    FSc: array[0..NV-1, 0..ND-1] of Double;
    FFee, FDown, FTotal, FAvg: array[0..NV-1] of Double;

    FSel: array[0..2] of Integer;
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
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  WanStr(const V: Double): string;
    function  PtOf(const d: Integer; const val: Double): TPoint;
    function  BestOf(const d: Integer): Integer;
    procedure Render;
    procedure DrawRadar(const cv: TCanvas);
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
  end;

var
  LayaRadarForm: TLayaRadarForm;

implementation

{$R *.dfm}

const
  DIMTEXT: array[0..ND-1] of string =
    ('响应速度', '备件保障', '工程师', '价格优势', '故障率低', '合规');

procedure TLayaRadarForm.SetupData;
begin
  FName[0] := 'A'; FFull[0] := 'A 最低价投标';   FColor[0] := RGB(198, 92, 82);
  FName[1] := 'B'; FFull[1] := 'B 本地龙头';     FColor[1] := RGB(58, 132, 108);
  FName[2] := 'C'; FFull[2] := 'C 全国连锁';     FColor[2] := RGB(66, 118, 186);
  FName[3] := 'D'; FFull[3] := 'D 厂家授权站';   FColor[3] := RGB(140, 108, 178);
  FName[4] := 'E'; FFull[4] := 'E 熟人介绍';     FColor[4] := RGB(198, 150, 66);
  FName[5] := 'F'; FFull[5] := 'F 低价中标王';   FColor[5] := RGB(120, 124, 132);

  //                  响应 备件 工程 价格 故障 合规
  FSc[0, IX_RESP] := 62;  FSc[0, IX_SPARE] := 35;  FSc[0, IX_ENG] := 40;
  FSc[0, IX_PRICE] := 95; FSc[0, IX_FAIL] := 60;   FSc[0, IX_COMP] := 88;

  FSc[1, IX_RESP] := 88;  FSc[1, IX_SPARE] := 82;  FSc[1, IX_ENG] := 90;
  FSc[1, IX_PRICE] := 65; FSc[1, IX_FAIL] := 86;   FSc[1, IX_COMP] := 92;

  FSc[2, IX_RESP] := 75;  FSc[2, IX_SPARE] := 88;  FSc[2, IX_ENG] := 55;
  FSc[2, IX_PRICE] := 70; FSc[2, IX_FAIL] := 75;   FSc[2, IX_COMP] := 95;

  FSc[3, IX_RESP] := 92;  FSc[3, IX_SPARE] := 95;  FSc[3, IX_ENG] := 88;
  FSc[3, IX_PRICE] := 48; FSc[3, IX_FAIL] := 94;   FSc[3, IX_COMP] := 96;

  FSc[4, IX_RESP] := 55;  FSc[4, IX_SPARE] := 30;  FSc[4, IX_ENG] := 25;
  FSc[4, IX_PRICE] := 98; FSc[4, IX_FAIL] := 60;   FSc[4, IX_COMP] := 70;

  FSc[5, IX_RESP] := 40;  FSc[5, IX_SPARE] := 42;  FSc[5, IX_ENG] := 48;
  FSc[5, IX_PRICE] := 99; FSc[5, IX_FAIL] := 55;   FSc[5, IX_COMP] := 76;
end;

procedure TLayaRadarForm.ComputeAll;
var
  v, d: Integer;
  s: Double;
begin
  for v := 0 to NV-1 do
    begin
      FFee[v] := FEE_BASE + (100 - FSc[v, IX_PRICE]) * FEE_SLOPE;
      // 停机损失：故障次数 × 单次损失 × 响应拖慢系数 × 备件等件系数
      FDown[v] := NUNIT * FAILS * (100 - FSc[v, IX_FAIL]) / 100 * DOWNTIME
        * (1 + (100 - FSc[v, IX_RESP]) / 100 * 0.6)
        * (1 + (100 - FSc[v, IX_SPARE]) / 100 * 1.5) / 10000;
      FTotal[v] := FFee[v] + FDown[v];
      s := 0;
      for d := 0 to ND-1 do s := s + FSc[v, d];
      FAvg[v] := s / ND;
    end;
end;

procedure TLayaRadarForm.PickLocal;
var
  v, best: Integer;
begin
  best := 0;
  for v := 1 to NV-1 do
    if FAvg[v] > FAvg[best] then best := v;
  FSel[0] := best;

  best := 0;
  for v := 1 to NV-1 do
    if FFee[v] < FFee[best] then best := v;
  FSel[1] := best;

  best := 0;
  for v := 1 to NV-1 do
    if FTotal[v] < FTotal[best] then best := v;
  FSel[2] := best;

  FKey := 'total';
end;

function TLayaRadarForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FTotal[FSel[m]] <= 38.0)
    and (FSc[FSel[m], IX_SPARE] >= 80)
    and (FSc[FSel[m], IX_RESP] >= 85);
end;

function TLayaRadarForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 年费最低';
    2: Result := '③ 总成本最低';
  else
    Result := '① 平均分最高';
  end;
end;

function TLayaRadarForm.WanStr(const V: Double): string;
begin
  Result := Format('%.1f 万', [V]);
end;


function TLayaRadarForm.BestOf(const d: Integer): Integer;
var
  v: Integer;
begin
  Result := 0;
  for v := 1 to NV-1 do
    if FSc[v, d] > FSc[Result, d] then Result := v;
end;

function TLayaRadarForm.PtOf(const d: Integer; const val: Double): TPoint;
var
  a, r: Double;
begin
  a := (-90 + d * 60) * Pi / 180;
  r := RAD * val / 100;
  Result := Point(CX + Round(r * Cos(a)), CY + Round(r * Sin(a)));
end;

procedure TLayaRadarForm.Render;
var
  cv: TCanvas;
  sel: Integer;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Brush.Style := bsClear;

  sel := FSel[FPlan];

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(10, 4, Format('%s  ·  选 %s（%s）  ·  年费 %s  ·  年总成本 %s  ·  平均分 %.1f',
    [PlanName(FPlan), FName[sel], FFull[sel], WanStr(FFee[sel]), WanStr(FTotal[sel]), FAvg[sel]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 25, '雷达图：6 条轴 = 6 项服务能力，一个多边形 = 一家服务商。面积大不等于平均分高 —— 平均分会把"塌角"抹平。');

  DrawRadar(cv);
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

procedure TLayaRadarForm.DrawRadar(const cv: TCanvas);
var
  v, d, i, ring: Integer;
  pts: array[0..ND-1] of TPoint;
  a, x, y, rr: Double;
  sel: Integer;
  s, w, ax, ay: Integer;
begin
  sel := FSel[FPlan];

  // 先铺选中多边形的浅色底，再画网格 —— 网格线压在色块上面才看得清
  for d := 0 to ND-1 do
    pts[d] := PtOf(d, FSc[sel, d]);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(230, 241, 234);
  cv.Pen.Color := RGB(230, 241, 234);
  cv.Polygon(Slice(pts, ND));
  cv.Brush.Style := bsClear;

  // 网格：5 圈 + 6 条轴
  for ring := 1 to 5 do
    begin
      cv.Pen.Color := RGB(228, 231, 236);
      cv.Pen.Width := 1;
      for d := 0 to ND-1 do
        pts[d] := PtOf(d, ring * 20);
      cv.Polygon(Slice(pts, ND));
    end;
  for d := 0 to ND-1 do
    begin
      cv.Pen.Color := RGB(222, 226, 232);
      cv.MoveTo(CX, CY);
      a := (-90 + d * 60) * Pi / 180;
      cv.LineTo(CX + Round(RAD * Cos(a)), CY + Round(RAD * Sin(a)));
    end;
  // 刻度数字（沿顶部轴）
  cv.Font.Size := 7;
  cv.Font.Color := RGB(146, 152, 162);
  for ring := 1 to 5 do
    cv.TextOut(CX + 3, CY - Round(RAD * ring * 20 / 100) - 6, IntToStr(ring * 20));

  // 其他 5 家细线
  for v := 0 to NV-1 do
    begin
      if v = sel then Continue;
      cv.Pen.Color := FColor[v];
      cv.Pen.Width := 1;
      for d := 0 to ND-1 do
        pts[d] := PtOf(d, FSc[v, d]);
      cv.Polygon(Slice(pts, ND));
    end;

  // 选中的粗线
  cv.Pen.Color := FColor[sel];
  cv.Pen.Width := 3;
  for d := 0 to ND-1 do
    pts[d] := PtOf(d, FSc[sel, d]);
  cv.Polygon(Slice(pts, ND));
  // 顶点小圆
  for d := 0 to ND-1 do
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := FColor[sel];
      cv.Pen.Color := clWhite;
      cv.Pen.Width := 1;
      cv.Ellipse(pts[d].X - 3, pts[d].Y - 3, pts[d].X + 4, pts[d].Y + 4);
    end;
  cv.Brush.Style := bsClear;

  // 轴标签：两行 —— 维度名 + 该轴最佳者
  cv.Font.Size := 8;
  for d := 0 to ND-1 do
    begin
      a := (-90 + d * 60) * Pi / 180;
      ax := CX + Round((RAD + 26) * Cos(a));
      ay := CY + Round((RAD + 26) * Sin(a));
      s := BestOf(d);
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00404040;
      w := cv.TextWidth(DIMTEXT[d]);
      if Abs(Cos(a)) < 0.2 then
        cv.TextOut(CX - w div 2, ay - 14, DIMTEXT[d])
      else if Cos(a) > 0 then
        cv.TextOut(ax, ay - 14, DIMTEXT[d])
      else
        cv.TextOut(ax - w, ay - 14, DIMTEXT[d]);

      cv.Font.Style := [];
      cv.Font.Size := 7;
      cv.Font.Color := FColor[s];
      w := cv.TextWidth(FName[s]);
      if Abs(Cos(a)) < 0.2 then
        cv.TextOut(CX - w div 2, ay, FName[s] + ' 最高')
      else if Cos(a) > 0 then
        cv.TextOut(ax, ay, FName[s] + ' 最高')
      else
        cv.TextOut(ax - w, ay, FName[s] + ' 最高');
      cv.Font.Size := 8;
    end;

  // 右侧排行表
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.TextOut(394, 62, '六家年总成本（年费 + 停机损失）');

  // 按原始顺序列（选中行高亮）
  for v := 0 to NV-1 do
    begin
      y := 82 + v * 34;
      cv.Font.Style := [];
      cv.Font.Size := 8;
      cv.Font.Color := FColor[v];
      cv.TextOut(394, Round(y), FName[v] + ' ' + Copy(FFull[v], 3, 99));
      cv.Font.Color := RGB(60, 64, 72);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(226, 230, 236);
      cv.FillRect(Rect(394, Round(y) + 13, 394 + 140, Round(y) + 20));
      cv.Brush.Color := FColor[v];
      cv.FillRect(Rect(394, Round(y) + 13, 394 + Round(FTotal[v] / COST_MAX * 140), Round(y) + 20));
      cv.Brush.Style := bsClear;
      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(394 + 144, Round(y) + 10, WanStr(FTotal[v]));
      if v = sel then
        begin
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := FColor[v];
          cv.FillRect(Rect(386, Round(y) - 1, 390, Round(y) + 24));
          cv.Brush.Style := bsClear;
        end;
    end;
end;

procedure TLayaRadarForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
  v: Integer;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 348, '三种评法：年总成本（条越短越好，红线 38 万）');

  for m := 0 to 2 do
    begin
      y0 := 366 + m * 22;
      v := FSel[m];
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(14, y0 + 2, PlanName(m) + ' → ' + FName[v]);

      w := Round(FTotal[v] / COST_MAX * 170);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(186, y0, 186 + w, y0 + 17));

      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      cv.TextOut(360, y0 + 1,
        Format('%.1f 万 · 年费 %.1f · 停机 %.1f · 平均 %.1f',
          [FTotal[v], FFee[v], FDown[v], FAvg[v]]));
    end;

  cv.Pen.Color := RGB(214, 108, 96);
  y0 := 186 + Round(38.0 / COST_MAX * 170);
  cv.MoveTo(y0, 360);
  cv.LineTo(y0, 430);
end;

procedure TLayaRadarForm.DrawVerdict(const cv: TCanvas);
var
  sel: Integer;
  s: string;
begin
  sel := FSel[FPlan];
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;

  case FPlan of
    0: s := '结论：' + FName[sel] + ' 六项平均 ' + Format('%.1f', [FAvg[sel]]) +
          ' 全场最高，可它价格这一项只有 ' + Format('%.0f', [FSc[sel, IX_PRICE]]) +
          ' —— 年费 ' + WanStr(FFee[sel]) + '，比别人贵一倍。平均分把最贵的那个角抹平了。';
    1: s := '结论：' + FName[sel] + ' 年费只要 ' + WanStr(FFee[sel]) +
          '，但备件 ' + Format('%.0f', [FSc[sel, IX_SPARE]]) + '、响应 ' +
          Format('%.0f', [FSc[sel, IX_RESP]]) + ' —— 停机损失 ' + WanStr(FDown[sel]) +
          '，是年费的 ' + Format('%.1f', [FDown[sel] / FFee[sel]]) + ' 倍。省下的年费全赔在停机里。';
  else
    s := '结论：' + FName[sel] + ' 六项没有一项第一，可它没有塌角 —— 备件 ' +
          Format('%.0f', [FSc[sel, IX_SPARE]]) + '、响应 ' + Format('%.0f', [FSc[sel, IX_RESP]]) +
          '、价格 ' + Format('%.0f', [FSc[sel, IX_PRICE]]) + '，年总成本 ' + WanStr(FTotal[sel]) +
          '，唯一一条同时过线的。';
  end;
  cv.TextOut(14, 438, s);

  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(14, 458, '判据：年总成本 ≤38 万 且 备件保障 ≥80 分 且 响应速度 ≥85 分 —— 只有 ③ 三条都过。');
  cv.TextOut(14, 476, '年总成本：① ' + WanStr(FTotal[FSel[0]]) + ' / ② ' + WanStr(FTotal[FSel[1]]) +
    ' / ③ ' + WanStr(FTotal[FSel[2]]));
end;

procedure TLayaRadarForm.UpdateKpi;
var
  sel: Integer;
begin
  sel := FSel[FPlan];
  lblV1.Caption := FName[sel];
  lblV2.Caption := WanStr(FTotal[sel]);
  lblV3.Caption := WanStr(FFee[sel]);
  lblV4.Caption := Format('%.1f', [FAvg[sel]]);
end;

procedure TLayaRadarForm.SaveStatsCsv;
var
  sl: TStringList;
  v: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('vendor,resp,spare,eng,price,fail,comp,avg,fee,down,total,plan');
    for v := 0 to NV-1 do
      sl.Add(Format('%s,%.0f,%.0f,%.0f,%.0f,%.0f,%.0f,%.2f,%.2f,%.2f,%.2f,%d',
        [FName[v], FSc[v, IX_RESP], FSc[v, IX_SPARE], FSc[v, IX_ENG], FSc[v, IX_PRICE],
         FSc[v, IX_FAIL], FSc[v, IX_COMP], FAvg[v], FFee[v], FDown[v], FTotal[v], FPlan]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaRadarForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaRadarForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine('selftest  : 6 家服务商 / 6 个维度 / 12 台设备 / 单次停机 8000 元');
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → %s，年费 %.1f 万，停机 %.1f 万，总 %.1f 万，平均 %.1f（达标 %d）',
            [PlanName(m), FName[FSel[m]], FFee[FSel[m]], FDown[FSel[m]], FTotal[FSel[m]],
             FAvg[FSel[m]], Ord(OkPlan(m))]));
        LogLine(Format('selftest  : 平均分最高 %s（%.2f），本机 %s',
          [FName[FSel[0]], FAvg[FSel[0]], FKey]));
        FPlan := 2;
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

procedure TLayaRadarForm.AttachService;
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

procedure TLayaRadarForm.AttachWork;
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

procedure TLayaRadarForm.AttachDone;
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

procedure TLayaRadarForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaRadarForm.btnAdviceClick(Sender: TObject);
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
    'A factory outsources maintenance of %d machines and six service companies bid. ' +
    'Each bidder was scored 0 to 100 on six capabilities: response speed, spare-parts ' +
    'coverage, resident engineers, price advantage, historical failure rate and compliance. ' +
    'The standard practice is to average the six scores and pick the highest average. ' +
    'Bidder D averages %.1f, the highest of all, yet its price score is only %.0f, so its annual ' +
    'fee alone is %.1f ten-thousand CNY and its total annual cost is %.1f. Bidder F has the ' +
    'lowest annual fee at %.1f but its spare-parts score is %.0f and its response score is %.0f, ' +
    'so downtime loss reaches %.1f. Bidder B is not first on any single axis, yet it has no ' +
    'collapsed corner: spare parts %.0f, response %.0f, total annual cost %.1f. ' +
    'Downtime costs %.0f CNY per event and each machine fails %.1f times a year when where ' +
    'the failure score is perfect. ' +
    'The owner requires a total annual cost of at most 38 ten-thousand, spare-parts coverage of ' +
    'at least 80 and response speed of at least 85. ' +
    'Question: which bidder should win the maintenance contract?',
    [NUNIT, FAvg[FSel[0]], FSc[FSel[0], IX_PRICE], FFee[FSel[0]], FTotal[FSel[0]],
     FFee[FSel[1]], FSc[FSel[1], IX_SPARE], FSc[FSel[1], IX_RESP], FDown[FSel[1]],
     FSc[FSel[2], IX_SPARE], FSc[FSel[2], IX_RESP], FTotal[FSel[2]],
     DOWNTIME, FAILS]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the bidder that should win the maintenance contract.');
  LayaChoiceOption(FQuestions.O['act'], 'avg',
    'Award to the bidder with the highest average score across the six capabilities, whose ' +
    'price is far higher than everyone else');
  LayaChoiceOption(FQuestions.O['act'], 'fee',
    'Award to the bidder with the lowest annual fee, accepting its weak spare-parts coverage ' +
    'and slow response');
  LayaChoiceOption(FQuestions.O['act'], 'total',
    'Award to the bidder with the lowest total annual cost, the only one meeting the cost, ' +
    'spare-parts and response requirements at the same time');

  mi := 2;
  if FKey = 'avg' then mi := 0
  else if FKey = 'fee' then mi := 1;
  LogLine(Format('advice    : 本机 %s → %s / 总 %.1f 万 / 平均 %.1f（达标 %d）',
    [FKey, FName[FSel[mi]], FTotal[FSel[mi]], FAvg[FSel[mi]], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这张雷达图…）';
  TLayaBusy.Show(Self, '正在比这六家…', '6 家 × 6 个维度');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaRadarForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaRadarForm.AdviceDone;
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由采购最后定';

  mi := 2;
  if FKey = 'avg' then mi := 0
  else if FKey = 'fee' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaRadarForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan) + ' → ' + FName[FSel[FPlan]]);
end;

procedure TLayaRadarForm.FormCreate(Sender: TObject);
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FPlan := 2;
  FKey := 'total';

  Caption := '6 家维保商评标，平均分最高的那家最坑（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetupData;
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

  LogLine(Format('start     : ①%s/%.1f ②%s/%.1f ③%s/%.1f 万（本机 %s）',
    [FName[FSel[0]], FTotal[FSel[0]], FName[FSel[1]], FTotal[FSel[1]],
     FName[FSel[2]], FTotal[FSel[2]], FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaRadarForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaRadarForm.FormDestroy(Sender: TObject);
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

procedure TLayaRadarForm.BuildUi;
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
      Caption := '6 家维保商评标，平均分最高的那家最坑';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：工厂把 12 台空压机 + 冷水机组的维保外包出去，6 家投标。评标表上六项打分，' +
        '常见做法是六项加起来取平均，平均分最高的中标。可"平均"会把一个塌陷的角抹平：' +
        '那家五项接近满分，唯独价格最贵。多边形形状上一眼就能看出，平均分看不出。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种评法间切 → ② 【连接服务】 → ③ 【让 laya 判】该给谁做';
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
      Caption := '雷达图（6 条轴 = 6 项能力，一个多边形 = 一家）/ 三种评法 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '选中服务商'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '年总成本'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '年费'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 74; Caption := '六项平均分'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 176; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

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
      Caption := '让 laya 判：该给谁做'; OnClick := btnAdviceClick;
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
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '为什么"平均分最高"会坑：' + sLineBreak +
        '· 平均会把一个塌陷的角摊到其他五项上，六项里五项 90+、一项 45，平均还能到 82；' + sLineBreak +
        '· 维保真正花钱的不是年费，是停机 —— 单次停机损失 8000 元，一年 12 台 × 3.2 次；' + sLineBreak +
        '· 响应慢 1 小时、备件多等 1 天，停机损失就翻一倍；' + sLineBreak +
        '· 所以要比的是"年费 + 停机损失"，不是"六项打分"；' + sLineBreak +
        '· 雷达图的用法是看形状：饱满的多边形比面积大的多边形更稳。';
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

procedure TLayaRadarForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 340;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaRadarForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.

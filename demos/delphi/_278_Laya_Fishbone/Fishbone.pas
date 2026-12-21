unit Fishbone;
// ============================================================================
//  _278_Laya_Fishbone - 一批电机不良率翻四倍，鱼骨图给你定到枪上
//
//  痛点：装配线一批 1250 台电机，异响不良从 1.2% 突然升到 4.8%，60 台报废。
//  车间开会吵成一锅粥：有人说新人太多，有人说来料不对，有人说天气潮。
//  鱼骨图（因果图）人人都会画，但画完通常就挂墙上了 —— 因为它只定性、
//  不定量，六根骨看起来一样粗，谁都说自己的因素最重要。
//
//  这台把鱼骨图变定量：每根骨上标「实测偏离」和「对不良率的贡献百分点」，
//  骨线粗细 = 贡献大小。一眼就能看出 3.6 个点里有 1.3 个点长在「机」这根
//  骨上。再对最粗那根骨做 5Why 追问，一直问到「校准周期 90 天」这条规程上。
//
//  视觉：鱼骨图（水平主脊 + 六根斜骨，骨线粗细编码贡献度）+ 底部 5Why
//  横向追问链 + 三档处置方案对比表。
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
  NFACT = 6;

  // 鱼骨主体
  SPINE_Y = 235;
  SPINE_X0 = 40;
  SPINE_X1 = 452;
  HEAD_X1 = 456;
  HEAD_X2 = 604;
  HEAD_Y1 = 196;
  HEAD_Y2 = 274;
  BONE_DX = 52;
  BONE_DY = 68;

  // 批次
  BATCH = 1250;
  SCRAP = 60;
  BASE_RATE = 1.2;      // 改线前的正常水平
  NOW_RATE = 4.8;       // 这一批实际

  // 判据
  RATE_CAP = 1.5;       // 不良率要压到 1.5% 以内
  STOP_CAP = 1.5;       // 停机不能超过 1.5 小时

type
  TLayaFishboneForm = class(TForm)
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

    FRate: array[0..NPLAN-1] of Double;      // 处理后的不良率 %
    FStopH: array[0..NPLAN-1] of Double;     // 停机小时
    FLoss: array[0..NPLAN-1] of Double;      // 直接损失（万元）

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
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    procedure Render;
    procedure DrawFishbone(const cv: TCanvas);
    procedure DrawFiveWhy(const cv: TCanvas);
    procedure DrawPlanTable(const cv: TCanvas);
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
  LayaFishboneForm: TLayaFishboneForm;

implementation

{$R *.dfm}

const
  FACT_NAME: array[0..NFACT-1] of string =
    ('人', '机', '料', '法', '环', '测');
  FACT_FULL: array[0..NFACT-1] of string =
    ('人 · 新人上岗',
     '机 · 扭矩枪',
     '料 · 来料硬度',
     '法 · 首件检验',
     '环 · 车间湿度',
     '测 · 扳手标定');
  FACT_DEV: array[0..NFACT-1] of string =
    ('新员工 34%，培训 2 小时',
     '扭矩枪 90 天未校准',
     '来料硬度 +6 HRC',
     '首件检验被取消',
     '湿度 72%RH（限 60）',
     '扭矩扳手超期 40 天');
  FACT_CON: array[0..NFACT-1] of Double =
    (18, 35, 12, 15, 8, 12);   // 贡献百分点，合计 100

function TLayaFishboneForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 只换一把扭矩枪';
    2: Result := '③ 校准 14 天 + 复训 + 三检';
  else
    Result := '① 全线停机排查 8 小时';
  end;
end;

function TLayaFishboneForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 只换枪';
    2: Result := '③ 校准 + 复训 + 三检';
  else
    Result := '① 停机排查';
  end;
end;

procedure TLayaFishboneForm.ComputeAll;
begin
  // ① 全线停机排查：不良率压回去，但 8 小时产出全没了
  FRate[0] := 1.2;
  FStopH[0] := 8.0;
  FLoss[0] := 96.0;

  // ② 只换枪：机那根骨解决一半（电池换了，但规程没改，14 天后又漂）
  FRate[1] := 2.6;
  FStopH[1] := 0.5;
  FLoss[1] := 25.0;    // 3 万换枪 + 22 万返修

  // ③ 校准周期 + 复训 + 首件三检：把「机」和「人」「法」一起治
  FRate[2] := 1.1;
  FStopH[2] := 1.0;
  FLoss[2] := 6.0;

  FPlan := 2;
end;

procedure TLayaFishboneForm.PickLocal;
begin
  FKey := 'rootfix';
end;

function TLayaFishboneForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FRate[m] <= RATE_CAP) and (FStopH[m] <= STOP_CAP);
end;

procedure TLayaFishboneForm.Render;
var
  cv: TCanvas;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Brush.Style := bsClear;

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(10, 2, Format('%s  ·  不良率 %.1f%%  ·  停机 %.1f h  ·  损失 %.0f 万',
    [ShortName(FPlan), FRate[FPlan], FStopH[FPlan], FLoss[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 30, '鱼骨图：骨线越粗 = 对这种不良的贡献越大。6 根骨合计 100%，其中 35 个点落在「机」上。');

  DrawFishbone(cv);
  DrawFiveWhy(cv);
  DrawPlanTable(cv);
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

procedure TLayaFishboneForm.DrawFishbone(const cv: TCanvas);
var
  i, rx, ty, bx, by, w, mx, my: Integer;
  biggest: Integer;
begin
  // ---- 主脊 + 箭头 ----
  cv.Brush.Style := bsSolid;
  cv.Pen.Color := RGB(96, 102, 116);
  cv.Pen.Width := 3;
  cv.MoveTo(SPINE_X0, SPINE_Y);
  cv.LineTo(SPINE_X1, SPINE_Y);

  cv.Brush.Color := RGB(96, 102, 116);
  cv.Polygon([Point(SPINE_X1 + 12, SPINE_Y), Point(SPINE_X1 - 2, SPINE_Y - 7),
              Point(SPINE_X1 - 2, SPINE_Y + 7)]);

  // ---- 鱼头：这一批的实际结果 ----
  cv.Brush.Color := RGB(250, 236, 236);
  cv.Pen.Color := RGB(206, 132, 128);
  cv.Pen.Width := 2;
  cv.RoundRect(HEAD_X1 + 4, HEAD_Y1, HEAD_X2, HEAD_Y2, 16, 16);
  cv.Brush.Style := bsClear;
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(160, 62, 58);
  cv.TextOut(HEAD_X1 + 16, HEAD_Y1 + 12, '异响不良 4.8%');
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(120, 84, 80);
  cv.TextOut(HEAD_X1 + 16, HEAD_Y1 + 34, Format('本批 %d 台 · 报废 %d 台', [BATCH, SCRAP]));
  cv.TextOut(HEAD_X1 + 16, HEAD_Y1 + 50, Format('改线前 %.1f%%', [BASE_RATE]));

  // ---- 找最粗的骨 ----
  biggest := 0;
  for i := 0 to NFACT - 1 do
    if FACT_CON[i] > FACT_CON[biggest] then biggest := i;

  // ---- 六根骨 ----
  for i := 0 to NFACT - 1 do
    begin
      if i < 3 then rx := 150 + i * 120 else rx := 150 + (i - 3) * 120;
      if i < 3 then ty := SPINE_Y - BONE_DY else ty := SPINE_Y + BONE_DY;
      bx := rx - BONE_DX;

      w := 1 + Round(FACT_CON[i] / 9.0);
      if w > 6 then w := 6;

      if i = biggest then
        begin
          cv.Pen.Color := RGB(198, 84, 76);
          cv.Brush.Color := RGB(198, 84, 76);
        end
      else
        begin
          cv.Pen.Color := RGB(128, 136, 152);
          cv.Brush.Color := RGB(128, 136, 152);
        end;
      cv.Pen.Width := w;
      cv.MoveTo(rx, SPINE_Y);
      cv.LineTo(bx, ty);

      // 骨上小刺：两条短斜线，表示二级原因
      cv.Pen.Width := 1;
      mx := rx - (rx - bx) div 2;
      my := SPINE_Y - (SPINE_Y - ty) div 2;
      if i < 3 then
        begin
          cv.MoveTo(mx, my); cv.LineTo(mx + 16, my - 8);
          cv.MoveTo(mx - 4, my + 12); cv.LineTo(mx + 12, my + 4);
        end
      else
        begin
          cv.MoveTo(mx, my); cv.LineTo(mx + 16, my + 8);
          cv.MoveTo(mx - 4, my - 12); cv.LineTo(mx + 12, my - 4);
        end;

      // 因素名 + 贡献度
      cv.Brush.Style := bsClear;
      if i = biggest then
        cv.Font.Color := RGB(168, 52, 46)
      else
        cv.Font.Color := RGB(64, 70, 82);
      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      if i < 3 then
        cv.TextOut(bx - 6, ty - 34, Format('%s  %.0f%%', [FACT_NAME[i], FACT_CON[i]]))
      else
        cv.TextOut(bx - 6, ty + 4, Format('%s  %.0f%%', [FACT_NAME[i], FACT_CON[i]]));

      // 实测偏离
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := RGB(130, 134, 142);
      if i < 3 then
        cv.TextOut(bx - 6, ty - 18, FACT_DEV[i])
      else
        cv.TextOut(bx - 6, ty + 20, FACT_DEV[i]);
    end;

  cv.Pen.Width := 1;
  cv.Brush.Style := bsClear;
end;

procedure TLayaFishboneForm.DrawFiveWhy(const cv: TCanvas);
var
  i, x0, y0, bw, bh: Integer;
begin
  bw := 106; bh := 46; y0 := 370;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, 352, '5Why：一直问到「规程」这一层，才叫根因');
  cv.Font.Style := [];

  for i := 0 to 4 do
    begin
      x0 := 12 + i * (bw + 8);

      if i = 4 then
        begin
          cv.Brush.Color := RGB(252, 240, 224);
          cv.Pen.Color := RGB(214, 170, 108);
        end
      else
        begin
          cv.Brush.Color := RGB(243, 245, 249);
          cv.Pen.Color := RGB(196, 202, 214);
        end;
      cv.Brush.Style := bsSolid;
      cv.Pen.Width := 1;
      cv.RoundRect(x0, y0, x0 + bw, y0 + bh, 8, 8);

      cv.Brush.Style := bsClear;
      cv.Font.Size := 7;
      cv.Font.Color := RGB(150, 154, 162);
      cv.TextOut(x0 + 6, y0 + 3, Format('Why %d', [i + 1]));
      cv.Font.Size := 8;
      cv.Font.Color := RGB(48, 52, 62);
      case i of
        0: begin
             cv.TextOut(x0 + 6, y0 + 16, '不良翻倍？');
             cv.TextOut(x0 + 6, y0 + 30, '拧紧扭矩偏低');
           end;
        1: begin
             cv.TextOut(x0 + 6, y0 + 16, '扭矩偏低？');
             cv.TextOut(x0 + 6, y0 + 30, '设定偏移 12%');
           end;
        2: begin
             cv.TextOut(x0 + 6, y0 + 16, '为什么漂？');
             cv.TextOut(x0 + 6, y0 + 30, '电池老化电压跌');
           end;
        3: begin
             cv.TextOut(x0 + 6, y0 + 16, '为什么没查？');
             cv.TextOut(x0 + 6, y0 + 30, '校准 90 天一次');
           end;
      else
        cv.TextOut(x0 + 6, y0 + 16, '为什么 90 天？');
        cv.TextOut(x0 + 6, y0 + 30, '旧规程没跟着改');
      end;

      // 箭头
      if i < 4 then
        begin
          cv.Pen.Color := RGB(170, 176, 188);
          cv.Pen.Width := 1;
          cv.MoveTo(x0 + bw + 1, y0 + bh div 2);
          cv.LineTo(x0 + bw + 6, y0 + bh div 2);
        end;
    end;
end;

procedure TLayaFishboneForm.DrawPlanTable(const cv: TCanvas);
var
  m, y0: Integer;
  ok: Boolean;
  s: string;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 422, '三档处置方案（判据：不良率 ≤1.5%、停机 ≤1.5 小时）');


  for m := 0 to NPLAN - 1 do
    begin
      y0 := 440 + m * 19;
      ok := OkPlan(m);

      // 左侧色条
      cv.Brush.Style := bsSolid;
      if ok then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(10, y0 + 1, 14, y0 + 15));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(56, 60, 70);
      cv.TextOut(20, y0, PlanName(m));

      if FRate[m] <= RATE_CAP then cv.Font.Color := RGB(52, 128, 92)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(252, y0, Format('%.1f%%', [FRate[m]]));

      if FStopH[m] <= STOP_CAP then cv.Font.Color := RGB(52, 128, 92)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(330, y0, Format('%.1f h', [FStopH[m]]));

      cv.Font.Color := RGB(96, 100, 110);
      cv.TextOut(404, y0, Format('%.0f 万', [FLoss[m]]));

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := RGB(46, 122, 86);
          s := '达标，可执行';
        end
      else if FRate[m] > RATE_CAP then
        begin
          cv.Font.Color := RGB(186, 74, 66);
          s := '不良率没压住';
        end
      else
        begin
          cv.Font.Color := RGB(186, 120, 60);
          s := '停机太久';
        end;
      cv.TextOut(480, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaFishboneForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 498, '结论：扭矩枪 90 天没校准，电池一衰电压就跌、设定偏 12% —— 3.6 个点的不良率是从这一把枪上长出来的。');
  cv.TextOut(10, 516, '全线停 8 小时能压住，但 96 万换不来根因；只换枪 3 万，两周后电池再衰，不良率又爬回 2.6%。');
  cv.TextOut(10, 534, '只有 ③ 把「机」的规程和「人」的复训一起改，6 万块把 4.8% 按到 1.1%，才算把根因拔掉。');
end;

procedure TLayaFishboneForm.UpdateKpi;
var
  i, big: Integer;
begin
  lblV1.Caption := Format('%.1f%%', [FRate[FPlan]]);
  lblV2.Caption := Format('%.1f h', [FStopH[FPlan]]);
  lblV3.Caption := Format('%.0f 万', [FLoss[FPlan]]);
  big := 0;
  for i := 1 to NFACT - 1 do
    if FACT_CON[i] > FACT_CON[big] then big := i;
  lblV4.Caption := Format('%s %.0f%%', [FACT_NAME[big], FACT_CON[big]]);
end;

procedure TLayaFishboneForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('plan,defect_pct,stop_h,loss_wan,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%.2f,%.1f,%.1f,%d',
        [m + 1, FRate[m], FStopH[m], FLoss[m], Ord(OkPlan(m))]));
    sl.Add('#factor,contrib_pct');
    for i := 0 to NFACT - 1 do
      sl.Add(Format('%s,%.0f', [FACT_NAME[i], FACT_CON[i]]));
    sl.Add('#level,batch,scrap,base_rate');
    sl.Add(Format('info,%d,%d,%.1f', [BATCH, SCRAP, BASE_RATE]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaFishboneForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaFishboneForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 本批 %d 台 / 报废 %d 台 / 现不良率 %.1f%% / 基线 %.1f%%',
          [BATCH, SCRAP, NOW_RATE, BASE_RATE]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 不良率 %.1f%% / 停机 %.1f h / 损失 %.0f 万（达标 %d）',
            [PlanName(m), FRate[m], FStopH[m], FLoss[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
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
            FLog.Write_('---- shut-down ----');
            Close;
          end;
      end;
    end;
end;

procedure TLayaFishboneForm.AttachService;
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

procedure TLayaFishboneForm.AttachWork;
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

procedure TLayaFishboneForm.AttachDone;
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

procedure TLayaFishboneForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaFishboneForm.btnAdviceClick(Sender: TObject);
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
    'A motor assembly line built one thousand two hundred fifty units in a batch and the noise ' +
    'defect rate jumped from %.1f percent to %.1f percent, scrapping sixty units. The shop floor ' +
    'argues about the cause: too many new operators, hardness drift in incoming material, humid ' +
    'weather. A fishbone analysis assigns each of the six branches a measured deviation and a share ' +
    'of the defect: people eighteen percent (thirty-four percent of the crew are new hires with two ' +
    'hours of training), machine thirty-five percent (the torque gun has not been calibrated for ' +
    'ninety days and its setting drifts twelve percent), material twelve percent (incoming hardness ' +
    'is six HRC high), method fifteen percent (first-piece inspection was cancelled), environment ' +
    'eight percent (humidity seventy-two percent against a sixty percent limit), measurement twelve ' +
    'percent (the torque wrench is forty days past due). Asking why five times on the machine ' +
    'branch lands on the rule itself: calibration every ninety days was written for the old gun and ' +
    'never updated. Option one stops the whole line for eight hours and restores the rate to one ' +
    'point two percent at a cost of nine hundred sixty thousand CNY. Option two swaps only the gun ' +
    'in half an hour for thirty thousand CNY, but the battery ages again and the rate climbs back ' +
    'to two point six percent. Option three sets calibration to fourteen days, retrains the new ' +
    'crew and restores first-piece inspection: one hour of downtime, sixty thousand CNY, rate down ' +
    'to one point one percent. ' +
    'The plant requires the defect rate at or below one point five percent and downtime at or ' +
    'below one point five hours. Question: which corrective action should the plant commit to?',
    [BASE_RATE, NOW_RATE]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the corrective action for the line.');
  LayaChoiceOption(FQuestions.O['act'], 'stopline',
    'Stop the whole line for eight hours and inspect every station, which restores the rate but ' +
    'costs nine hundred sixty thousand CNY of lost output');
  LayaChoiceOption(FQuestions.O['act'], 'swapgun',
    'Swap only the torque gun in half an hour for thirty thousand CNY, which brings the rate to two ' +
    'point six percent but leaves the ninety-day calibration rule untouched');
  LayaChoiceOption(FQuestions.O['act'], 'rootfix',
    'Set calibration to fourteen days, retrain the new operators and restore first-piece ' +
    'inspection, which cuts the rate to one point one percent in one hour for sixty thousand CNY');

  mi := 2;
  if FKey = 'stopline' then mi := 0
  else if FKey = 'swapgun' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 不良率 %.1f%% / 停机 %.1f h（达标 %d）',
    [FKey, FRate[mi], FStopH[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判处置方案…）';
  TLayaBusy.Show(Self, '正在判方案…', '六根骨 × 三档处置');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaFishboneForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaFishboneForm.AdviceDone;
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由质量部最后定';

  mi := 2;
  if FKey = 'stopline' then mi := 0
  else if FKey = 'swapgun' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaFishboneForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaFishboneForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'rootfix';

  Caption := '一批电机不良率翻四倍，鱼骨图给你定到枪上（VCL）';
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
    LogLine(Format('start     : %s → 不良率 %.1f%% / 停机 %.1f h',
      [PlanName(m), FRate[m], FStopH[m]]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaFishboneForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaFishboneForm.FormDestroy(Sender: TObject);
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

procedure TLayaFishboneForm.BuildUi;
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
      Caption := '一批电机不良率翻四倍，鱼骨图给你定到枪上';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：装配线一批 1250 台电机，异响不良从 1.2% 突然升到 4.8%，60 台报废。开会吵成一锅粥 —— ' +
        '新人太多、来料不对、天气潮，谁都说自己的因素最重要。鱼骨图人人会画，但画完就挂墙上了，' +
        '六根骨看起来一样粗。这台把鱼骨图做成定量：每根骨标实测偏离和对不良率的贡献百分点，' +
        '骨线粗细 = 贡献大小，一眼看出 3.6 个点里有 1.3 个点长在「机」上；再对最粗那根骨做 5Why，' +
        '一直追到「校准周期 90 天」这条旧规程。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该动哪一刀 ③【换方案】在三档处置间切换对比';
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
      Caption := '鱼骨图（人机料法环测）/ 5Why 追问链 / 三档处置对比';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '处理后不良率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '停机工时'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '直接损失'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 76; Caption := '贡献最大的骨'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 176; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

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
      Caption := '让 laya 判：该动哪一刀'; OnClick := btnAdviceClick;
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
        '鱼骨图为什么要定量：' + sLineBreak +
        '· 只画骨不定量，六根骨一样粗，开会还是吵；' + sLineBreak +
        '· 每根骨必须写「实测偏离」和「贡献百分点」，' + sLineBreak +
        '  否则它只是墙上的装饰画；' + sLineBreak +
        '· 五个为什么只对最粗那根骨问，问散了就没结论；' + sLineBreak +
        '· 只换零件不改规程，两个月后同一个病复发；' + sLineBreak +
        '· 停机 8 小时能压住不良率，但 96 万损失换不来' + sLineBreak +
        '  根因 —— 治标和治本必须分开算账。';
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

procedure TLayaFishboneForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaFishboneForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.

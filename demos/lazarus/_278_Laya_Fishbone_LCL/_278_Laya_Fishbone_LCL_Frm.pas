unit _278_Laya_Fishbone_LCL_Frm;
// ============================================================================
//  _278_Laya_Fishbone - defect rate quadrupled, the fishbone pins it on one gun
//
//  A motor assembly line built 1250 units and the noise defect rate jumped from
//  1.2 to 4.8 percent, scrapping 60 units. The shop floor argues in circles:
//  too many new hires, bad incoming material, humid weather. Everyone can draw
//  a fishbone, but the drawings end up on the wall, because they are purely
//  qualitative - all six bones look equally thick and everyone claims their own
//  factor matters most.
//
//  This demo makes the fishbone quantitative: every bone carries its measured
//  deviation and its share of the defect rate in points, and the bone line width
//  encodes that share. It becomes obvious that 1.3 of the 3.6 extra points grow
//  on the "machine" bone. A 5Why chain then walks that bone down to the rule
//  itself: the 90-day calibration interval.
//
//  Visual: fishbone (horizontal spine plus six slanted bones, width encodes the
//  contribution share), a 5Why chain along the bottom, and a three-plan table.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding(); the DFM-based
//  controls live in the .lfm, so BuildUi is gone and only LayoutAll remains.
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
  NFACT = 6;

  // fishbone body
  SPINE_Y = 235;
  SPINE_X0 = 40;
  SPINE_X1 = 452;
  HEAD_X1 = 456;
  HEAD_X2 = 604;
  HEAD_Y1 = 196;
  HEAD_Y2 = 274;
  BONE_DX = 52;
  BONE_DY = 68;

  // batch
  BATCH = 1250;
  SCRAP = 60;
  BASE_RATE = 1.2;      // normal level before the line change
  NOW_RATE = 4.8;       // this batch

  // criteria
  RATE_CAP = 1.5;       // defect rate must come back under 1.5 percent
  STOP_CAP = 1.5;       // downtime must stay under 1.5 hours

type
  TLayaFishboneForm = class(TForm)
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

    FRate: array[0..NPLAN-1] of Double;      // defect rate after the action, percent
    FStopH: array[0..NPLAN-1] of Double;     // downtime, hours
    FLoss: array[0..NPLAN-1] of Double;      // direct loss, ten thousand CNY

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    procedure Render;
    procedure DrawFishbone(const cv: TCanvas);
    procedure DrawFiveWhy(const cv: TCanvas);
    procedure DrawPlanTable(const cv: TCanvas);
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
  LayaFishboneForm: TLayaFishboneForm;

implementation

{$R *.lfm}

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
    (18, 35, 12, 15, 8, 12);   // contribution in points, sums to 100

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ ------------------------------------------------------------------ models --- }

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

function TLayaFishboneForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'swapgun';
    2: Result := 'rootfix';
  else
    Result := 'stopline';
  end;
end;

function TLayaFishboneForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'swapgun' then Result := 1
  else if k = 'rootfix' then Result := 2
  else Result := 0;
end;

procedure TLayaFishboneForm.ComputeAll;
begin
  // 1. stop the whole line for 8 hours: rate restored, output gone
  FRate[0] := 1.2;
  FStopH[0] := 8.0;
  FLoss[0] := 96.0;

  // 2. swap only the gun: half of the machine bone, but the rule is untouched
  //    and the battery ages again after two weeks
  FRate[1] := 2.6;
  FStopH[1] := 0.5;
  FLoss[1] := 25.0;    // 30k for the gun plus 220k rework

  // 3. calibration interval + retraining + first-piece triple check treats
  //    machine, people and method together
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

{ -------------------------------------------------------------------- draw --- }

procedure TLayaFishboneForm.Render;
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
  cv.TextOut(10, 2, Format('%s  ·  不良率 %.1f%%  ·  停机 %.1f h  ·  损失 %.0f 万',
    [ShortName(FPlan), FRate[FPlan], FStopH[FPlan], FLoss[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 30, '鱼骨图：骨线越粗 = 对这种不良的贡献越大。6 根骨合计 100%，其中 35 个点落在「机」上。');

  FStage := 'fishbone';
  DrawFishbone(cv);
  FStage := 'fivewhy';
  DrawFiveWhy(cv);
  FStage := 'plantable';
  DrawPlanTable(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaFishboneForm.DrawFishbone(const cv: TCanvas);
var
  i, rx, ty, bx, w, mx, my: Integer;
  biggest: Integer;
begin
  // main spine plus arrow head
  cv.Brush.Style := bsSolid;
  cv.Pen.Color := MakeRGB(96, 102, 116);
  cv.Pen.Width := 3;
  cv.MoveTo(SPINE_X0, SPINE_Y);
  cv.LineTo(SPINE_X1, SPINE_Y);

  cv.Brush.Color := MakeRGB(96, 102, 116);
  cv.Polygon([Point(SPINE_X1 + 12, SPINE_Y), Point(SPINE_X1 - 2, SPINE_Y - 7),
              Point(SPINE_X1 - 2, SPINE_Y + 7)]);

  // the fish head: the actual outcome of this batch
  cv.Brush.Color := MakeRGB(250, 236, 236);
  cv.Pen.Color := MakeRGB(206, 132, 128);
  cv.Pen.Width := 2;
  cv.RoundRect(HEAD_X1 + 4, HEAD_Y1, HEAD_X2, HEAD_Y2, 16, 16);
  cv.Brush.Style := bsClear;
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(160, 62, 58);
  cv.TextOut(HEAD_X1 + 16, HEAD_Y1 + 12, '异响不良 4.8%');
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(120, 84, 80);
  cv.TextOut(HEAD_X1 + 16, HEAD_Y1 + 34, Format('本批 %d 台 · 报废 %d 台', [BATCH, SCRAP]));
  cv.TextOut(HEAD_X1 + 16, HEAD_Y1 + 50, Format('改线前 %.1f%%', [BASE_RATE]));

  // find the thickest bone
  biggest := 0;
  for i := 0 to NFACT - 1 do
    if FACT_CON[i] > FACT_CON[biggest] then biggest := i;

  for i := 0 to NFACT - 1 do
    begin
      if i < 3 then rx := 150 + i * 120 else rx := 150 + (i - 3) * 120;
      if i < 3 then ty := SPINE_Y - BONE_DY else ty := SPINE_Y + BONE_DY;
      bx := rx - BONE_DX;

      w := 1 + Round(FACT_CON[i] / 9.0);
      if w > 6 then w := 6;

      if i = biggest then
        begin
          cv.Pen.Color := MakeRGB(198, 84, 76);
          cv.Brush.Color := MakeRGB(198, 84, 76);
        end
      else
        begin
          cv.Pen.Color := MakeRGB(128, 136, 152);
          cv.Brush.Color := MakeRGB(128, 136, 152);
        end;
      cv.Pen.Width := w;
      cv.MoveTo(rx, SPINE_Y);
      cv.LineTo(bx, ty);

      // secondary causes: two short slanted twigs per bone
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

      // factor name plus contribution share
      cv.Brush.Style := bsClear;
      if i = biggest then
        cv.Font.Color := MakeRGB(168, 52, 46)
      else
        cv.Font.Color := MakeRGB(64, 70, 82);
      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      if i < 3 then
        cv.TextOut(bx - 6, ty - 34, Format('%s  %.0f%%', [FACT_NAME[i], FACT_CON[i]]))
      else
        cv.TextOut(bx - 6, ty + 4, Format('%s  %.0f%%', [FACT_NAME[i], FACT_CON[i]]));

      // measured deviation
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(130, 134, 142);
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
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, 352, '5Why：一直问到「规程」这一层，才叫根因');
  cv.Font.Style := [];

  for i := 0 to 4 do
    begin
      x0 := 12 + i * (bw + 8);

      if i = 4 then
        begin
          cv.Brush.Color := MakeRGB(252, 240, 224);
          cv.Pen.Color := MakeRGB(214, 170, 108);
        end
      else
        begin
          cv.Brush.Color := MakeRGB(243, 245, 249);
          cv.Pen.Color := MakeRGB(196, 202, 214);
        end;
      cv.Brush.Style := bsSolid;
      cv.Pen.Width := 1;
      cv.RoundRect(x0, y0, x0 + bw, y0 + bh, 8, 8);

      cv.Brush.Style := bsClear;
      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(150, 154, 162);
      cv.TextOut(x0 + 6, y0 + 3, Format('Why %d', [i + 1]));
      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(48, 52, 62);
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

      // arrow to the next why
      if i < 4 then
        begin
          cv.Pen.Color := MakeRGB(170, 176, 188);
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
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 422, '三档处置方案（判据：不良率 ≤1.5%、停机 ≤1.5 小时）');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 440 + m * 19;
      ok := OkPlan(m);

      // left colour rail
      cv.Brush.Style := bsSolid;
      if ok then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(10, y0 + 1, 14, y0 + 15));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(56, 60, 70);
      cv.TextOut(20, y0, PlanName(m));

      if FRate[m] <= RATE_CAP then cv.Font.Color := MakeRGB(52, 128, 92)
      else cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(252, y0, Format('%.1f%%', [FRate[m]]));

      if FStopH[m] <= STOP_CAP then cv.Font.Color := MakeRGB(52, 128, 92)
      else cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(330, y0, Format('%.1f h', [FStopH[m]]));

      cv.Font.Color := MakeRGB(96, 100, 110);
      cv.TextOut(404, y0, Format('%.0f 万', [FLoss[m]]));

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := MakeRGB(46, 122, 86);
          s := '达标，可执行';
        end
      else if FRate[m] > RATE_CAP then
        begin
          cv.Font.Color := MakeRGB(186, 74, 66);
          s := '不良率没压住';
        end
      else
        begin
          cv.Font.Color := MakeRGB(186, 120, 60);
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
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 498, '结论：扭矩枪 90 天没校准，电池一衰电压就跌、设定偏 12% —— 3.6 个点的不良率是从这一把枪上长出来的。');
  cv.TextOut(10, 516, '全线停 8 小时能压住，但 96 万换不来根因；只换枪 3 万，两周后电池再衰，不良率又爬回 2.6%。');
  cv.TextOut(10, 534, '只有 ③ 把「机」的规程和「人」的复训一起改，6 万块把 4.8% 按到 1.1%，才算把根因拔掉。');
end;

{ --------------------------------------------------------------------- KPIs --- }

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

  lblRule.Caption :=
    '鱼骨图为什么要定量：' + LineEnding +
    '· 只画骨不定量，六根骨一样粗，开会还是吵；' + LineEnding +
    '· 每根骨必须写「实测偏离」和「贡献百分点」，' + LineEnding +
    '  否则它只是墙上的装饰画；' + LineEnding +
    '· 五个为什么只对最粗那根骨问，问散了就没结论；' + LineEnding +
    '· 只换零件不改规程，两个月后同一个病复发；' + LineEnding +
    '· 停机 8 小时能压住不良率，但 96 万损失换不来' + LineEnding +
    '  根因 —— 治标和治本必须分开算账。';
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaFishboneForm.SaveScreenshot;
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

procedure TLayaFishboneForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaFishboneForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 不良率 %.1f%% / 停机 %.1f h（达标 %d）',
    [FKey, FRate[mi], FStopH[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判处置方案…）';
  TLayaBusy.Show(Self, '正在判方案…', '六根骨 × 三档处置');
  FRunner.Start(@AdviceWork, @AdviceDone);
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
      '本机：' + FKey + LineEnding + '不一致 —— 由质量部最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaFishboneForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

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

procedure TLayaFishboneForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'rootfix';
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
      LogLine(Format('start     : %s → 不良率 %.1f%% / 停机 %.1f h',
        [PlanName(m), FRate[m], FStopH[m]]));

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

procedure TLayaFishboneForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaFishboneForm.FormDestroy(Sender: TObject);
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

procedure TLayaFishboneForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaFishboneForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.

unit _293_Laya_Euler_LCL_Frm;
// ============================================================================
//  _293_Laya_Euler - only a piece all three stations flag is a real defect
//
//  A casting line runs three non destructive stations side by side: X ray for
//  porosity, ultrasonic for slag, machine vision for short fills. Each raises its
//  own alarms and all 160 alarms go to manual review, so the review bench drowns.
//  Destructive sampling says the real defect population is only 96 pieces.
//
//  The Euler diagram draws the three alarm sets with radii proportional to the
//  count, scans row by row to find which circles cover each pixel, and shades the
//  seven regions by how many sets overlap. The 87 pieces flagged by all three are
//  all real; the 37 pieces flagged by a single station are almost all false.
//  A two vote rule drops review volume from 160 to 123 with still zero misses.
//
//  Criterion: misses at most 3 and false alarms at most 30.
//  Vision only misses 6; the union passes but sends 160 with 64 false alarms;
//  two votes sends 123, misses 0, keeps 27 false alarms and passes.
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

  // pieces in each of the seven regions
  N_XONLY = 28;
  N_UONLY = 5;
  N_VONLY = 4;
  N_XU    = 17;
  N_XV    = 10;
  N_UV    = 9;
  N_ALL   = 87;

  N_X = 142;      // X ray alarms
  N_U = 118;      // ultrasonic alarms
  N_V = 110;      // vision alarms
  N_UNION = 160;
  N_TRUE  = 96;   // real defects confirmed by destructive sampling

  // how the real defects sit in the regions
  T_ALL = 87;
  T_XU  = 6;
  T_XV  = 2;
  T_UV  = 1;

  MIS_CAP = 3;    // missed defect cap
  FA_CAP  = 30;   // false alarm cap

type
  TLayaEulerForm = class(TForm)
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

    FDet, FMiss, FFA: array[0..NPLAN-1] of Integer;
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure ComputePlans;
    procedure ApplyPlan(m: Integer);
    procedure Render;
    procedure DrawEuler(const cv: TCanvas);
    procedure DrawCards(const cv: TCanvas);
    procedure DrawFooter(const cv: TCanvas);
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
  LayaEulerForm: TLayaEulerForm;

implementation

{$R *.lfm}

const
  CX: array[0..2] of Integer = (212, 288, 256);
  CY: array[0..2] of Integer = (192, 220, 282);
  CR: array[0..2] of Integer = (100, 90, 86);

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function InCircle(k, x, y: Integer): Boolean;
var
  dx, dy: Integer;
begin
  dx := x - CX[k];
  dy := y - CY[k];
  Result := dx * dx + dy * dy <= CR[k] * CR[k];
end;

function MaskColor(mask: Integer): TColor;
begin
  case mask of
    1: Result := MakeRGB(214, 226, 242);   // X only
    2: Result := MakeRGB(212, 238, 218);   // U only
    4: Result := MakeRGB(247, 231, 203);   // V only
    3: Result := MakeRGB(176, 210, 204);   // X and U
    5: Result := MakeRGB(219, 203, 226);   // X and V
    6: Result := MakeRGB(214, 226, 190);   // U and V
  else
    Result := MakeRGB(158, 126, 176);      // all three
  end;
end;

function PlanName(m: Integer): string;
begin
  case m of
    0: Result := '① 只信视觉单机';
    1: Result := '② 三台并集，全送复检';
  else
    Result := '③ 两票制（两台都报才送）';
  end;
end;

function ShortName(m: Integer): string;
begin
  case m of
    0: Result := '视觉单机';
    1: Result := '三台并集';
  else
    Result := '两票制';
  end;
end;

{ ------------------------------------------------------------------- model --- }

procedure TLayaEulerForm.ComputePlans;
begin
  // 1 vision only: of the 110 pieces it flags, the real ones are all three, X+V, U+V
  FDet[0] := N_V;
  FMiss[0] := N_TRUE - (T_ALL + T_XV + T_UV);
  FFA[0] := FDet[0] - (T_ALL + T_XV + T_UV);

  // 2 union of all three: 160 pieces, all sent
  FDet[1] := N_UNION;
  FMiss[1] := N_TRUE - N_TRUE;
  FFA[1] := N_UNION - N_TRUE;

  // 3 two votes: (X and U) or (X and V) or (U and V) = 17 + 10 + 9 + 87 = 123
  FDet[2] := N_XU + N_XV + N_UV + N_ALL;
  FMiss[2] := 0;
  FFA[2] := FDet[2] - N_TRUE;
end;

procedure TLayaEulerForm.ApplyPlan(m: Integer);
begin
  FPlan := m;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaEulerForm.Render;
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
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(10, 4, '三个检测系统报警集合（欧拉图，面积按件数）：颜色越深 = 落在越多台机器的交集里，越像真缺陷。');

  FStage := 'euler';
  DrawEuler(cv);
  FStage := 'cards';
  DrawCards(cv);
  FStage := 'footer';
  DrawFooter(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaEulerForm.DrawEuler(const cv: TCanvas);
var
  y, k, j, n, t, xa, xb, cnt, mask, xm: Integer;
  xs: array[0..7] of Integer;
  ymn, ymx: Integer;
  s: string;
begin
  ymn := CY[0] - CR[0];
  for k := 1 to 2 do
    if CY[k] - CR[k] < ymn then ymn := CY[k] - CR[k];
  ymx := CY[0] + CR[0];
  for k := 1 to 2 do
    if CY[k] + CR[k] > ymx then ymx := CY[k] + CR[k];

  // scanline fill of the seven regions
  cv.Brush.Style := bsSolid;
  for y := ymn to ymx do
    begin
      n := 0;
      for k := 0 to 2 do
        if Abs(y - CY[k]) <= CR[k] then
          begin
            t := CR[k] * CR[k] - Sqr(y - CY[k]);
            xa := CX[k] - Round(Sqrt(t));
            xb := CX[k] + Round(Sqrt(t)) + 1;
            xs[n] := xa; Inc(n);
            xs[n] := xb; Inc(n);
          end;
      if n = 0 then Continue;
      // n is at most 6, insertion sort is enough
      for j := 1 to n - 1 do
        begin
          t := xs[j];
          k := j - 1;
          while (k >= 0) and (xs[k] > t) do
            begin xs[k + 1] := xs[k]; Dec(k); end;
          xs[k + 1] := t;
        end;
      for j := 0 to n - 2 do
        begin
          if xs[j + 1] <= xs[j] then Continue;
          xm := (xs[j] + xs[j + 1]) div 2;
          mask := 0;
          cnt := 0;
          for k := 0 to 2 do
            if InCircle(k, xm, y) then
              begin
                mask := mask or (1 shl k);
                Inc(cnt);
              end;
          if cnt = 0 then Continue;
          cv.Brush.Color := MaskColor(mask);
          cv.FillRect(Rect(xs[j], y, xs[j + 1], y + 1));
        end;
    end;

  // circle outlines
  cv.Pen.Width := 2;
  cv.Pen.Color := MakeRGB(96, 100, 110);
  for k := 0 to 2 do
    begin
      cv.Brush.Style := bsClear;
      cv.Ellipse(CX[k] - CR[k], CY[k] - CR[k], CX[k] + CR[k], CY[k] + CR[k]);
    end;
  cv.Pen.Width := 1;

  // station names and totals
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(46, 50, 58);
  cv.TextOut(CX[0] - CR[0] + 6, CY[0] - CR[0] + 6, 'X 光 ' + IntToStr(N_X));
  cv.TextOut(CX[1] + CR[1] - 78, CY[1] - CR[1] + 6, '超声 ' + IntToStr(N_U));
  cv.TextOut(CX[2] - 76, CY[2] + CR[2] - 18, '视觉 ' + IntToStr(N_V));
  cv.Font.Style := [];

  // counts of the seven regions, positions checked against the circle geometry
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(52, 56, 64);

  cv.TextOut(142, 122, IntToStr(N_XONLY));
  cv.TextOut(344, 194, IntToStr(N_UONLY));
  cv.TextOut(252, 344, IntToStr(N_VONLY));
  cv.TextOut(244, 166, IntToStr(N_XU));
  cv.TextOut(178, 262, IntToStr(N_XV));
  cv.TextOut(320, 268, IntToStr(N_UV));

  s := IntToStr(N_ALL);
  cv.Font.Size := 15;
  cv.TextOut(246 - cv.TextWidth(s) div 2, 222, s);
  cv.Font.Style := [];

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(60, 50, 70);
  cv.TextOut(228, 244, '三台都报');

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(140, 144, 152);
  cv.TextOut(20, 20, '真缺陷 ' + IntToStr(N_TRUE) + ' 件（破坏性抽检）');
end;

procedure TLayaEulerForm.DrawCards(const cv: TCanvas);
var
  m, cy: Integer;
  w: Integer;
begin
  cv.Brush.Style := bsSolid;
  for m := 0 to NPLAN - 1 do
    begin
      cy := 60 + m * 118;
      if m = FPlan then
        cv.Brush.Color := MakeRGB(247, 250, 254)
      else
        cv.Brush.Color := MakeRGB(250, 250, 251);
      cv.FillRect(Rect(436, cy, 630, cy + 108));

      cv.Brush.Style := bsClear;
      if m = FPlan then
        begin
          cv.Pen.Color := MakeRGB(78, 126, 186);
          cv.Pen.Width := 2;
          cv.RoundRect(436, cy, 630, cy + 108, 8, 8);
          cv.Pen.Width := 1;
        end;

      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(46, 50, 58);
      cv.TextOut(446, cy + 8, PlanName(m));
      cv.Font.Style := [];

      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(120, 124, 132);
      cv.TextOut(446, cy + 28, '送复检 ' + IntToStr(FDet[m]) + ' 件');

      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      if FMiss[m] <= MIS_CAP then cv.Font.Color := MakeRGB(44, 132, 92)
      else cv.Font.Color := MakeRGB(190, 66, 58);
      cv.TextOut(446, cy + 46, '漏 ' + IntToStr(FMiss[m]));
      w := cv.TextWidth('漏 ' + IntToStr(FMiss[m]));

      if FFA[m] <= FA_CAP then cv.Font.Color := MakeRGB(44, 132, 92)
      else cv.Font.Color := MakeRGB(190, 66, 58);
      cv.TextOut(446 + w + 18, cy + 46, '误报 ' + IntToStr(FFA[m]));
      cv.Font.Style := [];

      // false alarm bar with the cap marker
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(232, 235, 240);
      cv.FillRect(Rect(446, cy + 66, 620, cy + 74));
      w := Round(FFA[m] * 174 / 70);
      if w > 174 then w := 174;
      if FFA[m] <= FA_CAP then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(206, 140, 132);
      cv.FillRect(Rect(446, cy + 66, 446 + w, cy + 74));
      cv.Brush.Style := bsClear;

      cv.Pen.Color := MakeRGB(96, 100, 108);
      cv.MoveTo(446 + Round(FA_CAP * 174 / 70), cy + 62);
      cv.LineTo(446 + Round(FA_CAP * 174 / 70), cy + 78);

      cv.Font.Size := 8;
      if (FMiss[m] <= MIS_CAP) and (FFA[m] <= FA_CAP) then
        begin
          cv.Font.Color := MakeRGB(44, 132, 92);
          cv.TextOut(446, cy + 84, '判定：通过');
        end
      else
        begin
          cv.Font.Color := MakeRGB(190, 66, 58);
          if FMiss[m] > MIS_CAP then
            cv.TextOut(446, cy + 84, '判定：漏检超标')
          else
            cv.TextOut(446, cy + 84, '判定：误报超标（复检工位顶不住）');
        end;
    end;
end;

procedure TLayaEulerForm.DrawFooter(const cv: TCanvas);
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(226, 230, 236);
  cv.FillRect(Rect(10, 432, PW - 10, 433));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, 440, '为什么两票制刚好：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(90, 94, 102);
  cv.TextOut(10, 456, '三台都报的 87 件，全是真缺陷（三交区那块紫色）；只有单台报的 37 件，一件真的都没有。');
  cv.TextOut(10, 470, '所以"三台都报"一定真，"单台报"多半假；要求两台都报，正好把单台的误报全砍掉，又保住了二交区那 9 件真的。');

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(10, 490, '注意：单台报警的 37 件里也有 1 件真的（超声独报的夹渣很浅）—— 所以不能对单台报警一律不查，要降级抽检。');
  cv.TextOut(10, 504, '读法：圆面积 ∝ 该台报警件数；区域块的颜色深浅 = 落在几台机器的交集里；块内数字 = 该区域件数。');
  cv.TextOut(10, 518, '误报的代价是复检工时，漏检的代价是客诉；这两条曲线在这里正好交叉在"两票"上。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaEulerForm.UpdateKpi;
begin
  lblV1.Caption := Format('%d 件', [FDet[FPlan]]);
  lblV2.Caption := Format('%d 件', [FMiss[FPlan]]);
  lblV3.Caption := Format('%d 件', [FFA[FPlan]]);
  if (FMiss[FPlan] <= MIS_CAP) and (FFA[FPlan] <= FA_CAP) then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else if FMiss[FPlan] > MIS_CAP then
    lblV4.Caption := ShortName(FPlan) + '（漏检超标）'
  else
    lblV4.Caption := ShortName(FPlan) + '（误报超标）';

  lblRule.Caption :=
    '这张图怎么读：' + LineEnding +
    '· 三个圆 = 三台检测机报的警；' + LineEnding +
    '· 圆面积按报警件数定，不是随便画；' + LineEnding +
    '· 色块越深 = 落在越多台的交集里；' + LineEnding +
    '· 三交区那块紫色 87 件，件件是真缺陷；' + LineEnding +
    '· 单台独有的浅色块 37 件，几乎没有真的；' + LineEnding +
    '· 两票制就是把"单台独有"整块扔掉。';
end;

procedure TLayaEulerForm.SaveStatsCsv;
var
  sl: TStringList;
  m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('region,count,true_defect');
    sl.Add(Format('X_only,%d,0', [N_XONLY]));
    sl.Add(Format('U_only,%d,0', [N_UONLY]));
    sl.Add(Format('V_only,%d,1', [N_VONLY]));
    sl.Add(Format('X_and_U,%d,%d', [N_XU, T_XU]));
    sl.Add(Format('X_and_V,%d,%d', [N_XV, T_XV]));
    sl.Add(Format('U_and_V,%d,%d', [N_UV, T_UV]));
    sl.Add(Format('all_three,%d,%d', [N_ALL, T_ALL]));
    sl.Add('');
    sl.Add('plan,sent_to_review,missed,false_alarm,pass');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%d,%d,%d,%d',
        [m + 1, FDet[m], FMiss[m], FFA[m],
         Ord((FMiss[m] <= MIS_CAP) and (FFA[m] <= FA_CAP))]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
  finally
    sl.Free;
  end;
end;

procedure TLayaEulerForm.SaveScreenshot;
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

procedure TLayaEulerForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaEulerForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaEulerForm.AttachService;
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

procedure TLayaEulerForm.AttachWork;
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

procedure TLayaEulerForm.AttachDone;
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

procedure TLayaEulerForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaEulerForm.btnAdviceClick(Sender: TObject);
var
  state: string;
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
    'A casting line runs three non destructive testing stations in parallel: X ray for porosity, ' +
    'ultrasonic for slag inclusions, and machine vision for short fills. Each station raises its own alarms and ' +
    'every alarm goes to manual review, which floods the review station. Destructive sampling shows the true ' +
    'defect population is ninety six pieces, while the three stations together raised one hundred and sixty ' +
    'alarms. X ray raised one hundred and forty two, ultrasonic one hundred and eighteen, vision one hundred and ' +
    'ten. Eighty seven pieces were flagged by all three stations and every one of those is a real defect. ' +
    'Pieces flagged by only one station, thirty seven in total, are almost all false alarms, with only one real ' +
    'defect among them. Nine real defects sit in the two station overlaps. Sending only vision alarms to review ' +
    'misses six real defects. Sending the union of all three misses none but floods review with sixty four false ' +
    'alarms. A two vote rule, requiring any two stations to agree, misses none and cuts false alarms to twenty ' +
    'seven. ' +
    'Question: which review rule should be used?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the review rule.');
  LayaChoiceOption(FQuestions.O['act'], 'vision',
    'Only send vision station alarms to manual review');
  LayaChoiceOption(FQuestions.O['act'], 'union',
    'Send the union of all three stations to manual review');
  LayaChoiceOption(FQuestions.O['act'], 'two',
    'Require any two stations to agree before review');

  LogLine(Format('advice    : 本机 %s → 漏 %d / 误报 %d', [FKey, FMiss[FPlan], FFA[FPlan]]));
  lblAdvice.Caption := '（laya 正在判复检规则…）';
  TLayaBusy.Show(Self, '正在判复检规则…', '三台检测机 × 160 件报警');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaEulerForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaEulerForm.AdviceDone;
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

  mi := 2;
  if key = 'vision' then mi := 0
  else if key = 'union' then mi := 1;

  if mi = FPlan then
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 和本机一致', [ShortName(mi), p * 100])
  else
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 本机主张 %s，按规则以本机为准',
      [ShortName(mi), p * 100, ShortName(FPlan)]);
end;

procedure TLayaEulerForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaEulerForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : X 光 %d / 超声 %d / 视觉 %d，并集 %d，真缺陷 %d',
          [N_X, N_U, N_V, N_UNION, N_TRUE]));
        LogLine(Format('selftest  : 区域 三交 %d / XU %d / XV %d / UV %d / 单台 %d',
          [N_ALL, N_XU, N_XV, N_UV, N_XONLY + N_UONLY + N_VONLY]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 送检 %d / 漏 %d / 误报 %d / 判定 %d',
            [ShortName(m), FDet[m], FMiss[m], FFA[m],
             Ord((FMiss[m] <= MIS_CAP) and (FFA[m] <= FA_CAP))]));
        LogLine('selftest  : 本机 ' + FKey);
        ApplyPlan(2);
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

procedure TLayaEulerForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'two';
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

    ComputePlans;
    ApplyPlan(0);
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
      LogLine(Format('start     : %s → 送检 %d / 漏 %d / 误报 %d / 判定 %d',
        [ShortName(m), FDet[m], FMiss[m], FFA[m],
         Ord((FMiss[m] <= MIS_CAP) and (FFA[m] <= FA_CAP))]));
    ApplyPlan(0);
    Render;
    UpdateKpi;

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

procedure TLayaEulerForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaEulerForm.FormDestroy(Sender: TObject);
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

procedure TLayaEulerForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Top := 120;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaEulerForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.

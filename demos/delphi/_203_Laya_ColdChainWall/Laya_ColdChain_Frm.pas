unit Laya_ColdChain_Frm;
// ============================================================================
//  _203_Laya_ColdChainWall - 冷链温度巡监墙 · 24 探头 × 96 小时
//
//  Why this demo exists: a cold-chain log is a spreadsheet nobody reads until
//  the vaccines are already spoiled. This window turns 24 x 96 readings into a
//  wall you can see across the room: green is in spec, amber is drifting, red
//  is an excursion, blue is a freeze risk. Click a row and that probe unfolds
//  into a 96-hour curve with the 2-8 C band drawn in. laya reads the alarm
//  digest and proposes a dispatch priority; the local rule (peak temperature
//  and consecutive hours) has the final say.
//
//  Files next to the exe:
//      _203_Laya_ColdChainWall_service.json
//      _203_Laya_ColdChainWall_data.csv   probe|zone|hour|temp
//      _203_Laya_ColdChainWall_run.log
//      _203_Laya_ColdChainWall_stats.csv
//      _203_Laya_ColdChainWall_screen.png
//
//  Command line: -selftest  scan, screenshot, close
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Vcl.ComCtrls,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

type
  TColdProbe = record
    Id, Zone: string;
    Temps: array of Double;
  end;

  TAlarm = record
    Probe: Integer;
    Kind: string;
    Peak: Double;
    OutHours: Integer;
    RunHours: Integer;
    Mkt: Double;
    Prio: string;
  end;

  TLayaColdForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure WallMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnScanClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnStepClick(Sender: TObject);
  private
    FBaseName: string;
    FProbes: array of TColdProbe;
    FHours: Integer;
    FOffset: Integer;
    FWindow: Integer;
    FSel: Integer;
    FAlarms: array of TAlarm;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    FCompliance, FWorstMkt: Double;
    FOutCells, FAlarmProbes: Integer;
    pnlHeader, pnlLeft, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath: TLabel;
    lblWallCap, lblCurveCap: TLabel;
    imgWall, imgCurve: TImage;
    btnStep: TButton;
    lblCompCap, lblComp, lblAlarmCap, lblAlarmCnt, lblMktCap, lblMkt,
      lblOutCap, lblOut: TLabel;
    btnScan, btnConnect: TButton;
    lblAdvice: TLabel;
    lstAlarm: TListBox;
    mmoLog: TMemo;
    lblService: TLabel;
    procedure BuildUi;
    procedure LoadData;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure DrawWall;
    procedure DrawCurve;
    procedure Scan;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    function ProbeMkt(i: Integer): Double;
    function WorstAlarm: Integer;
    function Sev(const A: TAlarm): Double;
    function PrioFor(const A: TAlarm): string;
    function LocalPriority: string;
    function PrioText(const P: string): string;
  end;

var
  LayaColdForm: TLayaColdForm;

implementation

{$R *.dfm}

const
  SPEC_LO = 2.0;
  SPEC_HI = 8.0;
  CL_BG = $00F7F7F7;
  CL_INK = $00303030;
  CL_MUTE = $00807070;
  CL_AXIS = $00B0A090;
  CL_OK = $00407A3C;
  CL_WARN = $003070E8;
  CL_HOT = $002020D0;
  CL_COLD = $00C07030;
  CL_ACC = $00B05A00;

function TempColor(T: Double): TColor;
begin
  if T > 10 then Result := $001818B8
  else if T > SPEC_HI then Result := $003060D8
  else if T >= SPEC_LO then
    begin
      // in spec: the closer to the edge, the paler the green
      if (T > 6.8) or (T < 3.2) then Result := $00689A5C
      else Result := $00447E3A;
    end
  else if T >= 0 then Result := $00C08040
  else Result := $00A04820;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaColdForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FHours := 120;
  FWindow := 96;
  FOffset := 24;
  FSel := 6;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '冷链温度巡监墙 · 24 探头 × 96 小时（VCL）';
  ClientWidth := 1240;
  ClientHeight := 880;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  BuildUi;

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  LoadData;

  FRunner := TLayaRunner.Create;
  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FLog.Write_(Format('data       : %d probes x %d hours', [Length(FProbes), FHours]));

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  Scan;
  LogLine(Format('wall       : %d probes, %d hours, window h%d..h%d',
    [Length(FProbes), FHours, FOffset, FOffset + FWindow - 1]));
end;

procedure TLayaColdForm.LoadData;
var
  fn, line: string;
  sl: TStringList;
  i, k, h: Integer;
  f: TArray<string>;
begin
  SetLength(FProbes, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';
  if not FileExists(fn) then
    Exit;
  // 24 fixed rows so the wall never changes shape between runs
  SetLength(FProbes, 24);
  for i := 0 to 23 do
    begin
      FProbes[i].Id := Format('P%.2d', [i + 1]);
      FProbes[i].Zone := 'A';
      SetLength(FProbes[i].Temps, FHours);
      for h := 0 to FHours - 1 do
        FProbes[i].Temps[h] := 4.8;
    end;
  sl := TStringList.Create;
  try
    sl.LoadFromFile(fn, TEncoding.UTF8);
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        if (line = '') or (line[1] = '#') then
          Continue;
        f := line.Split(['|']);
        if Length(f) < 4 then
          Continue;
        if SameText(Trim(f[0]), 'probe') then
          Continue;
        k := StrToIntDef(StringReplace(Trim(f[0]), 'P', '', [rfReplaceAll, rfIgnoreCase]), 0) - 1;
        h := StrToIntDef(Trim(f[2]), -1);
        if (k < 0) or (k > 23) or (h < 0) or (h >= FHours) then
          Continue;
        FProbes[k].Zone := Trim(f[1]);
        FProbes[k].Temps[h] := StrToFloatDef(StringReplace(Trim(f[3]), ',', '.', []), 4.8);
      end;
  finally
    sl.Free;
  end;
end;

procedure TLayaColdForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self;
      Align := alTop;
      Height := 96;
      BevelOuter := bvNone;
      Color := $00F2F4F7;
      ParentBackground := False;
    end;
  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader;
      Left := 16; Top := 8;
      Caption := '冷链温度巡监墙（24 探头 × 96 小时）';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader;
      Left := 16; Top := 42; Width := 1200; Height := 20; AutoSize := False;
      Caption := '用途：疫苗、血袋、生鲜只要离开 2–8°C 一段就会报废。这一面墙把 24 个探头 96 小时的温度摊开，红格就是该打电话的地方。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader;
      Left := 16; Top := 66; Width := 1200; Height := 20; AutoSize := False;
      Caption := '操作路径：① 看墙上的红/橙色块 → ② 点那一行展开曲线 → ③ 点【扫描报警并出建议】，模型给处置优先级，本机按峰值与连续时长定论';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self;
      Align := alBottom;
      Height := 168;
      BevelOuter := bvNone;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom;
      Left := 12; Top := 8; Width := 1210; Height := 112;
      Anchors := [akLeft, akTop, akRight];
      ReadOnly := True;
      ScrollBars := ssBoth;
      WordWrap := False;
      Font.Name := 'Consolas';
      Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom;
      Left := 12; Top := 126; Width := 1200; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlLeft := TPanel.Create(Self);
  with pnlLeft do
    begin
      Parent := Self;
      Align := alLeft;
      Width := 880;
      BevelOuter := bvNone;
      Color := CL_BG;
    end;
  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self;
      Align := alClient;
      BevelOuter := bvNone;
      Color := CL_BG;
    end;

  lblWallCap := TLabel.Create(Self);
  with lblWallCap do
    begin
      Parent := pnlLeft;
      Left := 14; Top := 26; Width := 700; Height := 18; AutoSize := False;
      Caption := '24 探头 × 96 小时（绿=2–8°C 合规，橙=偏高，红=超限，蓝=偏低近冻）';
      Font.Size := 9; Font.Color := CL_INK;
    end;
  btnStep := TButton.Create(Self);
  with btnStep do
    begin
      Parent := pnlLeft;
      Left := 760; Top := 20; Width := 104; Height := 26;
      Caption := '前进 1 小时'; OnClick := btnStepClick;
    end;
  imgWall := TImage.Create(Self);
  with imgWall do
    begin
      Parent := pnlLeft;
      Left := 12; Top := 50; Width := 852; Height := 306;
      OnMouseDown := WallMouseDown;
    end;

  lblCurveCap := TLabel.Create(Self);
  with lblCurveCap do
    begin
      Parent := pnlLeft;
      Left := 14; Top := 364; Width := 840; Height := 18; AutoSize := False;
      Caption := '选中探头曲线';
      Font.Size := 9; Font.Color := CL_INK;
    end;
  imgCurve := TImage.Create(Self);
  with imgCurve do
    begin
      Parent := pnlLeft;
      Left := 12; Top := 386; Width := 852; Height := 206;
    end;

  lblCompCap := TLabel.Create(Self);
  with lblCompCap do
    begin
      Parent := pnlRight; Left := 18; Top := 24; Width := 200; Height := 18;
      Caption := '窗口内温度合规率'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblComp := TLabel.Create(Self);
  with lblComp do
    begin
      Parent := pnlRight; Left := 18; Top := 40; Width := 250; Height := 34;
      Caption := '--'; Font.Size := 24; Font.Style := [fsBold]; Font.Color := CL_OK;
    end;
  lblAlarmCap := TLabel.Create(Self);
  with lblAlarmCap do
    begin
      Parent := pnlRight; Left := 18; Top := 82; Width := 200; Height := 18;
      Caption := '报警探头 / 超限小时'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblAlarmCnt := TLabel.Create(Self);
  with lblAlarmCnt do
    begin
      Parent := pnlRight; Left := 18; Top := 98; Width := 320; Height := 28;
      Caption := '--'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_HOT;
    end;
  lblMktCap := TLabel.Create(Self);
  with lblMktCap do
    begin
      Parent := pnlRight; Left := 18; Top := 132; Width := 200; Height := 18;
      Caption := '最差探头 MKT'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblMkt := TLabel.Create(Self);
  with lblMkt do
    begin
      Parent := pnlRight; Left := 18; Top := 148; Width := 320; Height := 28;
      Caption := '--'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblOutCap := TLabel.Create(Self);
  with lblOutCap do
    begin
      Parent := pnlRight; Left := 18; Top := 180; Width := 320; Height := 18;
      Caption := '（MKT 按 Arrhenius 折算，比最高温度更接近货损）'; Font.Size := 8; Font.Color := CL_MUTE;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 18; Top := 206; Width := 150; Height := 32;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnScan := TButton.Create(Self);
  with btnScan do
    begin
      Parent := pnlRight; Left := 178; Top := 206; Width := 176; Height := 32;
      Caption := '扫描报警并出建议'; OnClick := btnScanClick;
    end;
  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight;
      Left := 18; Top := 248; Width := 330; Height := 96; AutoSize := False;
      Caption := '（点上面按钮：模型读报警摘要给优先级候选，本机按峰值和连续时长定论）';
      Font.Size := 9; Font.Color := CL_INK; WordWrap := True;
    end;
  lstAlarm := TListBox.Create(Self);
  with lstAlarm do
    begin
      Parent := pnlRight;
      Left := 18; Top := 350; Width := 336; Height := 240;
      Anchors := [akLeft, akTop, akRight, akBottom];
      ItemHeight := 20;
      Font.Name := 'Consolas';
      Font.Size := 9;
      IntegralHeight := False;
    end;
end;

procedure TLayaColdForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then
    Exit;
  FClosing := True;
  try
    try
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
    except
      on E: Exception do
        LogLine('screen error: ' + E.Message);
    end;
    try
      SaveStatsCsv;
    except
      on E: Exception do
        LogLine('stats error: ' + E.Message);
    end;
    if (FClient <> nil) and FClient.Connected then
      FClient.Disconnect;
  except
    on E: Exception do
      LogLine('close error: ' + E.ClassName + ': ' + E.Message);
  end;
  if FSelfTest then
    begin
      Application.Terminate;
      PostQuitMessage(0);
    end;
end;

procedure TLayaColdForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  if FClient <> nil then FreeAndNil(FClient);
  if FManager <> nil then FreeAndNil(FManager);
  FreeAndNil(FStates);
  if FQuestions <> nil then FreeAndNil(FQuestions);
  if FLog <> nil then FreeAndNil(FLog);
end;

procedure TLayaColdForm.FormResize(Sender: TObject);
begin
  if Length(FProbes) > 0 then
    begin
      DrawWall;
      DrawCurve;
    end;
end;

procedure TLayaColdForm.LogLine(const S: string);
begin
  if FLog <> nil then
    FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaColdForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      FSel := 6;
      Scan;
      DrawWall;
      DrawCurve;
      SaveStatsCsv;
      Close;
    end;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaColdForm.AttachService;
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

procedure TLayaColdForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := '';
  ok := False;
  try
    if FClient.Connect then
      ok := True
    else if FManager <> nil then
      ok := FManager.Attach(msg) and FClient.Connect;
  except
    ok := False;
  end;
  FServiceReady := ok;
  if msg = '' then
    msg := 'no message';
  FLayaWhy := string(msg);
end;

procedure TLayaColdForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      LogLine('attach ok: ' + FLayaWhy);
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
    end
  else
    begin
      LogLine('attach failed: ' + FLayaWhy);
      lblService.Caption := '服务：连接失败（' + FLayaWhy + '）';
    end;
end;

procedure TLayaColdForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

{ ----------------------------------------------------------------- maths --- }

function TLayaColdForm.ProbeMkt(i: Integer): Double;
// Mean kinetic temperature: the single constant temperature that would age
// the product as much as the real profile. Arrhenius, dH = 83.144 kJ/mol.
const
  DH = 83144.0;
  R = 8.314;
var
  h, n: Integer;
  s, t: Double;
begin
  Result := 0;
  if (i < 0) or (i > High(FProbes)) then Exit;
  s := 0; n := 0;
  for h := FOffset to Min(FHours - 1, FOffset + FWindow - 1) do
    begin
      t := FProbes[i].Temps[h] + 273.15;
      if t < 200 then Continue;
      s := s + Exp(-DH / (R * t));
      Inc(n);
    end;
  if n = 0 then Exit;
  s := s / n;
  if s <= 0 then Exit;
  // MKT = dH / (R * -ln(mean exp(-dH/(R T)))) in Kelvin
  Result := DH / (R * (-Ln(s))) - 273.15;
end;

function TLayaColdForm.WorstAlarm: Integer;
var
  i, best: Integer;
  bestScore: Double;
  score: Double;
begin
  Result := -1;
  best := -1;
  bestScore := -1;
  for i := 0 to High(FAlarms) do
    begin
      score := (FAlarms[i].Peak - SPEC_HI) * 2 + FAlarms[i].RunHours * 3;
      if score > bestScore then
        begin
          bestScore := score;
          best := i;
        end;
    end;
  Result := best;
end;

function TLayaColdForm.Sev(const A: TAlarm): Double;
begin
  if A.Kind = '' then Exit(0);
  if A.Kind = '高温' then
    Result := (A.Peak - SPEC_HI) * 2 + A.RunHours * 3
  else
    Result := (SPEC_LO - A.Peak) * 2 + A.RunHours * 3;
end;

function TLayaColdForm.PrioFor(const A: TAlarm): string;
begin
  if A.Kind = '高温' then
    begin
      if (A.Peak >= 10.0) and (A.RunHours >= 2) then Exit('p1');
      if (A.Peak >= 10.0) or ((A.Peak >= SPEC_HI) and (A.RunHours >= 2)) then Exit('p2');
      Exit('p3');
    end;
  // cold side: a near-freeze is treated as hard as a hot excursion
  if (A.Peak <= 1.0) and (A.RunHours >= 3) then Exit('p1');
  if (A.Peak < SPEC_LO) and (A.RunHours >= 2) then Exit('p2');
  Result := 'p3';
end;

function TLayaColdForm.LocalPriority: string;
var
  w: Integer;
begin
  Result := 'p3';
  w := WorstAlarm;
  if w < 0 then Exit;
  Result := PrioFor(FAlarms[w]);
end;

function TLayaColdForm.PrioText(const P: string): string;
begin
  if P = 'p1' then Result := 'P1 立即隔离并复核'
  else if P = 'p2' then Result := 'P2 当班复核'
  else Result := 'P3 记录观察';
end;

procedure TLayaColdForm.Scan;
var
  i, h, outH, run, bestRun: Integer;
  t, kHot, kCold, kPeak: Double;
  kKind: string;
  nCells, nOk: Integer;
  kMkt: Double;
  tmp: TAlarm;
  a, b: Integer;
begin
  SetLength(FAlarms, 0);
  nCells := 0; nOk := 0; FOutCells := 0; FAlarmProbes := 0;
  FWorstMkt := 0;
  for i := 0 to High(FProbes) do
    begin
      outH := 0; run := 0; bestRun := 0;
      kHot := -999; kCold := 999; kPeak := 0; kKind := '';
      for h := FOffset to Min(FHours - 1, FOffset + FWindow - 1) do
        begin
          t := FProbes[i].Temps[h];
          Inc(nCells);
          if (t >= SPEC_LO) and (t <= SPEC_HI) then
            Inc(nOk)
          else
            begin
              Inc(outH);
              Inc(FOutCells);
              if t > kHot then kHot := t;
              if t < kCold then kCold := t;
            end;
          if (t < SPEC_LO) or (t > SPEC_HI) then
            begin
              Inc(run);
              if run > bestRun then bestRun := run;
            end
          else
            run := 0;
        end;
      if outH > 0 then
        begin
          Inc(FAlarmProbes);
          kMkt := ProbeMkt(i);
          if kMkt > FWorstMkt then FWorstMkt := kMkt;
          // report the side that was actually violated
          if kHot > SPEC_HI then
            begin
              kKind := '高温';
              kPeak := kHot;
            end
          else
            begin
              kKind := '低温';
              kPeak := kCold;
            end;
          SetLength(FAlarms, Length(FAlarms) + 1);
          with FAlarms[High(FAlarms)] do
            begin
              Probe := i;
              Kind := kKind;
              Peak := kPeak;
              OutHours := outH;
              RunHours := bestRun;
              Mkt := kMkt;
              Prio := '';
            end;
        end;
    end;
  if nCells > 0 then FCompliance := nOk / nCells else FCompliance := 0;

  // worst first
  for a := 0 to High(FAlarms) - 1 do
    for b := a + 1 to High(FAlarms) do
      if Sev(FAlarms[b]) > Sev(FAlarms[a]) then
        begin
          tmp := FAlarms[a];
          FAlarms[a] := FAlarms[b];
          FAlarms[b] := tmp;
        end;

  for a := 0 to High(FAlarms) do
    FAlarms[a].Prio := PrioFor(FAlarms[a]);

  lstAlarm.Items.BeginUpdate;
  try
    lstAlarm.Items.Clear;
    for a := 0 to High(FAlarms) do
      lstAlarm.Items.Add(Format('%s %s %4.1f°C %dh  MKT%4.1f  %s',
        [FProbes[FAlarms[a].Probe].Id, FAlarms[a].Kind,
         FAlarms[a].Peak, FAlarms[a].RunHours,
         FAlarms[a].Mkt, Copy(PrioText(FAlarms[a].Prio), 1, 2)]));
  finally
    lstAlarm.Items.EndUpdate;
  end;

  UpdateKpi;
  DrawWall;
  DrawCurve;
end;

procedure TLayaColdForm.UpdateKpi;
var
  h: Integer;
  mx: Double;
begin
  mx := -999;
  for h := FOffset to Min(FHours - 1, FOffset + FWindow - 1) do
    if FProbes[FSel].Temps[h] > mx then mx := FProbes[FSel].Temps[h];
  lblComp.Caption := Format('%.2f%%', [FCompliance * 100]);
  if FCompliance > 0.995 then lblComp.Font.Color := CL_OK else lblComp.Font.Color := CL_WARN;
  lblAlarmCnt.Caption := Format('%d 个探头 / %d 小时', [FAlarmProbes, FOutCells]);
  lblMkt.Caption := Format('%.1f °C', [FWorstMkt]);
  if FWorstMkt > SPEC_HI then lblMkt.Font.Color := CL_HOT else lblMkt.Font.Color := CL_OK;
  lblCurveCap.Caption := Format('选中探头 %s（%s 区）· %d 小时曲线   MKT %.1f°C   峰值 %.1f°C',
    [FProbes[FSel].Id, FProbes[FSel].Zone, FWindow, ProbeMkt(FSel), mx]);
end;

{ ----------------------------------------------------------------- charts -- }

procedure TLayaColdForm.DrawWall;
var
  bmp: TBitmap;
  w, h, x0, y0, cw, rh, i, j, px, py, tw, th: Integer;
  t: Double;
begin
  if (imgWall = nil) or (imgWall.Width < 100) then Exit;
  if Length(FProbes) = 0 then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgWall.Width;
    bmp.Height := imgWall.Height;
    w := bmp.Width; h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;

    x0 := 58; y0 := 18;
    cw := (w - x0 - 12) div FWindow;
    rh := (h - y0 - 40) div 24;
    if cw < 3 then cw := 3;
    if rh < 6 then rh := 6;

    for i := 0 to 23 do
      for j := 0 to FWindow - 1 do
        begin
          if FOffset + j >= FHours then Continue;
          t := FProbes[i].Temps[FOffset + j];
          px := x0 + j * cw;
          py := y0 + i * rh;
          bmp.Canvas.Brush.Style := bsSolid;
          bmp.Canvas.Brush.Color := TempColor(t);
          bmp.Canvas.FillRect(Rect(px, py, px + cw, py + rh));
        end;
    bmp.Canvas.Brush.Style := bsClear;

    // every 6 hours a hairline, so the eye can count without labels everywhere
    bmp.Canvas.Pen.Color := $00E8E8E8;
    for j := 0 to FWindow div 6 do
      begin
        px := x0 + j * 6 * cw;
        bmp.Canvas.MoveTo(px, y0);
        bmp.Canvas.LineTo(px, y0 + 24 * rh);
      end;

    // selected probe frame
    bmp.Canvas.Pen.Color := CL_ACC;
    bmp.Canvas.Pen.Width := 2;
    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Rectangle(x0, y0 + FSel * rh, x0 + FWindow * cw, y0 + (FSel + 1) * rh);
    bmp.Canvas.Pen.Width := 1;

    bmp.Canvas.Font.Name := 'Consolas';
    bmp.Canvas.Font.Size := 7;
    bmp.Canvas.Font.Color := CL_INK;
    for i := 0 to 23 do
      bmp.Canvas.TextOut(6, y0 + i * rh + (rh - 11) div 2, FProbes[i].Id);

    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    for j := 0 to FWindow div 12 do
      bmp.Canvas.TextOut(x0 + j * 12 * cw + 1, y0 + 24 * rh + 3,
        Format('h%d', [FOffset + j * 12]));

    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    bmp.Canvas.TextOut(x0, h - 14, '每小格=1 小时；每 6 小时一根细线；蓝框=当前选中探头');
    imgWall.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaColdForm.DrawCurve;
var
  bmp: TBitmap;
  w, h, x0, y0, pw, ph, j, px, py, py2: Integer;
  t, vmin, vmax: Double;
begin
  if (imgCurve = nil) or (imgCurve.Width < 100) then Exit;
  if Length(FProbes) = 0 then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgCurve.Width;
    bmp.Height := imgCurve.Height;
    w := bmp.Width; h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;

    x0 := 48; y0 := 14; pw := w - 64; ph := h - 42;
    vmin := -2; vmax := 14;

    // spec band 2..8 C first, then the out-of-spec shoulders
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := $00EAF7EC;
    py := y0 + Round((vmax - SPEC_HI) / (vmax - vmin) * ph);
    py2 := y0 + Round((vmax - SPEC_LO) / (vmax - vmin) * ph);
    bmp.Canvas.FillRect(Rect(x0, py, x0 + pw, py2));
    bmp.Canvas.Brush.Color := $00F0F4FB;
    bmp.Canvas.FillRect(Rect(x0, y0, x0 + pw, py));
    bmp.Canvas.Brush.Style := bsClear;

    bmp.Canvas.Pen.Color := CL_AXIS;
    bmp.Canvas.MoveTo(x0, y0); bmp.Canvas.LineTo(x0, y0 + ph);
    bmp.Canvas.MoveTo(x0, y0 + ph); bmp.Canvas.LineTo(x0 + pw, y0 + ph);

    bmp.Canvas.Font.Name := 'Consolas';
    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    for j := 0 to 4 do
      begin
        t := vmin + (vmax - vmin) * j / 4;
        py := y0 + Round((vmax - t) / (vmax - vmin) * ph);
        bmp.Canvas.Pen.Color := $00E0E0E0;
        bmp.Canvas.MoveTo(x0, py); bmp.Canvas.LineTo(x0 + pw, py);
        bmp.Canvas.TextOut(4, py - 8, Format('%.0f', [t]));
      end;

    bmp.Canvas.Pen.Color := CL_ACC;
    bmp.Canvas.Pen.Width := 2;
    for j := 0 to FWindow - 1 do
      begin
        if FOffset + j >= FHours then Break;
        t := FProbes[FSel].Temps[FOffset + j];
        px := x0 + j * pw div (FWindow - 1);
        py := y0 + Round((vmax - t) / (vmax - vmin) * ph);
        if j = 0 then bmp.Canvas.MoveTo(px, py) else bmp.Canvas.LineTo(px, py);
      end;
    bmp.Canvas.Pen.Width := 1;

    // out-of-spec points marked, so a 1-hour spike is not lost in the line
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := CL_HOT;
    for j := 0 to FWindow - 1 do
      begin
        if FOffset + j >= FHours then Break;
        t := FProbes[FSel].Temps[FOffset + j];
        if (t < SPEC_LO) or (t > SPEC_HI) then
          begin
            px := x0 + j * pw div (FWindow - 1);
            py := y0 + Round((vmax - t) / (vmax - vmin) * ph);
            bmp.Canvas.Rectangle(px - 2, py - 2, px + 2, py + 2);
          end;
      end;
    bmp.Canvas.Brush.Style := bsClear;

    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    for j := 0 to 7 do
      bmp.Canvas.TextOut(x0 + j * pw div 8, h - 16, Format('h%d', [FOffset + j * 12]));
    bmp.Canvas.TextOut(x0 + 4, y0 + 2, '绿带 = 2–8°C 合规区；红点 = 超限小时');
    imgCurve.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

{ ------------------------------------------------------------------ mouse -- }

procedure TLayaColdForm.WallMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  x0, y0, rh, idx: Integer;
begin
  x0 := 58; y0 := 18;
  rh := (imgWall.Height - y0 - 40) div 24;
  if rh < 6 then rh := 6;
  if (X < x0) or (Y < y0) then Exit;
  idx := (Y - y0) div rh;
  if (idx < 0) or (idx > 23) then Exit;
  FSel := idx;
  DrawWall;
  UpdateKpi;
  DrawCurve;
  LogLine(Format('select     : %s zone %s, peak %.1f, mkt %.1f',
    [FProbes[FSel].Id, FProbes[FSel].Zone,
     FProbes[FSel].Temps[FOffset], ProbeMkt(FSel)]));
end;

procedure TLayaColdForm.btnStepClick(Sender: TObject);
begin
  if FOffset + 1 + FWindow > FHours then
    FOffset := 0
  else
    Inc(FOffset);
  Scan;
  LogLine(Format('window     : h%d..h%d', [FOffset, FOffset + FWindow - 1]));
end;

{ ------------------------------------------------------------------ laya --- }

procedure TLayaColdForm.btnScanClick(Sender: TObject);
var
  w, i, cnt: Integer;
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  Scan;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。墙、曲线、MKT 都是本机算的，' +
        '但处置优先级要模型读摘要。本机规则结论：' + PrioText(LocalPriority);
      Exit;
    end;
  w := WorstAlarm;
  if w < 0 then
    begin
      lblAdvice.Caption := '这个窗口没有超限探头，不需要处置建议。';
      Exit;
    end;

  cnt := 0;
  for i := 0 to High(FAlarms) do
    if FAlarms[i].Prio = 'p1' then Inc(cnt);
  state := Format(
    'Cold-chain monitoring wall, 24 probes, %.0f-%.0f C spec, %d-hour window. ' +
    '%d probes and %d probe-hours are out of spec; compliance %.2f%%. ' +
    'Worst probe %s in zone %s: %s excursion, peak %.1f C, %d consecutive hours out, ' +
    '%d hours out in total, mean kinetic temperature %.1f C. ' +
    'Second worst %s peak %.1f C for %d hours. ' +
    'Dispatch options: p1 isolate the batch and re-inspect immediately, ' +
    'p2 review during the current shift, p3 log it and keep watching. ' +
    'Pick the priority for the worst probe.',
    [SPEC_LO, SPEC_HI, FWindow, FAlarmProbes, FOutCells, FCompliance * 100,
     FProbes[FAlarms[w].Probe].Id, FProbes[FAlarms[w].Probe].Zone,
     FAlarms[w].Kind, FAlarms[w].Peak, FAlarms[w].RunHours, FAlarms[w].OutHours,
     FAlarms[w].Mkt,
     IfThen(Length(FAlarms) > 1, FProbes[FAlarms[1].Probe].Id, 'none'),
     IfThen(Length(FAlarms) > 1, FAlarms[1].Peak, 0.0),
     IfThen(Length(FAlarms) > 1, FAlarms[1].RunHours, 0)]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'policy',
    'Pick the dispatch priority for the worst probe. Weigh peak temperature and ' +
    'consecutive hours, not the tone of the report.');
  LayaChoiceOption(FQuestions.O['policy'], 'p1', 'Isolate the batch and re-inspect now');
  LayaChoiceOption(FQuestions.O['policy'], 'p2', 'Review during the current shift');
  LayaChoiceOption(FQuestions.O['policy'], 'p3', 'Log it and keep watching');

  LogLine(Format('scan       : alarms=%d worst=%s peak=%.1f run=%dh mkt=%.1f',
    [FAlarmProbes, FProbes[FAlarms[w].Probe].Id, FAlarms[w].Peak,
     FAlarms[w].RunHours, FAlarms[w].Mkt]));
  lblAdvice.Caption := '（laya 正在读报警摘要…）';
  TLayaBusy.Show(Self, '正在判优先级…', '模型读报警摘要，给一个候选');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaColdForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do
      FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaColdForm.AdviceDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key, local: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := '';
  p := 0;
  if FBatch.Ok and (FBatch.Count > 0) then
    begin
      res := FBatch.Item(0);
      if res.Ok then
        begin
          a := res.Answer('policy');
          key := LowerCase(Trim(string(a.Choice)));
          p := a.ProbOf(key);
          FLayaPick := key;
          FTopProb := p;
          LogLine(Format('laya       : 候选 %s（%.2f）', [key, p]));
        end
      else
        LogLine('laya       : 判定失败 res.Ok=False');
    end
  else
    LogLine('laya       : 判定失败 ' + FLayaWhy);

  local := LocalPriority;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机规则：' + PrioText(local) +
        Format('（最差探头峰值 %.1f°C，连续 %d 小时）', [FAlarms[0].Peak, FAlarms[0].RunHours]);
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := Format(
      'laya 候选：%s %.0f%%' + sLineBreak +
      '本机规则：%s' + sLineBreak +
      '→ 两者一致。按这个优先级派工。',
      [PrioText(key), p * 100, PrioText(local)])
  else
    lblAdvice.Caption := Format(
      'laya 候选：%s %.0f%%' + sLineBreak +
      '本机规则：%s' + sLineBreak +
      '→ 不吻合（模型只给 %.0f%%）。以规则为准：%s。' + sLineBreak +
      '峰值与连续时长是硬指标，措辞不改变货损。',
      [PrioText(key), p * 100, PrioText(local), p * 100, PrioText(local)]);
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ------------------------------------------------------------------ files -- }

procedure TLayaColdForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('probes|%d', [Length(FProbes)]));
    sl.Add(Format('window|h%d-h%d', [FOffset, FOffset + FWindow - 1]));
    sl.Add(Format('compliance_pct|%.2f', [FCompliance * 100]));
    sl.Add(Format('alarm_probes|%d', [FAlarmProbes]));
    sl.Add(Format('out_cells|%d', [FOutCells]));
    sl.Add(Format('worst_mkt|%.2f', [FWorstMkt]));
    sl.Add('probe|zone|kind|peak|out_hours|run_hours|mkt|prio');
    for i := 0 to High(FAlarms) do
      sl.Add(Format('%s|%s|%s|%.1f|%d|%d|%.2f|%s',
        [FProbes[FAlarms[i].Probe].Id, FProbes[FAlarms[i].Probe].Zone, FAlarms[i].Kind,
         FAlarms[i].Peak, FAlarms[i].OutHours, FAlarms[i].RunHours,
         FAlarms[i].Mkt, FAlarms[i].Prio]));
    sl.Add('local_priority|' + LocalPriority);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

end.

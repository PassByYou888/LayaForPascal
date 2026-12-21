unit Laya_CutNest_Frm;
// ============================================================================
//  _208_Laya_CutNest - 裁床套裁 · 两种排法在同一卷布上
//
//  Why this demo exists: the cutting room gets a stack of orders and one roll
//  of cloth 150 cm wide. Two ways to lay the markers - fill the width first or
//  fill the length first - and the difference is money, not taste. This window
//  draws both layouts on the same roll, prices the waste at 28 CNY/m2, and
//  lets laya name the layout; the local rule just reads the numbers.
//
//  Files next to the exe:
//      _208_Laya_CutNest_service.json
//      _208_Laya_CutNest_run.log
//      _208_Laya_CutNest_stats.csv
//      _208_Laya_CutNest_screen.png
//  No data csv: the cutting list ships inside Z.Industry.CutNest.
//
//  Command line: -selftest  pick the better plan, screenshot, close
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
  Laya.Async, Laya.Vcl.Bridge, Laya.Visual,
  Z.Industry.CutNest;

type
  TLayaCutForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure PlanMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  private
    FBaseName: string;
    FRes: TCnResult;
    FSel: Integer;                 // 0 = width-first, 1 = length-first
    FPlanRect: array[0..1] of TRect;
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
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath: TLabel;
    lblStageCap: TLabel;
    imgStage: TImage;
    lblKpiCap1, lblKpi1, lblKpiCap2, lblKpi2, lblKpiCap3, lblKpi3: TLabel;
    lblSelCap, lblSel, lblRowsCap, lblRows, lblUtilCap, lblUtil, lblWasteCap, lblWaste, lblRuleCap, lblRule: TLabel;
    btnConnect, btnAdvice: TButton;
    lblAdvice: TLabel;
    mmoLog: TMemo;
    lblService: TLabel;
    procedure BuildUi;
    procedure Recalc;
    procedure DrawStage;
    procedure UpdateKpi;
    procedure ShowPlan;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    function PlanOf(I: Integer): TCnPlan;
    function LocalPick: string;
    function LocalPickText: string;
    function ItemColor(I: Integer): TColor;
    function PlanText(const A: string): string;
  end;

var
  LayaCutForm: TLayaCutForm;

implementation

{$R *.dfm}

const
  ROLL_W = 150.0;          // cm
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00C07020;
  CL_BAD = $002020D0;
  CL_GOOD = $00407A3C;
  CL_WARN = $003070E8;

{ ------------------------------------------------------------------ form --- }

procedure TLayaCutForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FStartTick := GetTickCount;
  FSel := 0;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '裁床套裁 · 两种排法在同一卷布上（VCL）';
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

  FRes := CnAnalyze;
  Recalc;

  FRunner := TLayaRunner.Create;
  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  DrawStage;
  ShowPlan;
  UpdateKpi;
  LogLine(Format('nest       : %d pieces, ideal %.0f cm, width-plan %.0f cm (%.1f%%), length-plan %.0f cm (%.1f%%)',
    [FRes.TotalPieces, FRes.IdealLengthCm,
     FRes.PlanWidth.UsedLengthCm, FRes.PlanWidth.UtilPct,
     FRes.PlanLength.UsedLengthCm, FRes.PlanLength.UtilPct]));
end;

procedure TLayaCutForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    try
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
    except
      on E: Exception do LogLine('screen error: ' + E.Message);
    end;
    if FLog <> nil then FLog.Write_('---- shut-down ----');
  finally
    if FTimer <> nil then FTimer.Enabled := False;
  end;
end;

procedure TLayaCutForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
end;

procedure TLayaCutForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  if (imgStage <> nil) and (pnlStage <> nil) then
    begin
      imgStage.Left := 10;
      imgStage.Top := 34;
      imgStage.Width := pnlStage.ClientWidth - 20;
      imgStage.Height := pnlStage.ClientHeight - 44;
      if imgStage.Height < 260 then imgStage.Height := 260;
    end;
  DrawStage;
end;

{ -------------------------------------------------------------------- ui --- }

procedure TLayaCutForm.BuildUi;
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
      Caption := '裁床套裁 · 同一卷布，两种排法';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1200; Height := 20; AutoSize := False;
      Caption := '用途：150 cm 门幅的布卷，12 张纸样排下去，先填宽还是先填长，差的是料钱——按 28 元/m²、45 元一次铺布算。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1200; Height := 20; AutoSize := False;
      Caption := '操作路径：① 点任一张排样卡 → 右边出这张排法的行数、利用率、浪费金额 → ② 点【让 laya 选排法】，看模型选哪种、本机按省料选哪种';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 148; BevelOuter := bvNone;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1210; Height := 94;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 110; Width := 1200; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Align := alRight; Width := 322; BevelOuter := bvNone; Color := CL_BG;
    end;
  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Align := alClient; BevelOuter := bvNone; Color := CL_BG;
    end;

  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 12; Top := 10; Width := 600; Height := 20; AutoSize := False;
      Caption := '两张排样卡（布卷 150 cm 门幅，纵向为已用料长）';
      Font.Size := 9; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  imgStage := TImage.Create(Self);
  with imgStage do
    begin
      Parent := pnlStage; Left := 10; Top := 34; Width := 880; Height := 500;
      OnMouseDown := PlanMouseDown;
    end;

  lblKpiCap1 := TLabel.Create(Self);
  with lblKpiCap1 do
    begin
      Parent := pnlRight; Left := 16; Top := 10; Width := 140; Height := 18;
      Caption := '理论用长'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi1 := TLabel.Create(Self);
  with lblKpi1 do
    begin
      Parent := pnlRight; Left := 16; Top := 26; Width := 140; Height := 28;
      Caption := '--'; Font.Size := 17; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblKpiCap2 := TLabel.Create(Self);
  with lblKpiCap2 do
    begin
      Parent := pnlRight; Left := 158; Top := 10; Width := 150; Height := 18;
      Caption := '最佳排法'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi2 := TLabel.Create(Self);
  with lblKpi2 do
    begin
      Parent := pnlRight; Left := 158; Top := 26; Width := 150; Height := 28;
      Caption := '--'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := CL_GOOD;
    end;
  lblKpiCap3 := TLabel.Create(Self);
  with lblKpiCap3 do
    begin
      Parent := pnlRight; Left := 16; Top := 60; Width := 290; Height := 18;
      Caption := '换成最优排法能省'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi3 := TLabel.Create(Self);
  with lblKpi3 do
    begin
      Parent := pnlRight; Left := 16; Top := 76; Width := 290; Height := 26;
      Caption := '--'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  lblSelCap := TLabel.Create(Self);
  with lblSelCap do
    begin
      Parent := pnlRight; Left := 16; Top := 114; Width := 290; Height := 18;
      Caption := '当前选中'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblSel := TLabel.Create(Self);
  with lblSel do
    begin
      Parent := pnlRight; Left := 16; Top := 132; Width := 290; Height := 22; AutoSize := False;
      Caption := '--'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblRowsCap := TLabel.Create(Self);
  with lblRowsCap do
    begin
      Parent := pnlRight; Left := 16; Top := 162; Width := 130; Height := 18;
      Caption := '铺布行数'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRows := TLabel.Create(Self);
  with lblRows do
    begin
      Parent := pnlRight; Left := 158; Top := 162; Width := 150; Height := 18;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblUtilCap := TLabel.Create(Self);
  with lblUtilCap do
    begin
      Parent := pnlRight; Left := 16; Top := 184; Width := 130; Height := 18;
      Caption := '利用率'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblUtil := TLabel.Create(Self);
  with lblUtil do
    begin
      Parent := pnlRight; Left := 158; Top := 184; Width := 150; Height := 18;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblWasteCap := TLabel.Create(Self);
  with lblWasteCap do
    begin
      Parent := pnlRight; Left := 16; Top := 206; Width := 130; Height := 18;
      Caption := '浪费金额'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblWaste := TLabel.Create(Self);
  with lblWaste do
    begin
      Parent := pnlRight; Left := 158; Top := 206; Width := 150; Height := 18;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_BAD;
    end;
  lblRuleCap := TLabel.Create(Self);
  with lblRuleCap do
    begin
      Parent := pnlRight; Left := 16; Top := 236; Width := 290; Height := 18;
      Caption := '本机口径（只认料钱）'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 254; Width := 290; Height := 78; AutoSize := False;
      Caption := '--'; Font.Size := 9; Font.Color := CL_INK; WordWrap := True;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 340; Width := 130; Height := 32;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 152; Top := 340; Width := 154; Height := 32;
      Caption := '让 laya 选排法'; OnClick := btnAdviceClick;
    end;
  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 382; Width := 290; Height := 200; AutoSize := False;
      Caption := '（点【让 laya 选排法】：模型看两张卡的数，选一种；本机按省多少料定论）';
      Font.Size := 9; Font.Color := CL_INK; WordWrap := True;
    end;
end;

{ ------------------------------------------------------------------ data --- }

function TLayaCutForm.PlanOf(I: Integer): TCnPlan;
begin
  if I = 0 then Result := FRes.PlanWidth else Result := FRes.PlanLength;
end;

procedure TLayaCutForm.Recalc;
begin
  if FRes.BestName = FRes.PlanWidth.Name then FSel := 0 else FSel := 1;
end;

function TLayaCutForm.ItemColor(I: Integer): TColor;
const
  PAL: array[0..11] of TColor = (
    $00C8A05A, $0088A8C8, $0078A878, $00B07898, $00C09050, $00909070,
    $00A87868, $0070A0A0, $00C8B060, $00889A88, $00B088A8, $0098A8B8);
begin
  Result := PAL[I mod 12];
end;

{ ----------------------------------------------------------------- stage --- }

procedure TLayaCutForm.DrawStage;
var
  bmp: TBitmap;
  w, h, i, j, k, cardW, cardH, rw, rh: Integer;
  p: TCnPlan;
  sc, used, y, rowH, x, pw2: Double;
  R, CR, PR: TRect;
  col: TColor;
begin
  if (imgStage = nil) or (imgStage.Width < 200) then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgStage.Width;
    bmp.Height := imgStage.Height;
    w := bmp.Width; h := bmp.Height;
    bmp.Canvas.Brush.Color := $00FBFBFC;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));

    cardW := (w - 60) div 2;
    cardH := h - 40;
    for i := 0 to 1 do
      begin
        p := PlanOf(i);
        CR := Rect(20 + i * (cardW + 20), 20, 20 + i * (cardW + 20) + cardW, 20 + cardH);
        FPlanRect[i] := CR;

        LVCard(bmp.Canvas, CR, clWhite, IfThen(i = FSel, CL_ACC, $00E0E0E0), 10);
        if i = FSel then
          begin
            bmp.Canvas.Pen.Color := CL_ACC;
            bmp.Canvas.Pen.Width := 2;
            bmp.Canvas.Brush.Style := bsClear;
            bmp.Canvas.RoundRect(CR.Left - 2, CR.Top - 2, CR.Right + 2, CR.Bottom + 2, 12, 12);
            bmp.Canvas.Pen.Width := 1;
            bmp.Canvas.Brush.Style := bsSolid;
          end;

        LVText(bmp.Canvas, CR.Left + 16, CR.Top + 12, p.Name, CL_INK, 11, True);
        LVChip(bmp.Canvas, CR.Right - 118, CR.Top + 10,
          Format('%.1f%%', [p.UtilPct]), LVLight(CL_GOOD, 0.82), CL_GOOD, 9);
        LVText(bmp.Canvas, CR.Left + 16, CR.Top + 38,
          Format('%.0f cm 用长 · %d 行 · 浪费 %.0f 元',
            [p.UsedLengthCm, Length(p.RowList), p.WasteYuan]), CL_MUTE, 8);

        // the roll: width fixed, length scaled
        rw := CR.Right - CR.Left - 52;
        rh := CR.Bottom - CR.Top - 118;
        PR := Rect(CR.Left + 26, CR.Top + 62, CR.Left + 26 + rw, CR.Top + 62 + rh);

        bmp.Canvas.Brush.Color := $00F4F1EA;
        bmp.Canvas.FillRect(PR);
        bmp.Canvas.Pen.Color := $00D8D2C6;
        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.Rectangle(PR.Left, PR.Top, PR.Right, PR.Bottom);
        bmp.Canvas.Brush.Style := bsSolid;

        used := Max(p.UsedLengthCm, 1);
        sc := rh / used;
        y := PR.Top;
        for k := 0 to High(p.RowList) do
          begin
            rowH := p.RowList[k].Height * sc;
            if rowH < 2 then rowH := 2;
            x := PR.Left;
            for j := 0 to High(p.RowList[k].Pieces) do
              begin
                pw2 := p.RowList[k].Pieces[j].W / ROLL_W * rw;
                col := ItemColor(p.RowList[k].Pieces[j].ItemIdx);
                bmp.Canvas.Brush.Color := LVLight(col, 0.15 + 0.1 * ((p.RowList[k].Pieces[j].ItemIdx) mod 3));
                bmp.Canvas.FillRect(Rect(Round(x) + 1, Round(y) + 1,
                  Round(x + pw2) - 1, Round(y + rowH) - 1));
                bmp.Canvas.Pen.Color := LVLight(col, 0.55);
                bmp.Canvas.Brush.Style := bsClear;
                bmp.Canvas.Rectangle(Round(x) + 1, Round(y) + 1, Round(x + pw2) - 1, Round(y + rowH) - 1);
                bmp.Canvas.Brush.Style := bsSolid;
                if (pw2 > 34) and (rowH > 16) then
                  LVTextCenter(bmp.Canvas, Round(x + pw2 / 2), Round(y + rowH / 2) - 7,
                    CnItemName(p.RowList[k].Pieces[i].ItemIdx), $00504030, 7, False);
                x := x + pw2;
              end;
            y := y + rowH;
          end;

        // waste tail
        if y < PR.Bottom then
          begin
            bmp.Canvas.Brush.Color := $00EDE7DC;
            bmp.Canvas.FillRect(Rect(PR.Left, Round(y), PR.Right, PR.Bottom));
            if PR.Bottom - Round(y) > 16 then
              LVTextCenter(bmp.Canvas, (PR.Left + PR.Right) div 2, Round(y) + 4,
                '余料 ' + Format('%.0f cm', [(PR.Bottom - y) / sc]), CL_MUTE, 7);
          end;

        LVText(bmp.Canvas, PR.Left, PR.Bottom + 8,
          Format('门幅 150 cm，实际用长 %.0f cm', [p.UsedLengthCm]), CL_MUTE, 8);
        if p.Name = FRes.BestName then
          LVChip(bmp.Canvas, PR.Left, PR.Bottom + 26, '本机推荐', LVLight(CL_ACC, 0.84), CL_ACC, 8)
        else
          LVChip(bmp.Canvas, PR.Left, PR.Bottom + 26,
            Format('多花 %.0f 元', [p.WasteYuan - PlanOf(1 - i).WasteYuan]),
            $00F0F0F0, CL_MUTE, 8);
      end;

    imgStage.Picture.Bitmap.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaCutForm.PlanMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i: Integer;
begin
  for i := 0 to 1 do
    if (X >= FPlanRect[i].Left) and (X <= FPlanRect[i].Right) and
       (Y >= FPlanRect[i].Top) and (Y <= FPlanRect[i].Bottom) then
      begin
        FSel := i;
        DrawStage;
        ShowPlan;
        LogLine(Format('select     : %s, used %.0f cm, util %.1f%%, waste %.0f yuan',
          [PlanOf(i).Name, PlanOf(i).UsedLengthCm, PlanOf(i).UtilPct, PlanOf(i).WasteYuan]));
        Exit;
      end;
end;

{ ------------------------------------------------------------------- kpi --- }

procedure TLayaCutForm.UpdateKpi;
begin
  lblKpi1.Caption := Format('%.0f cm', [FRes.IdealLengthCm]);
  if FRes.BestName = FRes.PlanWidth.Name then lblKpi2.Caption := '按宽度优先'
  else lblKpi2.Caption := '按长度优先';
  lblKpi3.Caption := Format('%.0f 元 / %.0f cm 布', [FRes.SaveYuan, FRes.SaveLengthCm]);
end;

procedure TLayaCutForm.ShowPlan;
var
  p: TCnPlan;
  other: TCnPlan;
  d: Double;
begin
  p := PlanOf(FSel);
  other := PlanOf(1 - FSel);
  lblSel.Caption := p.Name;
  lblRows.Caption := Format('%d 行', [Length(p.RowList)]);
  lblUtil.Caption := Format('%.1f%%', [p.UtilPct]);
  lblWaste.Caption := Format('%.0f 元', [p.WasteYuan]);
  d := p.WasteYuan - other.WasteYuan;
  if d > 0 then
    lblRule.Caption := '这张比另一张多浪费 ' + Format('%.0f', [d]) + ' 元，' +
      '按 28 元/m² 的料价和 45 元一次的铺布费算，不划算。换另一张。'
  else
    lblRule.Caption := '这张就是便宜的那张：省下 ' + Format('%.0f', [Abs(d)]) + ' 元料钱，' +
      '行数 ' + IntToStr(Length(p.RowList)) + '，换排法不需要换设备。';
end;

function TLayaCutForm.LocalPick: string;
begin
  if FRes.BestName = FRes.PlanWidth.Name then Result := 'width' else Result := 'length';
end;

function TLayaCutForm.LocalPickText: string;
begin
  if LocalPick = 'width' then
    Result := FRes.PlanWidth.Name + '（利用率 ' + Format('%.1f%%', [FRes.PlanWidth.UtilPct]) + '）'
  else
    Result := FRes.PlanLength.Name + '（利用率 ' + Format('%.1f%%', [FRes.PlanLength.UtilPct]) + '）';
end;

function TLayaCutForm.PlanText(const A: string): string;
begin
  if A = 'width' then
    Result := FRes.PlanWidth.Name + '（' + Format('%.0f cm，%.1f%%）', [FRes.PlanWidth.UsedLengthCm, FRes.PlanWidth.UtilPct])
  else if A = 'length' then
    Result := FRes.PlanLength.Name + '（' + Format('%.0f cm，%.1f%%）', [FRes.PlanLength.UsedLengthCm, FRes.PlanLength.UtilPct])
  else
    Result := A;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaCutForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaCutForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      Recalc;
      DrawStage;
      ShowPlan;
      UpdateKpi;
      Update;
      Application.ProcessMessages;
      Update;
      SaveStatsCsv;
      Close;
    end;
end;

procedure TLayaCutForm.AttachService;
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

procedure TLayaCutForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
  except
    ok := False;
  end;
  FServiceReady := ok;
  if msg = '' then msg := 'no message';
  FLayaWhy := string(msg);
end;

procedure TLayaCutForm.AttachDone;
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

procedure TLayaCutForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaCutForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。两张卡都是本机排的，本机结论：' + LocalPickText;
      Exit;
    end;

  state := Format(
    'Cutting room nesting. Roll width %.0f cm, %d pieces, total area %.0f cm2, ideal length %.0f cm. ' +
    'Plan A (fill width first) uses %.0f cm, utilization %.1f%%, waste %.0f yuan, %d rows. ' +
    'Plan B (fill length first) uses %.0f cm, utilization %.1f%%, waste %.0f yuan, %d rows. ' +
    'Cloth costs 28 yuan per square meter and each spread costs 45 yuan. ' +
    'Options: width means plan A, length means plan B. Which plan should the cutting room run?',
    [ROLL_W, FRes.TotalPieces, FRes.TotalAreaCm2, FRes.IdealLengthCm,
     FRes.PlanWidth.UsedLengthCm, FRes.PlanWidth.UtilPct, FRes.PlanWidth.WasteYuan,
     Length(FRes.PlanWidth.RowList),
     FRes.PlanLength.UsedLengthCm, FRes.PlanLength.UtilPct, FRes.PlanLength.WasteYuan,
     Length(FRes.PlanLength.RowList)]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'plan',
    'Pick the nesting plan for this cutting order. Judge by used length and waste money.');
  LayaChoiceOption(FQuestions.O['plan'], 'width', 'Plan A: fill the width first');
  LayaChoiceOption(FQuestions.O['plan'], 'length', 'Plan B: fill the length first');

  LogLine(Format('advice     : local=%s (waste %.0f vs %.0f)',
    [LocalPick, FRes.PlanWidth.WasteYuan, FRes.PlanLength.WasteYuan]));
  lblAdvice.Caption := '（laya 正在算这两张卡…）';
  TLayaBusy.Show(Self, '正在选排法…', '模型读两张卡，选一种');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaCutForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaCutForm.AdviceDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key, local: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FBatch.Ok and (FBatch.Count > 0) then
    begin
      res := FBatch.Item(0);
      if res.Ok then
        begin
          a := res.Answer('plan');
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

  local := LocalPick;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机按料钱：' + LocalPickText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya 选：' + PlanText(key) + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机选：' + LocalPickText + sLineBreak +
      '两边一致 → 就按这张铺。'
  else
    lblAdvice.Caption := 'laya 选：' + PlanText(key) + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机选：' + LocalPickText + sLineBreak +
      '不一致 → 以省料为准。' + sLineBreak +
      '模型可以提议，账要按料价算。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ------------------------------------------------------------------ files -- }

procedure TLayaCutForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('pieces|%d', [FRes.TotalPieces]));
    sl.Add(Format('total_area_cm2|%.0f', [FRes.TotalAreaCm2]));
    sl.Add(Format('ideal_length_cm|%.0f', [FRes.IdealLengthCm]));
    sl.Add(Format('plan_width_cm|%.0f', [FRes.PlanWidth.UsedLengthCm]));
    sl.Add(Format('plan_width_util|%.2f', [FRes.PlanWidth.UtilPct]));
    sl.Add(Format('plan_width_waste|%.0f', [FRes.PlanWidth.WasteYuan]));
    sl.Add(Format('plan_length_cm|%.0f', [FRes.PlanLength.UsedLengthCm]));
    sl.Add(Format('plan_length_util|%.2f', [FRes.PlanLength.UtilPct]));
    sl.Add(Format('plan_length_waste|%.0f', [FRes.PlanLength.WasteYuan]));
    sl.Add('best|' + FRes.BestName);
    sl.Add(Format('save_yuan|%.0f', [FRes.SaveYuan]));
    sl.Add(Format('save_cm|%.0f', [FRes.SaveLengthCm]));
    sl.Add('selected|' + PlanOf(FSel).Name);
    sl.Add('local_pick|' + LocalPick);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

end.

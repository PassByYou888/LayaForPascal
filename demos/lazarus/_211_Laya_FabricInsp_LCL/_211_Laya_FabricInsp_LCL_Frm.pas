unit _211_Laya_FabricInsp_LCL_Frm;
// ============================================================================
//  _211_Laya_FabricInsp_LCL - 验布机 · 哪一处该记分（Lazarus / LCL）
//
//  Ported from S:\LayaPascal_Demo\_211_Laya_FabricInsp (VCL). The original
//  built its window in code; this port keeps the same geometry but declares
//  every control in the .lfm, because a window is something a human has to
//  drag, resize and click, and LCL's designer is the only place where that
//  layout can be inspected without running the program.
//
//  Why this demo exists: a fabric mill inspects kilometres of cloth per day,
//  and the real argument is never "is there a defect" but "does this one
//  count". Machine pre-marking over-reports: light fuzz and colour specks
//  that are inside the standard get boxed, the inspector wipes them off one
//  by one, and wiping one real defect turns a second-quality roll into
//  off-quality. This demo puts that decision on a piece of cloth: orange
//  dotted boxes are the machine's pre-marks, dragging the brush over them
//  erases them, and the score and the grade move at once.
//
//  Scoring rule (ASTM D5430 four-point system): a defect under 7.6 cm scores
//  1, under 15.2 cm scores 2, under 22.9 cm scores 3, anything longer scores 4;
//  20 points or less per 100 square yards is first quality.
//
//  Files next to the exe (no absolute paths anywhere):
//      _211_Laya_FabricInsp_LCL_service.json
//      _211_Laya_FabricInsp_LCL_run.log
//      _211_Laya_FabricInsp_LCL_stats.csv
//      _211_Laya_FabricInsp_LCL_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest   erase every false mark, save, screenshot, exit
// ============================================================================
{$IFDEF FPC}
  {$mode objfpc}{$H+}   // objfpc: $MODE DELPHI rejects '@Method' for method pointers
{$ENDIF FPC}

interface

uses
  SysUtils, Classes, Math, Types, StrUtils,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, ComCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy, Laya.Visual, Laya.Canvas2D;

type
  TLayaFabricForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlRight: TPanel;
    lblKpiCap1: TLabel;
    lblKpi1: TLabel;
    lblKpiCap2: TLabel;
    lblKpi2: TLabel;
    lblKpiCap3: TLabel;
    lblKpi3: TLabel;
    lblKpiCap4: TLabel;
    lblKpi4: TLabel;
    lblScoreCap: TLabel;
    lblScore: TLabel;
    lblGradeCap: TLabel;
    lblGrade: TLabel;
    lblMissCap: TLabel;
    lblMiss: TLabel;
    btnMode: TButton;
    btnReset: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgCloth: TImage;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure ClothMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ClothMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure ClothMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnConnectClick(Sender: TObject);
    procedure btnModeClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure btnResetClick(Sender: TObject);
  private
    FBaseName: string;
    FBase, FCloth: TBitmap;
    FMarked: array[0..8] of Boolean;
    FEraseMode: Boolean;
    FBrush: TPoint;
    FBrushOn, FDragging: Boolean;
    FDirty: Integer;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest,
      FSelfDone, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    procedure DrawCloth;
    procedure LayoutStage;
    procedure ApplyBrush(X, Y: Integer);
    procedure UpdateKpi;
    procedure ShowDefect(I: Integer; const AText: string);
    function PanelRect(Panel: Integer): TRect;
    function DefectPoint(I: Integer): TPoint;
    function KeptCount: Integer;
    function MissedCount: Integer;
    function KeptScore: Integer;
    function AreaYd2: Double;
    function ScorePer100: Double;
    function GradeText: string;
    function LocalKey: string;
    procedure ResetMarks;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
  end;

var
  LayaFabricForm: TLayaFabricForm;

implementation

{$R *.lfm}

const
  NDEF = 9;
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00C07020);
  CL_BAD = TColor($002020D0);
  CL_GOOD = TColor($00407A3C);
  CL_CLOTH = TColor($00D8EAF1);

  PANEL_LEN_CM = 250.0;   // each of the four panels covers 2.5 m of cloth
  ROLL_WIDTH_CM = 150.0;

type
  // The defect name lives in a separate constant array on purpose: FPC in
  // Delphi mode is happy with short strings inside a typed record constant,
  // but an AnsiString field there is a portability trap, and the names never
  // change at run time anyway.
  TDefect = record
    Panel: Integer;
    FX, FY: Double;
    Kind: Integer;      // 0 hole, 1 colour bar, 2 broken end, 3 weft bar,
                        // 4 fuzz/oil spot, 5 knot
    LenCm: Double;
    IsReal: Boolean;
    Score: Integer;
  end;

const
  // The machine pre-marked nine places; only four of them are worth points.
  Defs: array[0..NDEF - 1] of TDefect = (
    (Panel: 0; FX: 0.18; FY: 0.42; Kind: 2; LenCm: 25; IsReal: True;  Score: 1),
    (Panel: 0; FX: 0.62; FY: 0.20; Kind: 4; LenCm: 0;  IsReal: False; Score: 0),
    (Panel: 1; FX: 0.30; FY: 0.66; Kind: 1; LenCm: 8;  IsReal: True;  Score: 1),
    (Panel: 1; FX: 0.74; FY: 0.30; Kind: 4; LenCm: 0;  IsReal: False; Score: 0),
    (Panel: 2; FX: 0.22; FY: 0.28; Kind: 3; LenCm: 12; IsReal: True;  Score: 1),
    (Panel: 2; FX: 0.66; FY: 0.62; Kind: 5; LenCm: 0;  IsReal: False; Score: 0),
    (Panel: 3; FX: 0.26; FY: 0.70; Kind: 5; LenCm: 0;  IsReal: True;  Score: 1),
    (Panel: 3; FX: 0.58; FY: 0.24; Kind: 4; LenCm: 0;  IsReal: False; Score: 0),
    (Panel: 3; FX: 0.82; FY: 0.58; Kind: 4; LenCm: 0;  IsReal: False; Score: 0));

  DefName: array[0..NDEF - 1] of string = (
    '断经 25cm', '轻微起毛', '色条 8cm', '极小红点', '稀密路 12cm',
    '正常结头', '结头超限', '布边卷边', '正常色差');

{ ------------------------------------------------------------------ form --- }

procedure TLayaFabricForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FEraseMode := True;
  FBrushOn := False;
  FDragging := False;
  FDirty := 0;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  // FBase must exist before the first DrawCloth; the form is already sized by
  // the .lfm at this point, so a single LayoutStage covers both the bitmap and
  // the cloth picture.
  ResetMarks;
  LayoutStage;

  LogLine(Format('cloth      : 4 段 10 m, 机器预标 %d 处, 该记分 %d 处 %d 分, %.1f/百平方码, %s',
    [NDEF, KeptCount, KeptScore, ScorePer100, GradeText]));

  FRunner := TLayaRunner.Create;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaFabricForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaFabricForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FCloth);
  FreeAndNil(FBase);
  FreeAndNil(FLog);
end;

procedure TLayaFabricForm.LayoutStage;
begin
  if (imgCloth = nil) or (pnlStage = nil) then Exit;
  imgCloth.Left := 10;
  imgCloth.Top := 34;
  imgCloth.Width := pnlStage.ClientWidth - 20;
  imgCloth.Height := pnlStage.ClientHeight - 46;
  if imgCloth.Height < 340 then imgCloth.Height := 340;
  DrawCloth;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaFabricForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutStage;
end;

{ ---------------------------------------------------------------- cloth --- }

function TLayaFabricForm.PanelRect(Panel: Integer): TRect;
var
  W, H, cw, ch, gap, mx, my: Integer;
begin
  if (imgCloth = nil) or (imgCloth.Width < 20) then
    begin
      Result := Rect(0, 0, 1, 1);
      Exit;
    end;
  W := imgCloth.Width;
  H := imgCloth.Height;
  gap := 14;
  mx := 16;
  my := 14;
  cw := (W - mx * 2 - gap) div 2;
  ch := (H - my * 2 - gap - 16) div 2;   // leave the ruler a line at the bottom
  Result := Rect(mx + (Panel mod 2) * (cw + gap),
                 my + (Panel div 2) * (ch + gap),
                 mx + (Panel mod 2) * (cw + gap) + cw,
                 my + (Panel div 2) * (ch + gap) + ch);
end;

function TLayaFabricForm.DefectPoint(I: Integer): TPoint;
var
  R: TRect;
begin
  R := PanelRect(Defs[I].Panel);
  Result := Point(R.Left + Round((R.Right - R.Left) * Defs[I].FX),
                  R.Top + Round((R.Bottom - R.Top) * Defs[I].FY));
end;

{ The cloth itself never changes while the window lives: four woven panels,
  edge lines and metre marks are painted once into FBase, and every redraw
  copies that bitmap. Erasing a mark must not cost a full repaint of the
  fabric texture - the brush is dragged, so this runs dozens of times a second. }
procedure TLayaFabricForm.DrawCloth;
var
  i, j, cx, cy, lenPx: Integer;
  W, H, cw, ch, gap, mx, my: Integer;
  R, CR, DR: TRect;
  p: TPoint;

  procedure BuildBase;
  var
    k, q, cx1: Integer;
    PR, PCR: TRect;
  begin
    FreeAndNil(FBase);
    FBase := TBitmap.Create;
    FBase.Width := imgCloth.Width;
    FBase.Height := imgCloth.Height;
    FBase.Canvas.Brush.Color := CL_BG;
    FBase.Canvas.FillRect(Rect(0, 0, FBase.Width, FBase.Height));

    for k := 0 to 3 do
      begin
        PR := PanelRect(k);
        LVCard(FBase.Canvas, PR, CL_CLOTH, TColor($00BCCED6), 6);
        PCR := Rect(PR.Left + 3, PR.Top + 3, PR.Right - 3, PR.Bottom - 3);
        FBase.Canvas.Brush.Color := TColor($00D8EAF1);
        FBase.Canvas.FillRect(PCR);
        C2Weave(FBase.Canvas, PCR, 6, 1, TColor($00D8EAF1), TColor($00BCD2DC));
        // Weft lines: pale horizontal strokes, so the panel reads as woven
        // cloth instead of a diagonal-patterned sheet of paper.
        FBase.Canvas.Pen.Color := TColor($00C8DCE6);
        q := PCR.Top + 3;
        while q < PCR.Bottom do
          begin
            FBase.Canvas.MoveTo(PCR.Left, q);
            FBase.Canvas.LineTo(PCR.Right, q);
            Inc(q, 4);
          end;
        C2Grain(FBase.Canvas, PCR, 26, TColor($00A4BCC8), 991 + k);

        FBase.Canvas.Pen.Color := TColor($00AEC5CF);
        FBase.Canvas.Pen.Width := 1;
        FBase.Canvas.MoveTo(PR.Left + 10, PR.Top + 3);
        FBase.Canvas.LineTo(PR.Left + 10, PR.Bottom - 3);
        FBase.Canvas.MoveTo(PR.Right - 10, PR.Top + 3);
        FBase.Canvas.LineTo(PR.Right - 10, PR.Bottom - 3);

        LVText(FBase.Canvas, PR.Left + 16, PR.Top + 6,
          Format('第 %d 段  %.1f–%.1f m', [k + 1, k * 2.5, (k + 1) * 2.5]),
          TColor($008098A0), 8, False);
        LVTextRight(FBase.Canvas, PR.Right - 16, PR.Top + 6, '门幅 150 cm',
          TColor($008098A0), 8);

        // A pale mark every 50 cm gives the panel a sense of scale.
        FBase.Canvas.Pen.Color := TColor($00D8CEC0);
        for q := 1 to 4 do
          begin
            cx1 := PR.Left + Round((PR.Right - PR.Left) * q / 5);
            FBase.Canvas.MoveTo(cx1, PR.Top + 20);
            FBase.Canvas.LineTo(cx1, PR.Bottom - 16);
          end;
      end;

    LVText(FBase.Canvas, 16, FBase.Height - 17, '0 m', CL_MUTE, 8);
    LVTextRight(FBase.Canvas, FBase.Width - 16, FBase.Height - 17, '10 m（抽检）', CL_MUTE, 8);
  end;

begin
  if imgCloth = nil then Exit;
  if (imgCloth.Width < 20) or (imgCloth.Height < 20) then Exit;

  // The base bitmap is rebuilt only when the stage changed size; the cheap
  // test is the bitmap's own dimensions against the image control.
  if (FBase = nil) or (FBase.Width <> imgCloth.Width) or
     (FBase.Height <> imgCloth.Height) then
    BuildBase;

  if FCloth = nil then FCloth := TBitmap.Create;
  FCloth.Width := FBase.Width;
  FCloth.Height := FBase.Height;
  FCloth.Canvas.Draw(0, 0, FBase);
  FCloth.Canvas.Font.Name := 'Microsoft YaHei UI';
  FCloth.Canvas.Font.Size := 8;

  for i := 0 to NDEF - 1 do
    begin
      R := PanelRect(Defs[i].Panel);
      lenPx := Round((R.Right - R.Left) * Defs[i].LenCm / PANEL_LEN_CM);
      if lenPx < 22 then lenPx := 22;
      p := DefectPoint(i);
      DR := Rect(p.X - lenPx div 2, p.Y - 12, p.X + lenPx div 2, p.Y + 12);
      cx := (DR.Left + DR.Right) div 2;
      cy := (DR.Top + DR.Bottom) div 2;

      // The defect itself.
      FCloth.Canvas.Pen.Width := 1;
      case Defs[i].Kind of
        0:
          begin
            FCloth.Canvas.Brush.Color := clWhite;
            FCloth.Canvas.Pen.Color := TColor($00504030);
            FCloth.Canvas.Ellipse(cx - 8, cy - 8, cx + 8, cy + 8);
          end;
        1:
          begin
            FCloth.Canvas.Brush.Color := TColor($00687898);
            FCloth.Canvas.FillRect(Rect(DR.Left, cy - 4, DR.Right, cy + 4));
          end;
        2:
          begin
            FCloth.Canvas.Pen.Color := TColor($00506080);
            FCloth.Canvas.Pen.Width := 2;
            FCloth.Canvas.MoveTo(cx, cy - 16);
            FCloth.Canvas.LineTo(cx, cy + 16);
            FCloth.Canvas.Pen.Color := TColor($008090A8);
            FCloth.Canvas.MoveTo(cx + 4, cy - 12);
            FCloth.Canvas.LineTo(cx + 4, cy + 12);
            FCloth.Canvas.Pen.Width := 1;
          end;
        3:
          begin
            FCloth.Canvas.Pen.Color := TColor($00A89C82);
            j := cy - 8;
            while j < cy + 8 do
              begin
                FCloth.Canvas.MoveTo(DR.Left, j);
                FCloth.Canvas.LineTo(DR.Right, j);
                Inc(j, 3);
              end;
          end;
        4:
          begin
            FCloth.Canvas.Brush.Color := TColor($00C8BEA6);
            FCloth.Canvas.Pen.Color := TColor($00D8CEB8);
            FCloth.Canvas.Ellipse(cx - 10, cy - 7, cx + 10, cy + 7);
          end;
        5:
          begin
            FCloth.Canvas.Brush.Color := TColor($00605848);
            FCloth.Canvas.Pen.Color := TColor($00605848);
            FCloth.Canvas.Ellipse(cx - 4, cy - 4, cx + 4, cy + 4);
            FCloth.Canvas.MoveTo(cx - 7, cy);
            FCloth.Canvas.LineTo(cx + 7, cy);
            FCloth.Canvas.MoveTo(cx, cy - 7);
            FCloth.Canvas.LineTo(cx, cy + 7);
          end;
      end;

      if FMarked[i] then
        begin
          // Kept: a solid green frame, a tick and the points it is worth.
          FCloth.Canvas.Pen.Color := CL_GOOD;
          FCloth.Canvas.Pen.Width := 2;
          FCloth.Canvas.Brush.Style := bsClear;
          FCloth.Canvas.Rectangle(DR.Left - 5, DR.Top - 5, DR.Right + 5, DR.Bottom + 5);
          FCloth.Canvas.Brush.Style := bsSolid;
          FCloth.Canvas.Pen.Width := 1;
          FCloth.Canvas.MoveTo(DR.Left - 2, DR.Top - 8);
          FCloth.Canvas.LineTo(DR.Left + 3, DR.Top - 3);
          FCloth.Canvas.LineTo(DR.Left + 11, DR.Top - 13);
          LVChip(FCloth.Canvas, DR.Left, DR.Bottom + 6,
            Format('%d 分', [Defs[i].Score]), LVLight(CL_GOOD, 0.84), CL_GOOD, 7);
        end
      else
        begin
          // Cleared: the machine's dotted frame is all that is left of it.
          FCloth.Canvas.Pen.Color := TColor($002880E0);
          FCloth.Canvas.Pen.Style := psDot;
          FCloth.Canvas.Brush.Style := bsClear;
          FCloth.Canvas.Rectangle(DR.Left - 5, DR.Top - 5, DR.Right + 5, DR.Bottom + 5);
          FCloth.Canvas.Brush.Style := bsSolid;
          FCloth.Canvas.Pen.Style := psSolid;
          LVChip(FCloth.Canvas, DR.Left, DR.Bottom + 6, '机器预标',
            TColor($00E8F0FA), TColor($002880E0), 7);
        end;

      // Erasing a real defect is a miss, and a miss costs more than a downgrade:
      // the customer finds it after the roll has shipped.
      if (not FMarked[i]) and Defs[i].IsReal and ((FDirty and (1 shl i)) <> 0) then
        begin
          FCloth.Canvas.Pen.Color := CL_BAD;
          FCloth.Canvas.Pen.Width := 2;
          FCloth.Canvas.Brush.Style := bsClear;
          FCloth.Canvas.Ellipse(DR.Left - 12, DR.Top - 12, DR.Right + 12, DR.Bottom + 12);
          FCloth.Canvas.Brush.Style := bsSolid;
          FCloth.Canvas.Pen.Width := 1;
          LVText(FCloth.Canvas, DR.Left - 6, DR.Bottom + 26, '漏检！', CL_BAD, 8, True);
        end;
    end;

  if FBrushOn then
    begin
      FCloth.Canvas.Pen.Color := TColor($00707070);
      FCloth.Canvas.Pen.Style := psDot;
      FCloth.Canvas.Brush.Style := bsClear;
      FCloth.Canvas.Ellipse(FBrush.X - 18, FBrush.Y - 18, FBrush.X + 18, FBrush.Y + 18);
      FCloth.Canvas.Brush.Style := bsSolid;
      FCloth.Canvas.Pen.Style := psSolid;
    end;

  // Picture.Assign, not Picture.Bitmap.Assign: the image may already hold a
  // different bitmap instance, and assigning the graph is the documented path.
  imgCloth.Picture.Assign(FCloth);
end;

{ ---------------------------------------------------------------- score --- }

function TLayaFabricForm.KeptCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to NDEF - 1 do
    if FMarked[i] then Inc(Result);
end;

function TLayaFabricForm.MissedCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to NDEF - 1 do
    if Defs[i].IsReal and (not FMarked[i]) and ((FDirty and (1 shl i)) <> 0) then
      Inc(Result);
end;

function TLayaFabricForm.KeptScore: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to NDEF - 1 do
    if FMarked[i] and Defs[i].IsReal then Inc(Result, Defs[i].Score);
end;

function TLayaFabricForm.AreaYd2: Double;
begin
  Result := 15.0 * 1.19599;   // 10 m x 1.5 m
end;

function TLayaFabricForm.ScorePer100: Double;
begin
  Result := KeptScore / AreaYd2 * 100.0;
end;

function TLayaFabricForm.GradeText: string;
var
  s: Double;
begin
  s := ScorePer100;
  if MissedCount > 0 then Result := '复验（有漏检）'
  else if s <= 20 then Result := '一等品'
  else if s <= 40 then Result := '二等品'
  else Result := '等外';
end;

function TLayaFabricForm.LocalKey: string;
begin
  if MissedCount > 0 then Result := 'recheck'
  else if ScorePer100 <= 20 then Result := 'release'
  else Result := 'downgrade';
end;

procedure TLayaFabricForm.ResetMarks;
var
  i: Integer;
begin
  for i := 0 to NDEF - 1 do FMarked[i] := True;
  FDirty := 0;
  DrawCloth;
  UpdateKpi;
end;

procedure TLayaFabricForm.UpdateKpi;
var
  cleared: Integer;
begin
  cleared := NDEF - KeptCount;
  lblKpi1.Caption := Format('%d 处', [NDEF]);
  lblKpi2.Caption := Format('%d 处 / %d 分', [KeptCount, KeptScore]);
  lblKpi3.Caption := Format('%.1f 分', [ScorePer100]);
  lblKpi4.Caption := GradeText;
  lblScore.Caption := Format('%d 处', [cleared]);
  if MissedCount > 0 then
    lblMiss.Caption := Format('%d 处真疵被擦掉', [MissedCount])
  else
    lblMiss.Caption := '0 处';
  lblMiss.Font.Color := CL_BAD;
  lblGradeCap.Caption := '离一等线';
  if MissedCount > 0 then
    lblGrade.Caption := '先补真疵'
  else if ScorePer100 <= 20 then
    lblGrade.Caption := Format('余 %.1f 分', [20 - ScorePer100])
  else
    lblGrade.Caption := Format('超 %.1f 分', [ScorePer100 - 20]);
  if ScorePer100 > 20 then lblKpi3.Font.Color := CL_BAD
  else lblKpi3.Font.Color := CL_GOOD;
  if (ScorePer100 > 20) or (MissedCount > 0) then lblKpi4.Font.Color := CL_BAD
  else lblKpi4.Font.Color := CL_GOOD;
end;

procedure TLayaFabricForm.ShowDefect(I: Integer; const AText: string);
begin
  LogLine(Format('%s : %s（%s）',
    [AText, DefName[I], IfThen(Defs[I].IsReal, '真疵', '标准内')]));
end;

{ ---------------------------------------------------------------- mouse --- }

procedure TLayaFabricForm.ApplyBrush(X, Y: Integer);
var
  i, dx, dy: Integer;
  p: TPoint;
  didTouch: Boolean;   // 'changed' would collide with TControl.Changed
begin
  didTouch := False;
  for i := 0 to NDEF - 1 do
    begin
      p := DefectPoint(i);
      dx := p.X - X;
      dy := p.Y - Y;
      if dx * dx + dy * dy <= 20 * 20 then
        begin
          if FEraseMode then
            begin
              if FMarked[i] then
                begin
                  FMarked[i] := False;
                  if Defs[i].IsReal then FDirty := FDirty or (1 shl i);
                  ShowDefect(i, IfThen(Defs[i].IsReal, 'erase-hit', 'erase'));
                  didTouch := True;
                end;
            end
          else
            begin
              if not FMarked[i] then
                begin
                  FMarked[i] := True;
                  ShowDefect(i, 'mark');
                  didTouch := True;
                end;
            end;
        end;
    end;
  if didTouch then
    begin
      DrawCloth;
      UpdateKpi;
    end;
end;

procedure TLayaFabricForm.ClothMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  FDragging := True;
  FBrush := Point(X, Y);
  FBrushOn := True;
  ApplyBrush(X, Y);
  DrawCloth;
end;

procedure TLayaFabricForm.ClothMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
begin
  FBrush := Point(X, Y);
  FBrushOn := True;
  if FDragging then ApplyBrush(X, Y);
  DrawCloth;
end;

procedure TLayaFabricForm.ClothMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  FDragging := False;
  LogLine(Format('state      : 保留 %d 处 %d 分，评分 %.1f/百平方码，定等 %s，漏检 %d',
    [KeptCount, KeptScore, ScorePer100, GradeText, MissedCount]));
end;

procedure TLayaFabricForm.btnModeClick(Sender: TObject);
begin
  FEraseMode := not FEraseMode;
  if FEraseMode then btnMode.Caption := '切到补标'
  else btnMode.Caption := '切到擦除';
  LogLine('mode       : ' + IfThen(FEraseMode, '擦除误报', '补标漏检'));
end;

procedure TLayaFabricForm.btnResetClick(Sender: TObject);
begin
  ResetMarks;
  LogLine('reset      : 回到机器预标原样');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaFabricForm.AttachService;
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

procedure TLayaFabricForm.AttachWork;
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
  if msg = '' then msg := 'no message';
  FLayaWhy := string(msg);
end;

procedure TLayaFabricForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      LogLine('attach ok  : ' + FLayaWhy);
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
    end
  else
    begin
      LogLine('attach failed: ' + FLayaWhy);
      lblService.Caption := '服务：连接失败（' + FLayaWhy + '）';
    end;
end;

procedure TLayaFabricForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaFabricForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机按四分制：' +
        Format('%.1f 分/百平方码，%s。', [ScorePer100, GradeText]);
      Exit;
    end;

  state := Format(
    'Inspection of one ten metre fabric sample, 150 cm wide, four point system. ' +
    'Machine pre-marked %d places. After the inspector reviewed them, %d marks remain, ' +
    '%d real defects were erased by mistake and are now missed, ' +
    'and the remaining marks score %d points. Sample area 17.94 square yards, ' +
    'so the score is %.1f points per 100 square yards. First quality allows 20. ' +
    'Question: should this roll be released as first quality, downgraded to second, ' +
    'or sent back for re-inspection? Answer release, downgrade or recheck.',
    [NDEF, KeptCount, MissedCount, KeptScore, ScorePer100]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition',
    'Decide the disposition of this fabric roll under the four point system.');
  LayaChoiceOption(FQuestions.O['disposition'], 'release', 'Release as first quality');
  LayaChoiceOption(FQuestions.O['disposition'], 'downgrade', 'Downgrade to second quality');
  LayaChoiceOption(FQuestions.O['disposition'], 'recheck', 'Send back for re-inspection');

  LogLine(Format('advice     : local=%s (kept %d, missed %d, %.1f per 100 yd2)',
    [LocalKey, KeptCount, MissedCount, ScorePer100]));
  lblAdvice.Caption := '（laya 正在看这卷布的分数与漏检…）';
  TLayaBusy.Show(Self, '正在判等级…', '模型看分数、漏检与面积口径');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaFabricForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaFabricForm.AdviceDone;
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
          a := res.Answer('disposition');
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

  local := LocalKey;

  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机按四分制：' + GradeText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '一致 → 按这个处置走，单据上写清分数与漏检数。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以四分制分数为准。' + LineEnding +
      '客户认的是每百平方码的分数，不是模型的口气。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaFabricForm.SaveStatsCsv;
var
  sl: TStringList;
  i, realCnt: Integer;
  fn: string;
begin
  realCnt := 0;
  for i := 0 to NDEF - 1 do
    if Defs[i].IsReal then Inc(realCnt);
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('defects|%d', [NDEF]));
    sl.Add(Format('real_defects|%d', [realCnt]));
    sl.Add(Format('kept_marks|%d', [KeptCount]));
    sl.Add(Format('cleared_marks|%d', [NDEF - KeptCount]));
    sl.Add(Format('kept_score|%d', [KeptScore]));
    sl.Add(Format('area_yd2|%.2f', [AreaYd2]));
    sl.Add(Format('score_per_100yd2|%.1f', [ScorePer100]));
    sl.Add('grade|' + GradeText);
    sl.Add(Format('missed|%d', [MissedCount]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaFabricForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ChangeFileExt(Application.ExeName, '') + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaFabricForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ The audit pumps the message queue; it must run exactly once, or the timer
  re-enters it and the stack dies (exit code 0xC0000409). }
procedure TLayaFabricForm.TimerTick(Sender: TObject);
var
  i: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      for i := 0 to NDEF - 1 do
        if not Defs[i].IsReal then FMarked[i] := False;
      DrawCloth;
      UpdateKpi;
      Update;
      Application.ProcessMessages;
      LogLine(Format('selftest   : 擦掉误报后保留 %d 处 %d 分，%.1f/百平方码，%s',
        [KeptCount, KeptScore, ScorePer100, GradeText]));
      LayaAuditLayout(Self, FBaseName, 1100);
      SaveScreenshot;
      SaveStatsCsv;
      Close;
    end;
end;

end.

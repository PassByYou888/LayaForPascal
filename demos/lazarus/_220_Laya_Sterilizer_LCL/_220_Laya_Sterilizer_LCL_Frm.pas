unit _220_Laya_Sterilizer_LCL_Frm;
// ============================================================================
//  _220_Laya_Sterilizer_LCL - 消毒供应中心 · 一锅能装几个包（Lazarus / LCL）
//
//  Ported from S:\LayaPascal_Demo\_220_Laya_Sterilizer (VCL). Same 600 x 420 mm
//  chamber, same nine packs, same shelf-packing auto load and the same 45 %
//  fill rule.
//
//  Why this demo exists: sterilising instrument packs is a 55-minutes-per-cycle
//  job. The chamber is 600 x 420 mm, nine packs of different sizes and
//  departments arrive, and three of them are needed for this afternoon's cases.
//  The loader shuffles paper slips on a bench; when they do not fit he opens a
//  second cycle, which delays the whole batch by an hour. Here the chamber is a
//  floor plan: packs can be dragged in and out, and overlap, overrun and urgent
//  packs left on the cart are visible immediately. [Auto load] gives the
//  urgent-first, largest-area-first arrangement.
//
//  Files next to the exe:
//      _220_Laya_Sterilizer_LCL_service.json / _run.log / _stats.csv
//      _220_Laya_Sterilizer_LCL_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest   auto-load one cycle, render, capture, save, exit
// ============================================================================
{$IFDEF FPC}
  {$mode objfpc}{$H+}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes, Math, Types, StrUtils,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 470;
  POT_W = 600; POT_H = 420;      // chamber, millimetres
  SC = 0.70;                     // mm -> px
  PX = 12; PY = 44;              // chamber top-left inside the bitmap
  PW_PX = 420; PH_PX = 294;      // chamber size in px
  TRAY_X = 448; TRAY_Y = 44;
  PACK_N = 9;

  D_ORTHO = 0; D_GS = 1; D_DENT = 2; D_BURN = 3; D_ER = 4; D_EYE = 5; D_OPD = 6; D_OB = 7;

type
  TPack = record
    Name: string;
    W, H: Integer;               // millimetres
    Dept: Integer;
    Urgent: Boolean;
    X, Y: Integer;               // chamber coordinates, millimetres
    InPot: Boolean;
  end;

  TLayaSterilizerForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgPot: TImage;
    pnlRight: TPanel;
    lblCap1: TLabel;
    lblV1: TLabel;
    lblCap2: TLabel;
    lblV2: TLabel;
    lblCap3: TLabel;
    lblV3: TLabel;
    lblCap4: TLabel;
    lblV4: TLabel;
    lblCap5: TLabel;
    lblV5: TLabel;
    btnAuto: TButton;
    btnClear: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAutoClick(Sender: TObject);
    procedure btnClearClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure PotMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure PotMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure PotMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FPot: TBitmap;
    FPacks: array[0..PACK_N - 1] of TPack;
    FDragging: Boolean;
    FDragIdx: Integer;
    FDragDX, FDragDY: Integer;        // pixels
    FRejects: Integer;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest,
      FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    procedure LayoutAll;
    procedure LoadPacks;
    procedure AutoLoad;
    procedure ClearPot;
    function PotCount: Integer;
    function TrayCount: Integer;
    function UrgentInPot: Integer;
    function UrgentTotal: Integer;
    function AreaUsed: Integer;
    function UtilPct: Double;
    function FitsAt(const i, mx, my: Integer): Boolean;
    function LocalKey: string;
    function VerdictText: string;
    function DeptName(const d: Integer): string;
    function DeptColor(const d: Integer): TColor;
    procedure Render;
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
  end;

var
  LayaSterilizerForm: TLayaSterilizerForm;

implementation

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020C0);
  CL_GRID = TColor($00E2E4E8);

function TLayaSterilizerForm.DeptName(const d: Integer): string;
begin
  case d of
    D_ORTHO: Result := '骨科';
    D_GS:    Result := '普外';
    D_DENT:  Result := '口腔';
    D_BURN:  Result := '烧伤';
    D_ER:    Result := '急诊';
    D_EYE:   Result := '眼科';
    D_OPD:   Result := '门诊';
    D_OB:    Result := '妇产';
  else
    Result := '其他';
  end;
end;

function TLayaSterilizerForm.DeptColor(const d: Integer): TColor;
begin
  case d of
    D_ORTHO: Result := TColor($00C08A40);
    D_GS:    Result := TColor($0090B860);
    D_DENT:  Result := TColor($0060A0C0);
    D_BURN:  Result := TColor($006868C0);
    D_ER:    Result := TColor($00705AC0);
    D_EYE:   Result := TColor($00A0C060);
    D_OPD:   Result := TColor($00909090);
    D_OB:    Result := TColor($00C080B0);
  else
    Result := TColor($00909090);
  end;
end;

function TLayaSterilizerForm.PotCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to PACK_N - 1 do
    if FPacks[i].InPot then Inc(Result);
end;

function TLayaSterilizerForm.TrayCount: Integer;
begin
  Result := PACK_N - PotCount;
end;

function TLayaSterilizerForm.UrgentTotal: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to PACK_N - 1 do
    if FPacks[i].Urgent then Inc(Result);
end;

function TLayaSterilizerForm.UrgentInPot: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to PACK_N - 1 do
    if FPacks[i].Urgent and FPacks[i].InPot then Inc(Result);
end;

function TLayaSterilizerForm.AreaUsed: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to PACK_N - 1 do
    if FPacks[i].InPot then Inc(Result, FPacks[i].W * FPacks[i].H);
end;

function TLayaSterilizerForm.UtilPct: Double;
begin
  Result := AreaUsed / (POT_W * POT_H) * 100;
end;

function TLayaSterilizerForm.LocalKey: string;
begin
  if (UrgentInPot < UrgentTotal) or (UtilPct < 45) or (PotCount = 0) then
    Result := 'split'
  else
    Result := 'load';
end;

function TLayaSterilizerForm.VerdictText: string;
begin
  if PotCount = 0 then
    Result := '锅是空的：一包都没装'
  else if UrgentInPot < UrgentTotal then
    Result := Format('不能进锅：%d 个急用包还在台下', [UrgentTotal - UrgentInPot])
  else if UtilPct < 45 then
    Result := Format('装得太空（%.0f%%）：再塞两包，少开一锅', [UtilPct])
  else
    Result := Format('可以进锅：%d 包、装载率 %.0f%%、急用 %d/%d',
      [PotCount, UtilPct, UrgentInPot, UrgentTotal]);
end;

function TLayaSterilizerForm.FitsAt(const i, mx, my: Integer): Boolean;
var
  j: Integer;
  ax1, ay1, ax2, ay2, bx1, by1, bx2, by2: Integer;
begin
  Result := False;
  if (mx < 0) or (my < 0) then Exit;
  if (mx + FPacks[i].W > POT_W) or (my + FPacks[i].H > POT_H) then Exit;
  ax1 := mx; ay1 := my; ax2 := mx + FPacks[i].W; ay2 := my + FPacks[i].H;
  for j := 0 to PACK_N - 1 do
    if (j <> i) and FPacks[j].InPot then
      begin
        bx1 := FPacks[j].X; by1 := FPacks[j].Y;
        bx2 := bx1 + FPacks[j].W; by2 := by1 + FPacks[j].H;
        if (ax1 < bx2) and (ax2 > bx1) and (ay1 < by2) and (ay2 > by1) then Exit;
      end;
  Result := True;
end;

procedure TLayaSterilizerForm.LoadPacks;
begin
  FPacks[0].Name := '骨穿包';     FPacks[0].W := 300; FPacks[0].H := 200; FPacks[0].Dept := D_ORTHO; FPacks[0].Urgent := True;
  FPacks[1].Name := '敷料包';     FPacks[1].W := 250; FPacks[1].H := 180; FPacks[1].Dept := D_GS;    FPacks[1].Urgent := False;
  FPacks[2].Name := '口腔器械盘'; FPacks[2].W := 280; FPacks[2].H := 160; FPacks[2].Dept := D_DENT;  FPacks[2].Urgent := True;
  FPacks[3].Name := '腹腔镜包';   FPacks[3].W := 320; FPacks[3].H := 220; FPacks[3].Dept := D_GS;    FPacks[3].Urgent := False;
  FPacks[4].Name := '烧伤敷料';   FPacks[4].W := 200; FPacks[4].H := 160; FPacks[4].Dept := D_BURN;  FPacks[4].Urgent := False;
  FPacks[5].Name := '缝合包';     FPacks[5].W := 180; FPacks[5].H := 120; FPacks[5].Dept := D_ER;    FPacks[5].Urgent := True;
  FPacks[6].Name := '显微器械';   FPacks[6].W := 220; FPacks[6].H := 140; FPacks[6].Dept := D_EYE;   FPacks[6].Urgent := False;
  FPacks[7].Name := '换药包';     FPacks[7].W := 160; FPacks[7].H := 140; FPacks[7].Dept := D_OPD;   FPacks[7].Urgent := False;
  FPacks[8].Name := '洞巾包';     FPacks[8].W := 240; FPacks[8].H := 200; FPacks[8].Dept := D_OB;    FPacks[8].Urgent := False;
end;

procedure TLayaSterilizerForm.ClearPot;
var
  i: Integer;
begin
  FDragging := False;
  for i := 0 to PACK_N - 1 do
    begin
      FPacks[i].InPot := False;
      FPacks[i].X := 0;
      FPacks[i].Y := 0;
    end;
end;

procedure TLayaSterilizerForm.AutoLoad;
var
  order: array[0..PACK_N - 1] of Integer;
  i, j, tmp: Integer;
  cx, cy, rowH: Integer;
begin
  ClearPot;
  for i := 0 to PACK_N - 1 do order[i] := i;
  // Urgent first, then the largest area; insertion sort keeps it stable.
  for i := 1 to PACK_N - 1 do
    begin
      tmp := order[i];
      j := i - 1;
      while (j >= 0) and
            ((Ord(FPacks[order[j]].Urgent) < Ord(FPacks[tmp].Urgent)) or
             ((FPacks[order[j]].Urgent = FPacks[tmp].Urgent) and
              (FPacks[order[j]].W * FPacks[order[j]].H < FPacks[tmp].W * FPacks[tmp].H))) do
        begin
          order[j + 1] := order[j];
          Dec(j);
        end;
      order[j + 1] := tmp;
    end;

  // Shelf packing: fill a row left to right with a 10 mm steam gap, then wrap.
  cx := 0;
  cy := 0;
  rowH := 0;
  for i := 0 to PACK_N - 1 do
    begin
      j := order[i];
      if cx + FPacks[j].W > POT_W then
        begin
          cx := 0;
          cy := cy + rowH;
          rowH := 0;
        end;
      if cy + FPacks[j].H > POT_H then Continue;   // does not fit, stays on the cart
      FPacks[j].InPot := True;
      FPacks[j].X := cx;
      FPacks[j].Y := cy;
      cx := cx + FPacks[j].W + 10;
      if FPacks[j].H > rowH then rowH := FPacks[j].H;
    end;
end;

{ --------------------------------------------------------------- drawing --- }

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col;
  c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top);
  c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1);
  c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

procedure TLayaSterilizerForm.Render;
var
  i, k, cnt, x1, y1, x2, y2: Integer;
  bx: Integer;
begin
  if FPot = nil then Exit;
  with FPot.Canvas do
    begin
      Brush.Color := clWhite;
      Brush.Style := bsSolid;
      FillRect(Rect(0, 0, PW, PH));
      Font.Name := 'Microsoft YaHei UI';

      // Chamber.
      Brush.Color := TColor($00FBFCFD);
      FillRect(Rect(PX, PY, PX + PW_PX, PY + PH_PX));
      Pen.Color := TColor($009098A0);
      Pen.Width := 2;
      FrameRect(Rect(PX, PY, PX + PW_PX, PY + PH_PX));
      Pen.Width := 1;

      // 100 mm ticks along the top edge.
      Pen.Color := TColor($00C8CCD2);
      i := 100;
      while i < POT_W do
        begin
          MoveTo(PX + Round(i * SC), PY);
          LineTo(PX + Round(i * SC), PY + 5);
          Inc(i, 100);
        end;

      // Loaded packs.
      for i := 0 to PACK_N - 1 do
        if FPacks[i].InPot then
          begin
            x1 := PX + Round(FPacks[i].X * SC);
            y1 := PY + Round(FPacks[i].Y * SC);
            x2 := x1 + Round(FPacks[i].W * SC);
            y2 := y1 + Round(FPacks[i].H * SC);
            Brush.Color := DeptColor(FPacks[i].Dept);
            FillRect(Rect(x1, y1, x2, y2));
            FramePx(FPot.Canvas, Rect(x1, y1, x2, y2), clWhite, 2);

            Pen.Color := clWhite;
            Pen.Width := 1;
            if FPacks[i].Urgent then
              begin
                // Urgent packs carry a white corner triangle.
                Brush.Color := clWhite;
                Pen.Color := clWhite;
                MoveTo(x1 + 2, y1 + 2);
                LineTo(x1 + 16, y1 + 2);
                LineTo(x1 + 2, y1 + 16);
                LineTo(x1 + 2, y1 + 2);
              end;
            Brush.Color := DeptColor(FPacks[i].Dept);
            Font.Size := 8;
            Font.Color := clWhite;
            TextOut(x1 + 5, y1 + 5, FPacks[i].Name);
            Font.Size := 7;
            TextOut(x1 + 5, y1 + 20, Format('%d×%d', [FPacks[i].W, FPacks[i].H]));
            if FPacks[i].Urgent then
              TextOut(x2 - 16, y2 - 15, '急');
          end;

      // Cart area on the right.
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(TRAY_X, PY - 16, '台下待装（拖进锅）');
      Pen.Color := TColor($00D0D4D8);
      FrameRect(Rect(TRAY_X, PY, PW - 8, PH - 34));

      bx := TRAY_X + 6;
      y1 := PY + 8;
      cnt := 0;
      for k := 0 to PACK_N - 1 do
        if not FPacks[k].InPot then
          begin
            if (cnt > 0) and (cnt mod 2 = 0) then
              begin
                bx := TRAY_X + 6;
                y1 := y1 + 52;
              end;
            Brush.Color := DeptColor(FPacks[k].Dept);
            FillRect(Rect(bx, y1, bx + 84, y1 + 44));
            Font.Size := 8;
            Font.Color := clWhite;
            TextOut(bx + 3, y1 + 3, FPacks[k].Name);
            Font.Size := 7;
            TextOut(bx + 3, y1 + 18, Format('%d×%d', [FPacks[k].W, FPacks[k].H]));
            TextOut(bx + 3, y1 + 30, DeptName(FPacks[k].Dept));
            if FPacks[k].Urgent then
              TextOut(bx + 68, y1 + 3, '急');
            bx := bx + 90;
            Inc(cnt);
          end;

      // Fill bar right below the chamber.
      y2 := PY + PH_PX + 14;
      Brush.Color := clWhite;
      Font.Size := 9;
      Font.Color := CL_INK;
      TextOut(PX, y2 - 4, Format('装载率 %.0f%%（锅 0.252 m²，已放 %.2f m²）· 锅内 %d 包 / 台下 %d 包',
        [UtilPct, AreaUsed / 1000000, PotCount, TrayCount]));
      Brush.Color := TColor($00E8EAEE);
      FillRect(Rect(PX, y2 + 16, PX + PW_PX, y2 + 30));
      Brush.Color := CL_GOOD;
      FillRect(Rect(PX, y2 + 16, PX + Round(PW_PX * UtilPct / 100), y2 + 30));
      Brush.Color := clWhite;
    end;
  if imgPot <> nil then imgPot.Picture.Assign(FPot);
end;

procedure TLayaSterilizerForm.UpdateKpi;
begin
  lblV1.Caption := Format('%d / %d 包', [PotCount, PACK_N]);
  lblV2.Caption := Format('%.0f %%', [UtilPct]);
  lblV3.Caption := Format('%d / %d 个', [UrgentInPot, UrgentTotal]);
  lblV4.Caption := Format('%d 包', [TrayCount]);
  lblV5.Caption := VerdictText;
  if LocalKey = 'load' then lblV5.Font.Color := CL_GOOD else lblV5.Font.Color := CL_BAD;
end;

{ ------------------------------------------------------------------ drag --- }

procedure TLayaSterilizerForm.PotMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, px, py, cnt, trayX, trayY: Integer;
begin
  if Button <> mbLeft then Exit;
  // Loaded packs first.
  for i := PACK_N - 1 downto 0 do
    if FPacks[i].InPot then
      begin
        px := PX + Round(FPacks[i].X * SC);
        py := PY + Round(FPacks[i].Y * SC);
        if (X >= px) and (X <= px + Round(FPacks[i].W * SC)) and
           (Y >= py) and (Y <= py + Round(FPacks[i].H * SC)) then
          begin
            FDragIdx := i;
            FDragDX := X - px;
            FDragDY := Y - py;
            FDragging := True;
            Exit;
          end;
      end;
  // Then the cart, using the same grid order as Render.
  cnt := 0;
  trayX := TRAY_X + 6;
  trayY := PY + 8;
  for i := 0 to PACK_N - 1 do
    if not FPacks[i].InPot then
      begin
        if (cnt > 0) and (cnt mod 2 = 0) then
          begin
            trayX := TRAY_X + 6;
            trayY := trayY + 52;
          end;
        if (X >= trayX) and (X <= trayX + 84) and (Y >= trayY) and (Y <= trayY + 44) then
          begin
            FDragIdx := i;
            FDragDX := X - trayX;
            FDragDY := Y - trayY;
            FDragging := True;
            Exit;
          end;
        trayX := trayX + 90;
        Inc(cnt);
      end;
end;

procedure TLayaSterilizerForm.PotMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  i, mx, my: Integer;
begin
  if not FDragging then Exit;
  i := FDragIdx;
  if i < 0 then Exit;
  mx := X - FDragDX - PX;
  my := Y - FDragDY - PY;
  if mx < 0 then mx := 0;
  if my < 0 then my := 0;
  mx := Round(mx / SC / 5) * 5;
  my := Round(my / SC / 5) * 5;
  if not FitsAt(i, mx, my) then
    begin
      if mx + FPacks[i].W > POT_W then mx := POT_W - FPacks[i].W;
      if my + FPacks[i].H > POT_H then my := POT_H - FPacks[i].H;
    end;
  FPacks[i].InPot := True;
  FPacks[i].X := Max(0, mx);
  FPacks[i].Y := Max(0, my);
  Render;
end;

procedure TLayaSterilizerForm.PotMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, mx, my: Integer;
  inside: Boolean;
begin
  if not FDragging then Exit;
  FDragging := False;
  i := FDragIdx;
  if i < 0 then Exit;
  inside := (X >= PX) and (X <= PX + PW_PX) and (Y >= PY) and (Y <= PY + PH_PX);
  mx := FPacks[i].X;
  my := FPacks[i].Y;
  if inside and FitsAt(i, mx, my) then
    begin
      LogLine(Format('drop       : %s %d×%d 放进锅内 (%d,%d) mm，装载率 %.0f%%',
        [FPacks[i].Name, FPacks[i].W, FPacks[i].H, mx, my, UtilPct]));
      lblAdvice.Caption := Format('放好了：%s，装载率 %.0f%%。', [FPacks[i].Name, UtilPct]);
    end
  else
    begin
      Inc(FRejects);
      FPacks[i].InPot := False;
      if inside then
        LogLine(Format('drop deny  : %s 放不进 (%d,%d) —— 超锅沿或与别的包重叠', [FPacks[i].Name, mx, my]))
      else
        LogLine(Format('drop back  : %s 拖回台下', [FPacks[i].Name]));
      lblAdvice.Caption := '放不下：超锅沿或压到别的包了，包已回到台下。';
    end;
  Render;
  UpdateKpi;
end;

{ --------------------------------------------------------------- buttons --- }

procedure TLayaSterilizerForm.btnAutoClick(Sender: TObject);
begin
  AutoLoad;
  Render;
  UpdateKpi;
  LogLine(Format('auto load  : 急用优先 + 大面积先放 → 锅内 %d 包、装载率 %.0f%%、急用 %d/%d',
    [PotCount, UtilPct, UrgentInPot, UrgentTotal]));
end;

procedure TLayaSterilizerForm.btnClearClick(Sender: TObject);
begin
  ClearPot;
  Render;
  UpdateKpi;
  LogLine('clear      : 锅清空，所有包回到台下');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaSterilizerForm.AttachService;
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

procedure TLayaSterilizerForm.AttachWork;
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

procedure TLayaSterilizerForm.AttachDone;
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

procedure TLayaSterilizerForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaSterilizerForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机定论：' + VerdictText;
      Exit;
    end;
  state := Format(
    'Sterile processing load for one autoclave cycle. Chamber 600 by 420 millimetres. ' +
    '%d of %d instrument packs loaded, area fill %.0f percent, %d of %d urgent packs in the chamber, ' +
    '%d packs left on the cart. Urgent packs are needed for afternoon cases. ' +
    'Question: load or split?',
    [PotCount, PACK_N, UtilPct, UrgentInPot, UrgentTotal, TrayCount]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition', 'Decide whether to start this autoclave cycle.');
  LayaChoiceOption(FQuestions.O['disposition'], 'load', 'Run this load now');
  LayaChoiceOption(FQuestions.O['disposition'], 'split', 'Reload or split into two cycles');

  LogLine(Format('advice     : local=%s（%d 包 / %.0f%% / 急用 %d/%d）',
    [LocalKey, PotCount, UtilPct, UrgentInPot, UrgentTotal]));
  lblAdvice.Caption := '（laya 正在看这一锅…）';
  TLayaBusy.Show(Self, '正在判能不能进锅…', '模型看装载与急用包');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaSterilizerForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaSterilizerForm.AdviceDone;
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
      lblAdvice.Caption := '模型没给出结论。本机定论：' + VerdictText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以锅里的装载率和急用包为准。' + LineEnding +
      '灭菌记录上写的是锅次和包名，模型只看数字。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaSterilizerForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('packs_in_pot|%d', [PotCount]));
    sl.Add(Format('packs_on_cart|%d', [TrayCount]));
    sl.Add(Format('util_pct|%.1f', [UtilPct]));
    sl.Add(Format('area_used_mm2|%d', [AreaUsed]));
    sl.Add(Format('urgent_in_pot|%d', [UrgentInPot]));
    sl.Add(Format('urgent_total|%d', [UrgentTotal]));
    sl.Add(Format('rejects|%d', [FRejects]));
    for i := 0 to PACK_N - 1 do
      sl.Add(Format('pack|%s|%d|%d|%d|%d|%s',
        [FPacks[i].Name, FPacks[i].W, FPacks[i].H, FPacks[i].X, FPacks[i].Y,
         BoolToStr(FPacks[i].InPot, True)]));
    sl.Add('verdict|' + VerdictText);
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

procedure TLayaSterilizerForm.SaveScreenshot;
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

procedure TLayaSterilizerForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaSterilizerForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      btnAutoClick(nil);
      Render;
      UpdateKpi;
      LogLine(Format('selftest   : 一锅 %d 包、装载率 %.0f%%、急用 %d/%d、台下还剩 %d 包',
        [PotCount, UtilPct, UrgentInPot, UrgentTotal, TrayCount]));
      Update;
      Application.ProcessMessages;
      LayaAuditLayout(Self, FBaseName, 1040);
      SaveScreenshot;
      FCaptured := True;
      SaveStatsCsv;
      Close;
    end;
end;

{ ------------------------------------------------------------------- form --- }

procedure TLayaSterilizerForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FCaptured := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FDragging := False;
  FDragIdx := -1;
  FRejects := 0;

  FPot := TBitmap.Create;
  FPot.SetSize(PW, PH);

  LayoutAll;
  LoadPacks;
  Render;
  UpdateKpi;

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

  LogLine('pot        : 600×420 mm、九个器械包、三个急用（骨穿/口腔盘/缝合）');
  LogLine(Format('start      : 锅空，台下 %d 包', [TrayCount]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaSterilizerForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaSterilizerForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FPot);
  FreeAndNil(FLog);
end;

procedure TLayaSterilizerForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaSterilizerForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.

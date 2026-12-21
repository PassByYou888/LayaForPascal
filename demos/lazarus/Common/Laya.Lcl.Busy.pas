unit Laya.Lcl.Busy;
// ============================================================================
//  Laya.Lcl.Busy - the "正在计算" cover for the Lazarus/LCL demo.
//
//  The VCL and FMX covers live in their own bridges because they build the
//  panel out of that framework's widgets. LCL looks like VCL but is a different
//  widget set, so it gets its own small unit instead of an {$IFDEF} thicket in
//  either bridge.
//
//  Same contract: Show paints an opaque panel over the form's client area and
//  sets the hourglass; Hide removes it. The demo's own busy flags stop a second
//  click from starting a second job.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes, Graphics, Controls, Forms, StdCtrls, ExtCtrls;

type
  TLayaBusy = class
  public
    class procedure Show(AForm: TCustomForm; const HeadLine: string;
      const DetailLine: string = '');
    class procedure Hide(AForm: TCustomForm);
    class function Showing(AForm: TCustomForm): Boolean;
  end;

implementation

const
  C_BUSY_PANEL = 'LayaBusyPanel';

class function TLayaBusy.Showing(AForm: TCustomForm): Boolean;
begin
  Result := (AForm <> nil) and (AForm.FindComponent(C_BUSY_PANEL) <> nil);
end;

class procedure TLayaBusy.Show(AForm: TCustomForm; const HeadLine: string;
  const DetailLine: string);
var
  panel: TPanel;
  head, detail: TLabel;
begin
  if (AForm = nil) or Showing(AForm) then
    Exit;

  panel := TPanel.Create(AForm);
  panel.Name := C_BUSY_PANEL;
  panel.Caption := '';
  panel.BevelOuter := bvNone;
  panel.ParentBackground := False;
  panel.Color := $00F7F7F7;
  panel.Parent := AForm;
  panel.Align := alClient;

  detail := TLabel.Create(panel);
  detail.Parent := panel;
  detail.Align := alBottom;
  detail.Height := 34;
  detail.Layout := tlCenter;
  detail.Alignment := taCenter;
  detail.Font.Size := 10;
  detail.Font.Color := clGrayText;
  if DetailLine <> '' then
    detail.Caption := DetailLine
  else
    detail.Caption := '界面已暂时锁定，计算完成后自动恢复';

  head := TLabel.Create(panel);
  head.Parent := panel;
  head.Align := alClient;
  head.Layout := tlCenter;
  head.Alignment := taCenter;
  head.Font.Size := 18;
  head.Font.Style := [fsBold];
  head.Caption := HeadLine;

  panel.BringToFront;
  AForm.Cursor := crHourGlass;
  try
    AForm.ActiveControl := nil;
  except
  end;
  AForm.Update;
end;

class procedure TLayaBusy.Hide(AForm: TCustomForm);
var
  c: TComponent;
begin
  if AForm = nil then
    Exit;
  c := AForm.FindComponent(C_BUSY_PANEL);
  if c <> nil then
    FreeAndNil(c);
  AForm.Cursor := crDefault;
end;

end.

program _229_Laya_GridFault;
// ============================================================================
//  _229_Laya_GridFault - 10 kV 配电网单相接地：三源证据融合定位故障区段
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_GridFault_Frm in 'Laya_GridFault_Frm.pas' {LayaGridForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaGridForm, LayaGridForm);
  Application.Run;
end.

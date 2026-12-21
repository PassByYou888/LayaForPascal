program _234_Laya_ElevGroup;
// ============================================================================
//  _234_Laya_ElevGroup - 写字楼电梯群控：早高峰派梯仿真
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_ElevGroup_Frm in 'Laya_ElevGroup_Frm.pas' {TLayaElevForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaElevForm, LayaElevForm);
  Application.Run;
end.

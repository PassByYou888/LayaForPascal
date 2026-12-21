program _242_Laya_ShiftHandover;
// ============================================================================
//  _242_Laya_ShiftHandover - 交接 · 班次中控
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_ShiftHandover_Frm in 'Laya_ShiftHandover_Frm.pas' {TLayaShiftForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaShiftForm, LayaShiftForm);
  Application.Run;
end.

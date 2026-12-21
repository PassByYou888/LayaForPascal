program _249_Laya_Roster;
// ============================================================================
//  _249_Laya_Roster - 排班 · 这周谁上夜班
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Roster_Frm in 'Laya_Roster_Frm.pas' {TLayaRosterForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaRosterForm, LayaRosterForm);
  Application.Run;
end.

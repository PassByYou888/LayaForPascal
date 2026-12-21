program _237_Laya_CellPack;
// ============================================================================
//  _237_Laya_CellPack - 电芯分档配组：组内极差 vs 成组率
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_CellPack_Frm in 'Laya_CellPack_Frm.pas' {TLayaCellForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaCellForm, LayaCellForm);
  Application.Run;
end.

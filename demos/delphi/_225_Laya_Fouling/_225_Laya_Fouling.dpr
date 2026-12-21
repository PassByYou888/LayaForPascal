program _225_Laya_Fouling;
// ============================================================================
//  _225_Laya_Fouling - Heat exchanger fouling: Rf from four thermometers,
//  asymptotic fit, forecast of the cleaning day. Drag the "today" cursor.
//
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Fouling_Frm in 'Laya_Fouling_Frm.pas' {LayaFoulingForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaFoulingForm, LayaFoulingForm);
  Application.Run;
end.

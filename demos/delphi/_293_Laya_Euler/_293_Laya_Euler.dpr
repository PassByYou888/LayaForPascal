program _293_Laya_Euler;
// ============================================================================
//  _293_Laya_Euler - 三台检测机都报警的，才是真缺陷
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Euler in 'Euler.pas' {TLayaEulerForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaEulerForm, LayaEulerForm);
  Application.Run;
end.

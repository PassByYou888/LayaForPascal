program _292_Laya_Violin;
// ============================================================================
//  _292_Laya_Violin - 三个供应商的同一规格件，均值合格不等于能用
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Violin in 'Violin.pas' {TLayaViolinForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaViolinForm, LayaViolinForm);
  Application.Run;
end.

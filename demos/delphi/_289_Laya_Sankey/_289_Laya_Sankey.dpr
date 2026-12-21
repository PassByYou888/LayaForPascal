program _289_Laya_Sankey;
// ============================================================================
//  _289_Laya_Sankey - _289_Laya_Sankey
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Sankey in 'Sankey.pas' {TLayaSankeyForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaSankeyForm, LayaSankeyForm);
  Application.Run;
end.

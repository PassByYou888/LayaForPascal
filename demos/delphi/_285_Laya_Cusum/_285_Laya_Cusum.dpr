program _285_Laya_Cusum;
// ============================================================================
//  _285_Laya_Cusum - 镀槽浓度慢慢漂，控制图看不见，CUSUM 早 11 小时报警
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Cusum in 'Cusum.pas' {TLayaCusumForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaCusumForm, LayaCusumForm);
  Application.Run;
end.

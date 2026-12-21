program _286_Laya_Beeswarm;
// ============================================================================
//  _286_Laya_Beeswarm - 客服平均响应 4.2 分钟，其实 8% 的工单等半小时
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Beeswarm in 'Beeswarm.pas' {TLayaBeeswarmForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaBeeswarmForm, LayaBeeswarmForm);
  Application.Run;
end.

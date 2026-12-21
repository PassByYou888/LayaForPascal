program _251_Laya_Lift;
// ============================================================================
//  _251_Laya_Lift - 加装电梯 · 六层十二户怎么摊
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Lift_Frm in 'Laya_Lift_Frm.pas' {TLayaLiftForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaLiftForm, LayaLiftForm);
  Application.Run;
end.

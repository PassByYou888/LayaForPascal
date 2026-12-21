program _260_Laya_Hiring;
// ============================================================================
//  _260_Laya_Hiring - 招一个人，到底花多少钱
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Hiring_Frm in 'Laya_Hiring_Frm.pas' {TLayaHiringForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaHiringForm, LayaHiringForm);
  Application.Run;
end.

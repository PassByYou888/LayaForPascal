program _264_Laya_Aging;
// ============================================================================
//  _264_Laya_Aging - 小厂的应收账款，越拖越收不回来
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Aging_Frm in 'Laya_Aging_Frm.pas' {TLayaAgingForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaAgingForm, LayaAgingForm);
  Application.Run;
end.

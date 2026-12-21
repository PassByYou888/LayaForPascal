program _239_Laya_ColdChain;
// ============================================================================
//  _239_Laya_ColdChain - 冷链 MKT 断链判定：放行、待检还是拒收
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_ColdChain_Frm in 'Laya_ColdChain_Frm.pas' {TLayaColdForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaColdForm, LayaColdForm);
  Application.Run;
end.

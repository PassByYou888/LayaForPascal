program _266_Laya_Return;
// ============================================================================
//  _266_Laya_Return - 每卖 100 件退 28 件，退在哪一层
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Return_Frm in 'Laya_Return_Frm.pas' {TLayaReturnForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaReturnForm, LayaReturnForm);
  Application.Run;
end.

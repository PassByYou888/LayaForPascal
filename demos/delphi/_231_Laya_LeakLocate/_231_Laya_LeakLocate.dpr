program _231_Laya_LeakLocate;
// ============================================================================
//  _231_Laya_LeakLocate - 供水管网漏点定位：拖波形对齐 + 互相关定时滞
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_LeakLocate_Frm in 'Laya_LeakLocate_Frm.pas' {LayaLeakForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaLeakForm, LayaLeakForm);
  Application.Run;
end.

program _281_Laya_Capability;
// ============================================================================
//  _281_Laya_Capability - 每瓶都没少装，一年却白送 46 万毫升（VCL）
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Capability in 'Capability.pas' {TLayaCapabilityForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaCapabilityForm, LayaCapabilityForm);
  Application.Run;
end.

program _262_Laya_ColdStore;
// ============================================================================
//  _262_Laya_ColdStore - 冷库 96 个托盘位，拣货员一天走 12 公里
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_ColdStore_Frm in 'Laya_ColdStore_Frm.pas' {TLayaColdStoreForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaColdStoreForm, LayaColdStoreForm);
  Application.Run;
end.

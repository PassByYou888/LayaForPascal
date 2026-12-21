program _255_Laya_Parcel;
// ============================================================================
//  _255_Laya_Parcel - 快递驿站爆仓 · 260 个格口怎么装 480 件
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Parcel_Frm in 'Laya_Parcel_Frm.pas' {TLayaParcelForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaParcelForm, LayaParcelForm);
  Application.Run;
end.

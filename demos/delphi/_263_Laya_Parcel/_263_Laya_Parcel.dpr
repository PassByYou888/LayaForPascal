program _263_Laya_Parcel;
// ============================================================================
//  _263_Laya_Parcel - 快递驿站 618 爆仓，货堆到门口
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Parcel2_Frm in 'Laya_Parcel2_Frm.pas' {TLayaParcel2Form};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaParcel2Form, LayaParcel2Form);
  Application.Run;
end.

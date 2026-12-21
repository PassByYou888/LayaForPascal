program _258_Laya_Shelf;
// ============================================================================
//  _258_Laya_Shelf - 120 平米超市，货架面积该给谁
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Shelf_Frm in 'Laya_Shelf_Frm.pas' {TLayaShelfForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaShelfForm, LayaShelfForm);
  Application.Run;
end.

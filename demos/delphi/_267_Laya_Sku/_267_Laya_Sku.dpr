program _267_Laya_Sku;
// ============================================================================
//  _267_Laya_Sku - 300 个 SKU，一半在占货架不赚钱
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Sku_Frm in 'Laya_Sku_Frm.pas' {TLayaSkuForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaSkuForm, LayaSkuForm);
  Application.Run;
end.

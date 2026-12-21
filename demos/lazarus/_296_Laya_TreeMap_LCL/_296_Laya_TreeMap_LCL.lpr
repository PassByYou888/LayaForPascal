program _296_Laya_TreeMap_LCL;

{$mode objfpc}{$H+}

// Sixty sku, five groups, forty eight million in stock. Area is value, colour is
// days of stock, the thick red border is dead stock with no demand left. Only the
// three dimensions together separate the small obsolete fixture ranking fortieth
// from the expensive strategic buffer that keeps the line running.

uses
  Interfaces, Forms,
  _296_Laya_TreeMap_LCL_Frm;

begin
  Application.Title := 'Laya TreeMap (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaTreeMapForm, LayaTreeMapForm);
  Application.Run;
end.

program _206_Laya_SupplierRisk_LCL;
// ============================================================================
//  Supplier risk matrix - Lazarus/LCL port of _206_Laya_SupplierRisk.
//  Spend on one axis, supplier risk on the other; four rooms appear by
//  themselves. Click a bubble, read the card, let laya draft the action while
//  the single-source rule keeps the last word.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _206_Laya_SupplierRisk_LCL_Frm;

begin
  Application.Title := '供应商风险矩阵（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaSupForm, LayaSupForm);
  Application.Run;
end.
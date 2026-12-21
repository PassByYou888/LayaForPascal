program _264_Laya_Aging_LCL;

{$mode objfpc}{$H+}

// A 12 month river chart of three ageing buckets, so the rotting over-90 layer is
// visible under the flat "total receivable" headline.

uses
  Interfaces, Forms,
  _264_Laya_Aging_LCL_Frm;

begin
  Application.Title := 'Laya Aging (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaAgingForm, LayaAgingForm);
  Application.Run;
end.

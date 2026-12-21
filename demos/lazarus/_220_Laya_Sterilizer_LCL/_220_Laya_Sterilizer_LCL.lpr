program _220_Laya_Sterilizer_LCL;
// ============================================================================
//  Sterile supply - Lazarus/LCL port of _220_Laya_Sterilizer. A 600 x 420 mm
//  autoclave chamber drawn to scale; nine instrument packs can be dragged in
//  from the cart, and the shelf-packing auto loader runs urgent-first.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _220_Laya_Sterilizer_LCL_Frm;

begin
  Application.Title := 'Sterile supply - how many packs fit in one cycle (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaSterilizerForm, LayaSterilizerForm);
  Application.Run;
end.

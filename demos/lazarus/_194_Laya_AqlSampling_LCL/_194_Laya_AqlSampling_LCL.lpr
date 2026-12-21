program _194_Laya_AqlSampling_LCL;
// ============================================================================
//  Incoming inspection sampling plan - Lazarus/LCL port of
//  _194_Laya_AqlSampling (VCL).
//  OC curve family over Ac, AQL / LTPD risks, AOQL, a candidate plan table and
//  the smallest plan that honours both risks; parameters recompute on a 300 ms
//  debounce. laya only pulls the defect count out of the inspector's note.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _194_Laya_AqlSampling_LCL_Frm;

begin
  Application.Title := '抽样验收 · OC 曲线与 AQL/LTPD 风险';
  Application.Initialize;
  Application.CreateForm(TLayaAqlForm, LayaAqlForm);
  Application.Run;
end.

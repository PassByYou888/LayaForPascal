program _216_Laya_GrainSize_LCL;
// ============================================================================
//  Metallographic grain size - Lazarus/LCL port of _216_Laya_GrainSize. The
//  Voronoi grain field is generated with the Delphi LCG, so the boundary count
//  and the GB/T 6394 grade match the VCL original line for line.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _216_Laya_GrainSize_LCL_Frm;

begin
  Application.Title := '金相晶粒度 · 这块料是几级（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaGrainForm, LayaGrainForm);
  Application.Run;
end.

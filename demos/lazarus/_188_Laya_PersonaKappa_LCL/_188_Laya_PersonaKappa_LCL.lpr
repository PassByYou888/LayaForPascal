program _188_Laya_PersonaKappa_LCL;
// ============================================================================
//  Prompt personas as raters - Lazarus/LCL port of the VCL demo _188.
//  Three instruction sets, one ticket list, one three option question; Fleiss'
//  kappa says whether the answers follow the text or the wording of the prompt.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _188_Laya_PersonaKappa_LCL_Frm;

begin
  Application.Title := '多视角一致性 · 换提示换不换答案';
  Application.Initialize;
  Application.CreateForm(TLayaKappaForm, LayaKappaForm);
  Application.Run;
end.

program _200_Laya_MethodAgree_LCL;
// ============================================================================
//  Method agreement desk - Lazarus/LCL port of _200_Laya_MethodAgree.
//  Forty split samples, two views (Bland-Altman and graded migration), one
//  acceptance rule; laya drafts the conclusion, the local rule decides.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _200_Laya_MethodAgree_LCL_Frm;

begin
  Application.Title := '方法学一致性评审台（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaAgreeForm, LayaAgreeForm);
  Application.Run;
end.

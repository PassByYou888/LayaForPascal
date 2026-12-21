program _177_Laya_Moderation_LCL;
// ============================================================================
//  Lazarus / LCL front end for laya post moderation.
//
//  Ported from S:\LayaPascal_Demo\_177_Laya_Moderation_FMX (FireMonkey). The
//  form and every widget come from the .lfm - no control is created in code.
//  See the unit header for what the demo does and which files it owns.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _177_Laya_Moderation_LCL_Frm;

begin
  Application.Title := '内容审核台 · laya 决策引擎';
  Application.Initialize;
  Application.CreateForm(TLayaModerationForm, LayaModerationForm);
  Application.Run;
end.

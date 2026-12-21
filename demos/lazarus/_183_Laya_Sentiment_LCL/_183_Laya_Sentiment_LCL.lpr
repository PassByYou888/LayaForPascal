program _183_Laya_Sentiment_LCL;
// ============================================================================
//  Lazarus / LCL front end for the sentiment and escalation desk.
//
//  The form and every widget come from _183_Laya_Sentiment_LCL_Frm.lfm - no
//  control is created in code. See the unit header for what the demo does and
//  which runtime files it owns.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _183_Laya_Sentiment_LCL_Frm;

begin
  Application.Title := '情感与升级判定 · laya 决策引擎';
  Application.Initialize;
  Application.CreateForm(TLayaSentimentForm, LayaSentimentForm);
  Application.Run;
end.

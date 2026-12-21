program _185_Laya_Confusion_LCL;
// ============================================================================
//  Lazarus / LCL front end for the confusion matrix study.
//
//  The form and every widget come from _185_Laya_Confusion_LCL_Frm.lfm - no
//  control is created in code. See the unit header for the metrics and for the
//  runtime files the demo owns.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _185_Laya_Confusion_LCL_Frm;

begin
  Application.Title := '混淆矩阵 · laya 分类错误的分布';
  Application.Initialize;
  Application.CreateForm(TLayaConfusionForm, LayaConfusionForm);
  Application.Run;
end.

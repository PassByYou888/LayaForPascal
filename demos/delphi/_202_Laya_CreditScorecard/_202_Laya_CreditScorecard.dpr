program _202_Laya_CreditScorecard;
// ============================================================================
//  _202_Laya_CreditScorecard - 信贷审批台 · 评分卡阈值与坏账的取舍（VCL）
//
//  一种新的交互：不点"运行"，拖一根阈值滑杆，分布图、ROC、收益曲线和四个
//  指标同时变。阈值是信贷最贵的一个数字，这个窗口把它变成可以手感的东西。
//
//  Files next to the exe:
//      _202_Laya_CreditScorecard_service.json
//      _202_Laya_CreditScorecard_data.csv   app|income_k|dti|delinq|score|default
//      _202_Laya_CreditScorecard_run.log
//      _202_Laya_CreditScorecard_stats.csv
//      _202_Laya_CreditScorecard_screen.png
//
//  Command line: -selftest  recompute, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_CreditScore_Frm in 'Laya_CreditScore_Frm.pas' {LayaCreditForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaCreditForm, LayaCreditForm);
  Application.Run;
end.

program _300_Laya_Survival_LCL;

{$mode objfpc}{$H+}

// Sixty four failures, forty three survivors, thirteen units sold with their
// machines. Averaging the failures reports fifteen point four months and silently
// deletes the pumps that lasted longest; calling the survivors failures reports
// twenty three point four. Kaplan Meier keeps every unit in the risk set and puts
// the median at thirty two months, with eleven point seven percent dead by month
// six, which is an assembly defect and not wear.

uses
  Interfaces, Forms,
  _300_Laya_Survival_LCL_Frm;

begin
  Application.Title := 'Laya Survival (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaSurvivalForm, LayaSurvivalForm);
  Application.Run;
end.

program _205_Laya_ClinicQueue;
// ============================================================================
//  _205_Laya_ClinicQueue - 门诊候诊沙盘 · 四个医生还是五个
//
//  一种新的交互：不改数据，改编制。同一个门诊日放进 4/5/6 个诊室重排，
//  甘特图和等待分布立刻换一个样子。模型读三个编制的成绩给候选，本机按
//  85% 半小时的服务目标定论。
//
//  Files next to the exe:
//      _205_Laya_ClinicQueue_service.json
//      _205_Laya_ClinicQueue_data.csv   patient|arrival_min|acuity|service_min
//      _205_Laya_ClinicQueue_run.log
//      _205_Laya_ClinicQueue_stats.csv
//      _205_Laya_ClinicQueue_screen.png
//
//  Command line: -selftest  simulate, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_ClinicQueue_Frm in 'Laya_ClinicQueue_Frm.pas' {LayaClinicForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaClinicForm, LayaClinicForm);
  Application.Run;
end.

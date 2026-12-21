program _201_Laya_StatConsole;
// ============================================================================
//  _201_Laya_StatConsole - 统计台 · 命令行 + 自然语言指令（VCL）
//
//  交互范式（第 4 种，区别于 198 逐条拍板 / 199 定时推流 / 200 双模式比对）：
//  整个界面是一个命令行。你敲 `reg 温度 收率`，按回车就出回归和散点；
//  敲一句人话“温度和收率到底有没有关系”，laya 先把它解析成命令，再执行。
//
//  Files next to the exe:
//      _201_Laya_StatConsole_service.json
//      _201_Laya_StatConsole_data.csv     batch|temp_c|yield_pct|impurity_ppm
//      _201_Laya_StatConsole_run.log
//      _201_Laya_StatConsole_stats.csv
//      _201_Laya_StatConsole_screen.png
//
//  Command line: -selftest  attach, run two commands, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_StatConsole_Frm in 'Laya_StatConsole_Frm.pas' {LayaStatForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaStatForm, LayaStatForm);
  Application.Run;
end.

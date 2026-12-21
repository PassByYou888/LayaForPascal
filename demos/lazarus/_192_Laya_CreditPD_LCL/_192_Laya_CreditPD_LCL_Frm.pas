unit _192_Laya_CreditPD_LCL_Frm;
// ============================================================================
//  _192_Laya_CreditPD_LCL - a retail scorecard under quarterly monitoring, the
//  way a model risk team reports it: discrimination, calibration, stability, and
//  what the cut-off does to money.
//  Lazarus / LCL port of S:\LayaPascal_Demo\_192_Laya_CreditPD (VCL).
//
//  Five hundred accounts with the model PD, the bureau score, days past due, the
//  realised default flag and the account manager's free-text remark. The window
//  computes AUC, KS and Gini on the score, a PSI between the first and the second
//  half of the book (development vs monitoring), a Hosmer-Lemeshow test on the
//  PD, and a decile calibration table.
//
//  laya's job is the part no scorecard can do: read the remark and decide whether
//  it describes genuine hardship ("factory closed, phones dead for two weeks")
//  rather than a routine note. That call feeds an overlay experiment - lift the
//  PD of the flagged accounts and see how much more of the bad book the cut-off
//  catches. The overlay is reported, never applied silently.
//
//  Files, all next to the exe:
//      <exe>_service.json / <exe>_data.csv / <exe>_run.log / <exe>_stats.csv
//      <exe>_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest  attach, analyse, audit, screenshot, close
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Math, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls, StrUtils,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Stat, Laya.Chart,
  Laya.Lcl.Busy, Laya.Lcl.Bridge;

type
  { One account. Score is the bureau score (500-850, higher = safer); Default_
    and Hardship are the human codings used for comparison. }
  TCreditRow = record
    Account: Integer;
    PD: Double;
    Score: Double;
    DPD: Integer;
    Default_: Integer;
    Hardship: Integer;
    Note: string;
  end;

  { One PD decile: predicted mean against the realised default rate. }
  TDecile = record
    PredMean: Double;
    ObsRate: Double;
    N: Integer;
    Bad: Integer;
    ScoreLo, ScoreHi: Double;
  end;

  TLayaCreditForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    lblTableCaption: TLabel;
    mmoTable: TMemo;
    lblLogCaption: TLabel;
    mmoLog: TMemo;
    pnlLeft: TPanel;
    lblDataCaption: TLabel;
    mmoData: TMemo;
    lblService: TLabel;
    btnConnect: TButton;
    btnRun: TButton;
    pnlRight: TPanel;
    lblMainCaption: TLabel;
    imgMain: TImage;
    lblMainNote: TLabel;
    lblSecondCaption: TLabel;
    imgSecond: TImage;
    lblSecondNote: TLabel;
    sbMain: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
  private
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FBaseName: string;
    FTimer: TTimer;
    FSelfTest: Boolean;
    FServiceReady: Boolean;
    FAttachTried: Boolean;
    FShotTick: Integer;
    FStartTick: QWord;
    FRunDoneTick: QWord;
    FRunner: TLayaRunner;
    FRows: array of TCreditRow;
    FRendered: Boolean;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: QWord;
    FBatch: TLayaBatchResult;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBuilt: Boolean;
    FAUC, FKS, FGini, FAUCPD: Double;
    FPSI: Double;
    FHLChi2, FHLP: Double;
    FDeciles: array of TDecile;
    FRocX, FRocY: TDoubleArray;
    FBadTotal: Integer;
    FRecallBase, FRecallOverlay: Double;
    FCutoff: Double;
    FBestCut, FBestProfit, FBestApprove, FBestBadRate: Double;
    FLayaFlag: array of Integer;
    FLayaAsked, FLayaAgree, FLayaTP, FLayaFP, FLayaFN: Integer;
    FRemarkIndex: array of Integer;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadRows;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure RunStats;
    procedure RunLaya;
    procedure EvalWork;
    procedure EvalDone;
    procedure Analyse;
    procedure RenderAll;
    procedure DrawRoc;
    procedure DrawCalibration;
    procedure FillTable;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
    procedure UpdateBusy;
    function CaptureRecall(const Lift: Boolean): Double;
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaCreditForm: TLayaCreditForm;

implementation

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 2200;
  SELFTEST_SETTLE = 1600;
  ATTACH_GIVE_UP_MS = 3000;
  AUDIT_MIN_WIDTH = 1100;
  PD_CUTOFF = 0.30;
  OVERLAY_PD = 0.45;

  { The author's five hundred accounts, embedded so the exe alone reproduces the
    published monitoring numbers after being copied to any folder. Format:
      account|pd|score|dpd|default|hardship|note }
  STARTER: array [0 .. 499] of string = (
    '1|0.0625|751|0|0|0|无特殊备注',
    '2|0.0383|767|0|0|0|无特殊备注',
    '3|0.5567|563|0|0|0|无特殊备注',
    '4|0.2337|690|28|0|0|无特殊备注',
    '5|0.1730|754|0|0|0|无特殊备注',
    '6|0.0222|792|0|0|0|无特殊备注',
    '7|0.0589|755|0|0|0|无特殊备注',
    '8|0.0279|770|0|0|0|无特殊备注',
    '9|0.1195|710|0|1|0|无特殊备注',
    '10|0.2081|679|0|1|0|无特殊备注',
    '11|0.0432|769|0|0|0|无特殊备注',
    '12|0.4353|611|0|1|0|无特殊备注',
    '13|0.0481|743|0|1|0|无特殊备注',
    '14|0.0504|769|0|0|0|无特殊备注',
    '15|0.1744|692|0|1|0|无特殊备注',
    '16|0.0348|751|0|0|0|无特殊备注',
    '17|0.0402|747|0|0|1|已办理延期，但抵押物评估价低于贷款余额',
    '18|0.0180|759|0|0|0|无特殊备注',
    '19|0.1054|706|0|0|0|无特殊备注',
    '20|0.1190|740|9|0|0|无特殊备注',
    '21|0.0332|757|0|0|0|无特殊备注',
    '22|0.2779|646|0|1|0|无特殊备注',
    '23|0.0259|753|0|0|0|无特殊备注',
    '24|0.0513|791|0|0|0|无特殊备注',
    '25|0.0558|732|0|0|0|无特殊备注',
    '26|0.0706|746|0|1|0|无特殊备注',
    '27|0.0575|784|0|1|0|无特殊备注',
    '28|0.1900|694|0|0|0|无特殊备注',
    '29|0.0133|789|0|0|0|无特殊备注',
    '30|0.0285|766|0|0|0|无特殊备注',
    '31|0.0099|773|0|0|0|无特殊备注',
    '32|0.0613|745|0|1|0|无特殊备注',
    '33|0.2200|671|72|1|0|无特殊备注',
    '34|0.2303|730|0|0|1|关联企业互保，主借款人失联',
    '35|0.0715|768|0|0|0|无特殊备注',
    '36|0.0392|765|0|0|0|无特殊备注',
    '37|0.0956|767|0|1|0|无特殊备注',
    '38|0.0920|729|0|0|0|无特殊备注',
    '39|0.1085|753|0|0|0|无特殊备注',
    '40|0.1080|740|0|1|0|无特殊备注',
    '41|0.0346|810|0|0|0|无特殊备注',
    '42|0.0674|776|0|0|0|无特殊备注',
    '43|0.0327|777|0|1|0|无特殊备注',
    '44|0.0972|775|0|0|0|无特殊备注',
    '45|0.2679|652|0|1|0|无特殊备注',
    '46|0.0228|757|0|0|0|无特殊备注',
    '47|0.1099|743|0|0|0|无特殊备注',
    '48|0.0355|745|0|0|0|无特殊备注',
    '49|0.0935|703|0|0|0|无特殊备注',
    '50|0.0243|808|0|0|0|无特殊备注',
    '51|0.0345|750|0|0|0|客户主动询问提前还款流程',
    '52|0.0115|752|0|0|0|无特殊备注',
    '53|0.0882|739|0|0|0|无特殊备注',
    '54|0.1502|715|0|0|0|无特殊备注',
    '55|0.1311|731|0|0|0|无特殊备注',
    '56|0.0040|760|0|0|0|无特殊备注',
    '57|0.2473|631|30|0|0|无特殊备注',
    '58|0.0137|758|0|0|0|无特殊备注',
    '59|0.0587|775|0|0|0|无特殊备注',
    '60|0.1035|724|0|0|0|无特殊备注',
    '61|0.0505|724|0|0|0|无特殊备注',
    '62|0.0341|761|0|0|0|无特殊备注',
    '63|0.0167|798|0|0|0|无特殊备注',
    '64|0.0726|780|0|0|0|无特殊备注',
    '65|0.0348|776|0|0|0|无特殊备注',
    '66|0.0304|744|0|0|0|无特殊备注',
    '67|0.2049|675|0|1|0|无特殊备注',
    '68|0.0183|809|0|0|0|季节性淡季，历史同期均正常还款',
    '69|0.0658|741|0|0|0|无特殊备注',
    '70|0.1302|729|0|0|0|无特殊备注',
    '71|0.2460|656|0|1|0|无特殊备注',
    '72|0.0497|772|0|0|0|无特殊备注',
    '73|0.0947|706|0|0|0|无特殊备注',
    '74|0.1018|762|0|0|0|无特殊备注',
    '75|0.0638|723|0|0|0|无特殊备注',
    '76|0.0364|763|0|0|0|无特殊备注',
    '77|0.0492|751|0|0|0|无特殊备注',
    '78|0.0450|771|0|0|0|无特殊备注',
    '79|0.0771|766|0|0|0|无特殊备注',
    '80|0.0155|759|0|0|0|无特殊备注',
    '81|0.0115|748|0|0|0|无特殊备注',
    '82|0.1059|707|0|1|0|无特殊备注',
    '83|0.0387|751|0|0|0|无特殊备注',
    '84|0.2279|703|0|1|0|无特殊备注',
    '85|0.0371|771|0|0|0|已开通自动扣款，账户余额充足',
    '86|0.0463|744|0|0|0|无特殊备注',
    '87|0.1283|753|0|0|0|无特殊备注',
    '88|0.1684|713|0|0|0|无特殊备注',
    '89|0.0436|757|0|0|0|无特殊备注',
    '90|0.0320|767|0|0|0|无特殊备注',
    '91|0.0449|748|0|0|0|无特殊备注',
    '92|0.1339|733|0|0|0|无特殊备注',
    '93|0.1259|718|0|0|0|无特殊备注',
    '94|0.2043|713|0|0|0|无特殊备注',
    '95|0.3428|634|0|0|0|无特殊备注',
    '96|0.1041|743|0|0|0|无特殊备注',
    '97|0.0714|746|0|0|0|无特殊备注',
    '98|0.0347|773|0|0|0|无特殊备注',
    '99|0.0542|747|0|0|0|无特殊备注',
    '100|0.0186|727|0|0|0|无特殊备注',
    '101|0.1145|706|0|0|0|无特殊备注',
    '102|0.0606|782|0|0|0|行业景气度回升，订单排至下季度',
    '103|0.0842|724|0|0|0|无特殊备注',
    '104|0.1568|714|12|0|0|无特殊备注',
    '105|0.0808|742|0|1|0|无特殊备注',
    '106|0.0367|732|0|0|0|无特殊备注',
    '107|0.0897|716|0|0|0|无特殊备注',
    '108|0.3691|629|0|0|0|无特殊备注',
    '109|0.1328|732|0|0|0|无特殊备注',
    '110|0.0987|746|0|0|0|无特殊备注',
    '111|0.0569|753|0|0|0|无特殊备注',
    '112|0.2939|633|91|0|0|无特殊备注',
    '113|0.1172|692|128|0|0|无特殊备注',
    '114|0.0907|737|0|0|0|无特殊备注',
    '115|0.0757|735|0|0|0|无特殊备注',
    '116|0.0269|748|0|1|0|无特殊备注',
    '117|0.1592|714|1|0|0|无特殊备注',
    '118|0.0559|788|0|0|0|无特殊备注',
    '119|0.0481|744|0|0|0|客户经理例行走访，经营正常',
    '120|0.0474|747|0|1|0|无特殊备注',
    '121|0.0337|778|0|0|0|无特殊备注',
    '122|0.1503|738|0|1|0|无特殊备注',
    '123|0.0690|739|0|0|0|无特殊备注',
    '124|0.0413|755|0|0|0|无特殊备注',
    '125|0.2033|759|0|1|0|无特殊备注',
    '126|0.6945|489|0|0|0|无特殊备注',
    '127|0.0473|735|0|0|0|无特殊备注',
    '128|0.0550|785|0|0|0|无特殊备注',
    '129|0.0470|752|0|0|0|无特殊备注',
    '130|0.0360|750|0|0|0|无特殊备注',
    '131|0.0223|742|0|0|0|无特殊备注',
    '132|0.0917|705|0|0|0|无特殊备注',
    '133|0.0744|723|0|0|0|无特殊备注',
    '134|0.0883|757|0|0|0|无特殊备注',
    '135|0.0235|773|0|0|0|无特殊备注',
    '136|0.1155|739|0|0|1|客户称工厂已停产，电话连续两周无人接听',
    '137|0.0678|769|0|0|0|无特殊备注',
    '138|0.3140|686|0|1|0|无特殊备注',
    '139|0.1229|765|0|1|0|无特殊备注',
    '140|0.1104|763|0|0|0|无特殊备注',
    '141|0.0846|765|0|0|0|无特殊备注',
    '142|0.1939|697|0|0|0|无特殊备注',
    '143|0.0250|798|0|0|0|无特殊备注',
    '144|0.1566|687|0|0|0|无特殊备注',
    '145|0.0471|767|0|0|0|无特殊备注',
    '146|0.3153|665|0|1|0|无特殊备注',
    '147|0.0578|733|0|0|0|无特殊备注',
    '148|0.0076|779|0|1|0|无特殊备注',
    '149|0.2081|700|0|1|0|无特殊备注',
    '150|0.1212|730|0|0|0|无特殊备注',
    '151|0.1329|722|0|1|0|无特殊备注',
    '152|0.0190|774|0|0|0|无特殊备注',
    '153|0.0865|761|0|0|1|已办理延期，但抵押物评估价低于贷款余额',
    '154|0.0703|749|0|0|0|无特殊备注',
    '155|0.0161|774|0|1|0|无特殊备注',
    '156|0.5422|578|28|1|0|无特殊备注',
    '157|0.1377|701|0|0|0|无特殊备注',
    '158|0.1465|725|0|0|0|无特殊备注',
    '159|0.1260|711|0|0|0|无特殊备注',
    '160|0.0550|751|0|0|0|无特殊备注',
    '161|0.0094|767|0|0|0|无特殊备注',
    '162|0.0239|752|0|0|0|无特殊备注',
    '163|0.0279|751|10|0|0|无特殊备注',
    '164|0.1739|734|0|1|0|无特殊备注',
    '165|0.0069|766|0|0|0|无特殊备注',
    '166|0.0227|773|0|0|0|无特殊备注',
    '167|0.0457|758|0|0|0|无特殊备注',
    '168|0.0230|771|0|0|0|无特殊备注',
    '169|0.0653|728|0|1|0|无特殊备注',
    '170|0.0337|804|0|0|1|关联企业互保，主借款人失联',
    '171|0.1689|740|23|0|0|无特殊备注',
    '172|0.0381|746|0|0|0|无特殊备注',
    '173|0.0659|754|0|0|0|无特殊备注',
    '174|0.1925|701|0|0|0|无特殊备注',
    '175|0.0236|791|0|0|0|无特殊备注',
    '176|0.1296|741|0|0|0|无特殊备注',
    '177|0.0393|736|0|0|0|无特殊备注',
    '178|0.0121|810|0|0|0|无特殊备注',
    '179|0.0647|702|0|0|0|无特殊备注',
    '180|0.0200|770|0|0|0|无特殊备注',
    '181|0.0730|739|0|0|0|无特殊备注',
    '182|0.1056|725|0|0|0|无特殊备注',
    '183|0.0395|752|0|0|0|无特殊备注',
    '184|0.0510|773|0|0|0|无特殊备注',
    '185|0.0613|732|0|0|0|无特殊备注',
    '186|0.1231|710|0|0|0|无特殊备注',
    '187|0.0422|751|0|0|0|客户主动询问提前还款流程',
    '188|0.0454|751|0|0|0|无特殊备注',
    '189|0.1379|726|0|0|0|无特殊备注',
    '190|0.0393|760|0|0|0|无特殊备注',
    '191|0.1318|742|0|0|0|无特殊备注',
    '192|0.2753|702|0|0|0|无特殊备注',
    '193|0.0317|758|0|0|0|无特殊备注',
    '194|0.0137|745|0|0|0|无特殊备注',
    '195|0.0250|770|0|0|0|无特殊备注',
    '196|0.1458|698|0|0|0|无特殊备注',
    '197|0.0170|767|0|0|0|无特殊备注',
    '198|0.3876|625|14|0|0|无特殊备注',
    '199|0.0141|749|0|0|0|无特殊备注',
    '200|0.0402|754|0|0|0|无特殊备注',
    '201|0.0502|766|0|0|0|无特殊备注',
    '202|0.0306|761|0|0|0|无特殊备注',
    '203|0.0498|752|0|0|0|无特殊备注',
    '204|0.0136|783|0|0|0|季节性淡季，历史同期均正常还款',
    '205|0.5022|583|68|1|0|无特殊备注',
    '206|0.1389|693|0|0|0|无特殊备注',
    '207|0.0801|744|0|0|0|无特殊备注',
    '208|0.0343|765|0|0|0|无特殊备注',
    '209|0.0480|728|0|0|0|无特殊备注',
    '210|0.0248|755|0|0|0|无特殊备注',
    '211|0.0473|741|0|0|0|无特殊备注',
    '212|0.0690|749|0|0|0|无特殊备注',
    '213|0.1240|724|0|0|0|无特殊备注',
    '214|0.0768|755|0|0|0|无特殊备注',
    '215|0.0810|763|0|0|0|无特殊备注',
    '216|0.0217|765|0|0|0|无特殊备注',
    '217|0.1026|749|2|0|0|无特殊备注',
    '218|0.0430|783|0|0|0|无特殊备注',
    '219|0.1084|735|0|0|0|无特殊备注',
    '220|0.0472|766|0|0|0|无特殊备注',
    '221|0.0632|755|0|0|0|已开通自动扣款，账户余额充足',
    '222|0.0141|801|0|0|0|无特殊备注',
    '223|0.0452|751|0|0|0|无特殊备注',
    '224|0.0565|779|0|0|0|无特殊备注',
    '225|0.1336|702|0|0|0|无特殊备注',
    '226|0.0207|744|0|0|0|无特殊备注',
    '227|0.0464|754|0|1|0|无特殊备注',
    '228|0.0316|791|0|0|0|无特殊备注',
    '229|0.0388|783|0|0|0|无特殊备注',
    '230|0.0794|745|0|0|0|无特殊备注',
    '231|0.0553|748|0|0|0|无特殊备注',
    '232|0.0355|763|0|0|0|无特殊备注',
    '233|0.0923|742|0|0|0|无特殊备注',
    '234|0.0106|780|0|0|0|无特殊备注',
    '235|0.3915|621|12|1|0|无特殊备注',
    '236|0.0146|761|0|0|0|无特殊备注',
    '237|0.0454|779|0|0|0|无特殊备注',
    '238|0.0699|755|0|0|0|行业景气度回升，订单排至下季度',
    '239|0.0480|748|0|0|0|无特殊备注',
    '240|0.1303|691|0|0|0|无特殊备注',
    '241|0.1717|732|0|0|0|无特殊备注',
    '242|0.0583|753|0|0|0|无特殊备注',
    '243|0.0372|779|0|0|0|无特殊备注',
    '244|0.0157|788|0|0|0|无特殊备注',
    '245|0.0289|765|0|0|0|无特殊备注',
    '246|0.0333|764|0|0|0|无特殊备注',
    '247|0.0281|779|0|0|0|无特殊备注',
    '248|0.0322|768|0|0|0|无特殊备注',
    '249|0.0240|785|0|0|0|无特殊备注',
    '250|0.0721|713|0|0|0|无特殊备注',
    '251|0.6462|541|0|1|0|无特殊备注',
    '252|0.0230|730|0|0|0|无特殊备注',
    '253|0.0660|765|0|0|0|无特殊备注',
    '254|0.0310|732|0|0|0|无特殊备注',
    '255|0.1543|710|0|0|0|客户经理例行走访，经营正常',
    '256|0.0349|764|13|1|0|无特殊备注',
    '257|0.0377|755|0|0|0|无特殊备注',
    '258|0.0843|714|0|0|0|无特殊备注',
    '259|0.0185|756|0|0|0|无特殊备注',
    '260|0.1173|717|0|1|0|无特殊备注',
    '261|0.1314|710|0|0|0|无特殊备注',
    '262|0.1395|730|1|0|0|无特殊备注',
    '263|0.0500|774|0|0|0|无特殊备注',
    '264|0.0881|754|0|0|0|无特殊备注',
    '265|0.0864|788|15|0|0|无特殊备注',
    '266|0.0586|760|0|0|0|无特殊备注',
    '267|0.1645|729|23|0|0|无特殊备注',
    '268|0.1988|699|0|0|0|无特殊备注',
    '269|0.2080|678|0|1|0|无特殊备注',
    '270|0.0343|783|0|0|0|无特殊备注',
    '271|0.0663|731|0|0|0|无特殊备注',
    '272|0.0333|777|0|0|1|客户称工厂已停产，电话连续两周无人接听',
    '273|0.0584|753|0|0|0|无特殊备注',
    '274|0.2896|659|0|0|0|无特殊备注',
    '275|0.2975|672|0|0|0|无特殊备注',
    '276|0.0720|704|0|0|0|无特殊备注',
    '277|0.3618|622|0|1|0|无特殊备注',
    '278|0.2313|691|0|0|0|无特殊备注',
    '279|0.1040|733|4|0|0|无特殊备注',
    '280|0.0294|776|0|0|0|无特殊备注',
    '281|0.0154|790|0|0|0|无特殊备注',
    '282|0.0292|763|0|0|0|无特殊备注',
    '283|0.0400|771|0|0|0|无特殊备注',
    '284|0.0530|737|0|0|0|无特殊备注',
    '285|0.0405|765|0|0|0|无特殊备注',
    '286|0.1791|710|0|1|0|无特殊备注',
    '287|0.0893|724|0|0|0|无特殊备注',
    '288|0.1531|712|0|1|0|无特殊备注',
    '289|0.1444|724|0|1|1|已办理延期，但抵押物评估价低于贷款余额',
    '290|0.0360|755|0|0|0|无特殊备注',
    '291|0.0244|781|0|0|0|无特殊备注',
    '292|0.0408|783|0|0|0|无特殊备注',
    '293|0.0534|776|0|0|0|无特殊备注',
    '294|0.0801|722|0|1|0|无特殊备注',
    '295|0.3140|650|0|0|0|无特殊备注',
    '296|0.1899|724|0|0|0|无特殊备注',
    '297|0.0262|753|0|0|0|无特殊备注',
    '298|0.0169|788|0|0|0|无特殊备注',
    '299|0.0496|786|160|0|0|无特殊备注',
    '300|0.0526|767|0|0|0|无特殊备注',
    '301|0.0079|791|0|0|0|无特殊备注',
    '302|0.0753|744|0|0|0|无特殊备注',
    '303|0.1144|718|0|0|0|无特殊备注',
    '304|0.0190|752|0|0|0|无特殊备注',
    '305|0.0362|752|0|0|0|无特殊备注',
    '306|0.0185|755|0|1|1|关联企业互保，主借款人失联',
    '307|0.1484|719|0|0|0|无特殊备注',
    '308|0.0740|731|0|0|0|无特殊备注',
    '309|0.0517|738|22|0|0|无特殊备注',
    '310|0.1675|711|87|0|0|无特殊备注',
    '311|0.0714|735|0|1|0|无特殊备注',
    '312|0.0023|783|0|0|0|无特殊备注',
    '313|0.1538|734|91|0|0|无特殊备注',
    '314|0.1253|703|0|0|0|无特殊备注',
    '315|0.0299|765|0|0|0|无特殊备注',
    '316|0.0077|784|0|0|0|无特殊备注',
    '317|0.0498|771|0|0|0|无特殊备注',
    '318|0.0579|766|0|0|0|无特殊备注',
    '319|0.1854|703|0|0|0|无特殊备注',
    '320|0.0126|745|0|0|0|无特殊备注',
    '321|0.1147|738|34|0|0|无特殊备注',
    '322|0.0446|754|0|0|0|无特殊备注',
    '323|0.1034|760|0|0|0|客户主动询问提前还款流程',
    '324|0.1052|760|0|0|0|无特殊备注',
    '325|0.0810|739|0|0|0|无特殊备注',
    '326|0.0183|782|0|0|0|无特殊备注',
    '327|0.0591|786|0|0|0|无特殊备注',
    '328|0.0108|788|0|0|0|无特殊备注',
    '329|0.2913|668|0|0|0|无特殊备注',
    '330|0.1159|738|145|0|0|无特殊备注',
    '331|0.3774|623|0|0|0|无特殊备注',
    '332|0.0353|785|0|0|0|无特殊备注',
    '333|0.0373|733|0|0|0|无特殊备注',
    '334|0.0376|747|0|0|0|无特殊备注',
    '335|0.0725|743|0|0|0|无特殊备注',
    '336|0.1799|698|0|0|0|无特殊备注',
    '337|0.0301|741|0|0|0|无特殊备注',
    '338|0.0427|754|0|0|0|无特殊备注',
    '339|0.3994|619|18|0|0|无特殊备注',
    '340|0.0442|729|0|0|0|季节性淡季，历史同期均正常还款',
    '341|0.0759|736|0|0|0|无特殊备注',
    '342|0.0290|765|0|0|0|无特殊备注',
    '343|0.0305|737|0|0|0|无特殊备注',
    '344|0.0682|778|0|0|0|无特殊备注',
    '345|0.0488|757|0|0|0|无特殊备注',
    '346|0.1004|718|0|0|0|无特殊备注',
    '347|0.0660|739|0|0|0|无特殊备注',
    '348|0.0144|777|0|0|0|无特殊备注',
    '349|0.0272|748|0|0|0|无特殊备注',
    '350|0.1905|708|0|0|0|无特殊备注',
    '351|0.0414|747|0|0|0|无特殊备注',
    '352|0.0860|780|0|0|0|无特殊备注',
    '353|0.0879|752|0|0|0|无特殊备注',
    '354|0.0502|751|0|0|0|无特殊备注',
    '355|0.0171|798|0|0|0|无特殊备注',
    '356|0.0867|751|0|0|0|无特殊备注',
    '357|0.0704|733|0|0|0|已开通自动扣款，账户余额充足',
    '358|0.0723|764|0|1|0|无特殊备注',
    '359|0.3114|645|0|0|0|无特殊备注',
    '360|0.0306|790|0|0|0|无特殊备注',
    '361|0.1068|748|0|0|0|无特殊备注',
    '362|0.0863|764|7|0|0|无特殊备注',
    '363|0.0303|763|0|0|0|无特殊备注',
    '364|0.0418|784|58|0|0|无特殊备注',
    '365|0.2853|663|0|0|0|无特殊备注',
    '366|0.0351|748|0|0|0|无特殊备注',
    '367|0.1449|709|0|0|0|无特殊备注',
    '368|0.1469|743|0|0|0|无特殊备注',
    '369|0.0121|803|0|0|0|无特殊备注',
    '370|0.0460|748|0|0|0|无特殊备注',
    '371|0.0464|733|0|0|0|无特殊备注',
    '372|0.1028|744|0|0|0|无特殊备注',
    '373|0.0619|770|0|0|0|无特殊备注',
    '374|0.0422|774|2|0|0|行业景气度回升，订单排至下季度',
    '375|0.0236|775|0|0|0|无特殊备注',
    '376|0.1509|697|0|0|0|无特殊备注',
    '377|0.0302|783|0|0|0|无特殊备注',
    '378|0.1766|704|0|1|0|无特殊备注',
    '379|0.3636|651|0|1|0|无特殊备注',
    '380|0.0176|750|0|0|0|无特殊备注',
    '381|0.2229|739|0|0|0|无特殊备注',
    '382|0.0647|756|61|0|0|无特殊备注',
    '383|0.0300|779|0|0|0|无特殊备注',
    '384|0.0909|751|0|1|0|无特殊备注',
    '385|0.1036|764|0|0|0|无特殊备注',
    '386|0.0630|772|0|0|0|无特殊备注',
    '387|0.1953|717|0|1|0|无特殊备注',
    '388|0.0404|787|0|0|0|无特殊备注',
    '389|0.0477|745|0|0|0|无特殊备注',
    '390|0.3371|640|19|0|0|无特殊备注',
    '391|0.1555|722|0|0|0|客户经理例行走访，经营正常',
    '392|0.1009|712|0|0|0|无特殊备注',
    '393|0.1727|686|0|0|0|无特殊备注',
    '394|0.0059|790|0|0|0|无特殊备注',
    '395|0.0854|756|0|1|0|无特殊备注',
    '396|0.0625|762|0|0|0|无特殊备注',
    '397|0.2444|688|79|0|0|无特殊备注',
    '398|0.1042|762|0|0|0|无特殊备注',
    '399|0.6032|520|0|1|0|无特殊备注',
    '400|0.1785|693|0|0|0|无特殊备注',
    '401|0.1327|735|0|0|0|无特殊备注',
    '402|0.0137|802|0|0|0|无特殊备注',
    '403|0.0589|738|0|0|0|无特殊备注',
    '404|0.0961|738|0|0|0|无特殊备注',
    '405|0.0076|764|0|0|0|无特殊备注',
    '406|0.0818|743|21|0|0|无特殊备注',
    '407|0.0999|726|0|0|0|无特殊备注',
    '408|0.0544|754|0|0|1|客户称工厂已停产，电话连续两周无人接听',
    '409|0.0909|732|0|0|0|无特殊备注',
    '410|0.2253|703|0|0|0|无特殊备注',
    '411|0.2075|713|7|0|0|无特殊备注',
    '412|0.2882|689|0|0|0|无特殊备注',
    '413|0.2062|682|0|1|0|无特殊备注',
    '414|0.0146|772|0|0|0|无特殊备注',
    '415|0.0470|742|0|0|0|无特殊备注',
    '416|0.0324|727|0|0|0|无特殊备注',
    '417|0.3578|647|0|0|0|无特殊备注',
    '418|0.2610|684|13|0|0|无特殊备注',
    '419|0.0748|734|0|0|0|无特殊备注',
    '420|0.1225|749|0|0|0|无特殊备注',
    '421|0.0400|765|0|0|0|无特殊备注',
    '422|0.0552|773|1|0|0|无特殊备注',
    '423|0.0215|783|0|0|0|无特殊备注',
    '424|0.0665|748|0|0|0|无特殊备注',
    '425|0.0789|771|0|0|1|已办理延期，但抵押物评估价低于贷款余额',
    '426|0.0835|745|0|0|0|无特殊备注',
    '427|0.0740|801|0|0|0|无特殊备注',
    '428|0.0852|735|0|0|0|无特殊备注',
    '429|0.1082|716|0|0|0|无特殊备注',
    '430|0.0420|797|0|0|0|无特殊备注',
    '431|0.0424|770|0|0|0|无特殊备注',
    '432|0.0615|746|0|0|0|无特殊备注',
    '433|0.0381|746|0|0|0|无特殊备注',
    '434|0.0402|759|0|0|0|无特殊备注',
    '435|0.2224|683|13|0|0|无特殊备注',
    '436|0.3737|615|0|0|0|无特殊备注',
    '437|0.2830|622|0|1|0|无特殊备注',
    '438|0.0369|773|0|0|0|无特殊备注',
    '439|0.2737|667|53|0|0|无特殊备注',
    '440|0.0212|787|0|0|0|无特殊备注',
    '441|0.4907|569|9|0|0|无特殊备注',
    '442|0.1639|734|0|0|1|关联企业互保，主借款人失联',
    '443|0.0115|809|0|0|0|无特殊备注',
    '444|0.3703|619|0|0|0|无特殊备注',
    '445|0.4185|611|159|0|0|无特殊备注',
    '446|0.1205|741|0|0|0|无特殊备注',
    '447|0.0992|757|0|0|0|无特殊备注',
    '448|0.0205|781|0|0|0|无特殊备注',
    '449|0.0158|784|0|0|0|无特殊备注',
    '450|0.0503|751|0|0|0|无特殊备注',
    '451|0.1244|727|0|0|0|无特殊备注',
    '452|0.0479|748|0|0|0|无特殊备注',
    '453|0.0394|788|0|0|0|无特殊备注',
    '454|0.0664|767|0|1|0|无特殊备注',
    '455|0.0130|771|0|0|0|无特殊备注',
    '456|0.0159|744|0|0|0|无特殊备注',
    '457|0.0229|791|0|0|0|无特殊备注',
    '458|0.0423|765|0|0|0|无特殊备注',
    '459|0.1451|734|0|0|0|客户主动询问提前还款流程',
    '460|0.1191|772|0|0|0|无特殊备注',
    '461|0.0079|786|0|0|0|无特殊备注',
    '462|0.1069|726|0|0|0|无特殊备注',
    '463|0.1115|760|75|0|0|无特殊备注',
    '464|0.1277|718|0|0|0|无特殊备注',
    '465|0.0754|750|0|0|0|无特殊备注',
    '466|0.0955|768|0|0|0|无特殊备注',
    '467|0.0366|771|0|1|0|无特殊备注',
    '468|0.0767|746|0|0|0|无特殊备注',
    '469|0.0329|767|0|0|0|无特殊备注',
    '470|0.0717|751|0|0|0|无特殊备注',
    '471|0.3075|681|0|1|0|无特殊备注',
    '472|0.1465|690|0|0|0|无特殊备注',
    '473|0.0259|797|0|0|0|无特殊备注',
    '474|0.1282|715|0|0|0|无特殊备注',
    '475|0.2105|686|0|1|0|无特殊备注',
    '476|0.0544|764|0|0|0|季节性淡季，历史同期均正常还款',
    '477|0.0823|765|0|0|0|无特殊备注',
    '478|0.0527|786|0|0|0|无特殊备注',
    '479|0.2571|647|0|0|0|无特殊备注',
    '480|0.0335|759|0|0|0|无特殊备注',
    '481|0.1214|746|0|0|0|无特殊备注',
    '482|0.0708|762|0|0|0|无特殊备注',
    '483|0.0625|745|0|0|0|无特殊备注',
    '484|0.1341|708|0|1|0|无特殊备注',
    '485|0.1811|663|0|1|0|无特殊备注',
    '486|0.0971|738|0|0|0|无特殊备注',
    '487|0.1278|740|0|1|0|无特殊备注',
    '488|0.0443|770|0|0|0|无特殊备注',
    '489|0.0425|763|0|0|0|无特殊备注',
    '490|0.0083|758|0|0|0|无特殊备注',
    '491|0.1491|717|0|1|0|无特殊备注',
    '492|0.4106|606|0|1|0|无特殊备注',
    '493|0.0704|777|6|0|0|已开通自动扣款，账户余额充足',
    '494|0.0942|730|0|1|0|无特殊备注',
    '495|0.0780|734|0|0|0|无特殊备注',
    '496|0.1861|716|0|0|0|无特殊备注',
    '497|0.0393|784|0|0|0|无特殊备注',
    '498|0.0452|763|0|0|0|无特殊备注',
    '499|0.2127|665|0|1|0|无特殊备注',
    '500|0.0711|717|0|0|0|无特殊备注');

{ The VCL side wrote its csv through TStringList.SaveToFile, which on this
  payload lands as UTF-8 without a BOM. Same bytes keeps the A/B check exact. }
function WriteTextNoBom(const FileName, Text: string): Boolean;
var
  fs: TFileStream;
  s: RawByteString;
begin
  Result := False;
  s := UTF8Encode(Text);
  try
    fs := TFileStream.Create(FileName, fmCreate);
    try
      if Length(s) > 0 then
        fs.WriteBuffer(Pointer(s)^, Length(s));
    finally
      fs.Free;
    end;
    Result := True;
  except
    Result := False;
  end;
end;

function Field2(const Parts: array of string; Index: Integer): string;
begin
  if Index <= High(Parts) then
    Result := Trim(Parts[Index])
  else
    Result := '';
end;

{ ------------------------------------------------------------------ plumbing - }

procedure TLayaCreditForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FRendered := False;
  FBuilt := False;
  FCutoff := PD_CUTOFF;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  mmoLog.Lines.Clear;
  mmoTable.Lines.Clear;
  lblMainNote.Caption := '尚未运行：连接服务后点【运行监控】。';
  lblSecondNote.Caption := '';

  LoadRows;
  ShowHint := False;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName +
    '_service.json');
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  FRunner := TLayaRunner.Create;

  FStartTick := GetTickCount64;
  FShotTick := 0;
  btnRun.Enabled := False;
  btnConnect.Enabled := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 250;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;

  SetStatus('正在检查 laya 服务…');
end;

{ Format: account|pd|score|dpd|default|hardship|note }
procedure TLayaCreditForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i: Integer;
  line: string;

  procedure AddRow(const S: string);
  var
    f: array of string;
    n: Integer;
  begin
    f := S.Split(['|']);
    n := Length(FRows);
    SetLength(FRows, n + 1);
    FRows[n].Account := StrToIntDef(Field2(f, 0), n + 1);
    FRows[n].PD := StrToFloatDef(Field2(f, 1), 0);
    FRows[n].Score := StrToFloatDef(Field2(f, 2), 0);
    FRows[n].DPD := StrToIntDef(Field2(f, 3), 0);
    FRows[n].Default_ := StrToIntDef(Field2(f, 4), 0);
    FRows[n].Hardship := StrToIntDef(Field2(f, 5), 0);
    FRows[n].Note := Field2(f, 6);
  end;

begin
  SetLength(FRows, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';
  if not FileExists(fn) then
    begin
      // The embedded book is the author's; writing it out here is what lets the
      // bare exe run in any folder and still reproduce the published numbers.
      sl := TStringList.Create;
      try
        sl.Add('# account|pd|score|dpd|default|hardship|note');
        sl.Add('# pd = model 12-month default probability; score = bureau score 500-850');
        sl.Add('# dpd = days past due now; default 1 = defaulted inside the observation window');
        sl.Add('# hardship 1 = the account manager judged this a genuine hardship case');
        for i := Low(STARTER) to High(STARTER) do
          sl.Add(STARTER[i]);
        WriteTextNoBom(fn, sl.Text);
      finally
        sl.Free;
      end;
      FLog.Write_('data       : starter file written to ' + ExtractFileName(fn));
    end;

  sl := TStringList.Create;
  try
    sl.Text := LayaReadTextFile(fn);
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        if (line = '') or (line[1] = '#') then
          Continue;
        if Length(line.Split(['|'])) < 6 then
          Continue;
        AddRow(line);
      end;
  finally
    sl.Free;
  end;

  FBadTotal := 0;
  for i := 0 to High(FRows) do
    if FRows[i].Default_ = 1 then
      Inc(FBadTotal);

  FLog.Write_(Format('data       : %d accounts, %d defaults from %s',
    [Length(FRows), FBadTotal, ExtractFileName(fn)]));

  mmoData.Lines.BeginUpdate;
  try
    mmoData.Lines.Clear;
    mmoData.Lines.Add(Format('共 %d 户，实际违约 %d 户（%.1f%%）',
      [Length(FRows), FBadTotal, FBadTotal / Max(Length(FRows), 1) * 100]));
    for i := 0 to High(FRows) do
      begin
        if i >= 400 then
          begin
            mmoData.Lines.Add('… 其余 ' + IntToStr(Length(FRows) - 400) + ' 户见 csv');
            Break;
          end;
        if FRows[i].Default_ = 1 then
          line := '违约'
        else
          line := '正常';
        if FRows[i].Hardship = 1 then
          line := line + ' [困难]';
        mmoData.Lines.Add(Format('%3d PD%.3f 分%3.0f 逾期%2d %s',
          [FRows[i].Account, FRows[i].PD, FRows[i].Score, FRows[i].DPD, line]));
      end;
  finally
    mmoData.Lines.EndUpdate;
  end;
end;

procedure TLayaCreditForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // LCL has no EM_LINESCROLL; parking the caret at the end scrolls it there.
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaCreditForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaCreditForm.UpdateBusy;
begin
  btnRun.Enabled := FServiceReady and (not FRunner.Busy);
  btnConnect.Enabled := not FRunner.Busy;
end;

procedure TLayaCreditForm.AttachService;
begin
  if (FRunner <> nil) and FRunner.Busy then
    Exit;
  FAttachTried := True;
  btnConnect.Enabled := False;
  SetStatus('正在连接 laya 服务…');

  if not FClient.Connect then
    begin
      LogLine('connect failed: ' + FClient.LastError.Text);
      SetStatus('连接失败');
      lblService.Caption := '服务：连不上 —— ' + FClient.LastError.Text;
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      Exit;
    end;

  FAttachTick := GetTickCount64;
  TLayaBusy.Show(Self, '正在连接 laya 服务…',
    '正在确认 ' + FConfig.Endpoint + '（不等待应答，连接立刻返回）');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaCreditForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaCreditForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      SetStatus('未连接');
      lblService.Caption :=
        '服务：未连接 —— 请先启动 laya（在 laya 目录运行 laya.cmd 或 python laya.py），再点【连接服务】';
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      Exit;
    end;
  LogLine(Format('attach ok in %d ms: %s', [GetTickCount64 - FAttachTick, FAttachMsg.Text]));
  FServiceReady := True;
  btnConnect.Enabled := True;
  btnConnect.Caption := '重新连接';
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  SetStatus('服务就绪，可以运行监控');
  UpdateBusy;
end;

procedure TLayaCreditForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      // No bye: an emptied caller table starts the service's idle shutdown.
      FClient.Disconnect;
      FServiceReady := False;
      btnRun.Enabled := False;
    end;
  AttachService;
end;

procedure TLayaCreditForm.btnRunClick(Sender: TObject);
begin
  if Length(FRows) = 0 then
    begin
      SetStatus('数据为空：请检查 ' + FBaseName + '_data.csv');
      Exit;
    end;
  RunStats;
  RunLaya;
end;

{ --------------------------------------------------------------- statistics - }

{ Share of the realised defaults the cut-off would have caught. With Lift the
  accounts laya flagged get their PD raised to OVERLAY_PD first - this is the
  experiment, not a re-fit. }
function TLayaCreditForm.CaptureRecall(const Lift: Boolean): Double;
var
  i, caught: Integer;
  P: Double;
begin
  caught := 0;
  for i := 0 to High(FRows) do
    begin
      if FRows[i].Default_ <> 1 then
        Continue;
      P := FRows[i].PD;
      if Lift and (i <= High(FLayaFlag)) and (FLayaFlag[i] = 1) then
        P := Max(P, OVERLAY_PD);
      if P >= FCutoff then
        Inc(caught);
    end;
  Result := caught / Max(FBadTotal, 1);
end;

procedure TLayaCreditForm.Analyse;
var
  i, j, k, n, per: Integer;
  Score, PD: TDoubleArray;
  Bad: TBoolArray;
  Sorted, RankIdx: TIntArray;
  Tmp: Double;
  Base, Actual: TDoubleArray;
  half: Integer;
  idx, TP, FPCnt, Goods, Appr, BadAppr: Integer;
  Cut, Profit: Double;
begin
  n := Length(FRows);
  if n < 30 then
    Exit;

  SetLength(Score, n);
  SetLength(PD, n);
  SetLength(Bad, n);
  for i := 0 to n - 1 do
    begin
      // The bureau score runs 500-850 with higher = safer, while AUC and KS are
      // defined on "higher value = more risk". Negate once here and every ranking
      // metric below reads the right way round.
      Score[i] := -FRows[i].Score;
      PD[i] := FRows[i].PD;
      Bad[i] := FRows[i].Default_ = 1;
    end;

  FAUC := StatAUC(Score, Bad);
  FAUCPD := StatAUC(PD, Bad);
  FGini := 2 * FAUC - 1;
  FKS := StatKS(Score, Bad);

  // PSI: first half of the book against the second half, ten score bins.
  half := n div 2;
  SetLength(Base, half);
  SetLength(Actual, n - half);
  for i := 0 to half - 1 do
    Base[i] := Score[i];
  for i := half to n - 1 do
    Actual[i - half] := Score[i];
  FPSI := StatPSI(Base, Actual, 10);

  StatHosmerLemeshow(PD, Bad, 10, FHLChi2, FHLP);

  // ROC from the score, sorted high to low; FPR on the x axis, TPR on the y.
  SetLength(Sorted, n);
  for i := 0 to n - 1 do
    Sorted[i] := i;
  for i := 1 to n - 1 do
    begin
      Tmp := Score[Sorted[i]];
      idx := Sorted[i];
      j := i - 1;
      while (j >= 0) and (Score[Sorted[j]] < Tmp) do
        begin
          Sorted[j + 1] := Sorted[j];
          Dec(j);
        end;
      Sorted[j + 1] := idx;
    end;
  SetLength(FRocX, 1);
  SetLength(FRocY, 1);
  FRocX[0] := 0;
  FRocY[0] := 0;
  TP := 0;
  FPCnt := 0;
  Goods := n - FBadTotal;
  for i := 0 to n - 1 do
    begin
      if Bad[Sorted[i]] then
        Inc(TP)
      else
        Inc(FPCnt);
      // Keep every second point plus the last one: the polyline is identical but
      // the raster gets a tenth of the segments.
      if (i mod 2 = 0) or (i = n - 1) then
        begin
          k := Length(FRocX);
          SetLength(FRocX, k + 1);
          SetLength(FRocY, k + 1);
          FRocX[k] := FPCnt / Max(Goods, 1);
          FRocY[k] := TP / Max(FBadTotal, 1);
        end;
    end;

  // PD deciles: equal-count bins after a stable sort on PD.
  per := n div 10;
  if per < 1 then
    Exit;
  SetLength(RankIdx, n);
  for i := 0 to n - 1 do
    RankIdx[i] := i;
  for i := 1 to n - 1 do
    begin
      Tmp := PD[RankIdx[i]];
      idx := RankIdx[i];
      j := i - 1;
      while (j >= 0) and (PD[RankIdx[j]] > Tmp) do
        begin
          RankIdx[j + 1] := RankIdx[j];
          Dec(j);
        end;
      RankIdx[j + 1] := idx;
    end;

  SetLength(FDeciles, 10);
  for k := 0 to 9 do
    begin
      FDeciles[k].N := 0;
      FDeciles[k].Bad := 0;
      FDeciles[k].PredMean := 0;
      FDeciles[k].ObsRate := 0;
      for i := k * per to Min((k + 1) * per, n) - 1 do
        begin
          Inc(FDeciles[k].N);
          if Bad[RankIdx[i]] then
            Inc(FDeciles[k].Bad);
          FDeciles[k].PredMean := FDeciles[k].PredMean + PD[RankIdx[i]];
        end;
      if FDeciles[k].N > 0 then
        begin
          FDeciles[k].PredMean := FDeciles[k].PredMean / FDeciles[k].N;
          FDeciles[k].ObsRate := FDeciles[k].Bad / FDeciles[k].N;
        end;
    end;

  FRecallBase := CaptureRecall(False);

  // Profit scan: approve everyone below the cut-off, one unit of margin per good
  // account against five units of loss per bad one. The best cut-off maximises
  // that sum, which is what a pricing committee actually argues about.
  FBestCut := 1;
  FBestProfit := -1E18;
  FBestApprove := 0;
  FBestBadRate := 0;
  Cut := 0.02;
  while Cut <= 0.95 do
    begin
      Profit := 0;
      Appr := 0;
      BadAppr := 0;
      for i := 0 to n - 1 do
        if FRows[i].PD < Cut then
          begin
            Inc(Appr);
            if FRows[i].Default_ = 1 then
              begin
                Profit := Profit - 5;
                Inc(BadAppr);
              end
            else
              Profit := Profit + 1;
          end;
      if Profit > FBestProfit then
        begin
          FBestProfit := Profit;
          FBestCut := Cut;
          FBestApprove := Appr / n;
          FBestBadRate := BadAppr / Max(Appr, 1);
        end;
      Cut := Cut + 0.02;
    end;

  FBuilt := True;
end;

procedure TLayaCreditForm.RunStats;
begin
  try
    Analyse;
  except
    on E: Exception do
      begin
        LogLine('stats error: ' + E.ClassName + ': ' + E.Message);
        SetStatus('统计失败：' + E.Message);
        Exit;
      end;
  end;
  if not FBuilt then
    begin
      SetStatus('统计失败：数据不足');
      Exit;
    end;
  // Recall uses the same cut-off as the overlay experiment; compute it before the
  // chart so the first paint already has the number it prints.
  FRecallBase := CaptureRecall(False);
  RenderAll;
  SaveStatsCsv;
  SetStatus(Format('统计完成：AUC %.3f，KS %.3f，PSI %.3f，HL p=%.3f',
    [FAUC, FKS, FPSI, FHLP]));

  if (not FServiceReady) and FSelfTest then
    begin
      FRunDoneTick := GetTickCount64;
      FShotTick := 2;
    end;
end;

procedure TLayaCreditForm.RunLaya;
var
  i, p: Integer;
  uniq: TStringList;
begin
  if (not FServiceReady) or FRunner.Busy then
    Exit;

  uniq := TStringList.Create;
  try
    uniq.CaseSensitive := False;
    SetLength(FRemarkIndex, Length(FRows));
    for i := 0 to High(FRows) do
      begin
        p := uniq.IndexOf(FRows[i].Note);
        if p < 0 then
          p := uniq.Add(FRows[i].Note);
        FRemarkIndex[i] := p;
      end;

    FQuestions := TZ_JsonObject.Create;
    LayaAddNoul(FQuestions, 'hardship',
      'Does `record` (an account manager remark about one borrower) describe genuine financial hardship such as a closed factory, lost job, unpaid wages or an unreachable borrower, rather than a routine note?');
    FStates := TStringList.Create;
    for i := 0 to uniq.Count - 1 do
      FStates.Add(uniq[i]);
    LogLine(Format('laya       : %d accounts, %d distinct remarks to ask',
      [Length(FRows), uniq.Count]));
  finally
    uniq.Free;
  end;

  TLayaBusy.Show(Self, '正在计算…', '正在判读客户经理备注里的实质困难（指标已先行给出）');
  FRunner.Start(@EvalWork, @EvalDone);
  UpdateBusy;
end;

procedure TLayaCreditForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 8, 'record');
end;

procedure TLayaCreditForm.EvalDone;
var
  i, idx: Integer;
  a: TLayaAnswer;
  res: TLayaResult;
  uniqTxt: array of Integer;
  noulYes: Boolean;
begin
  TLayaBusy.Hide(Self);
  FreeAndNil(FStates);
  FreeAndNil(FQuestions);

  // -1 = no opinion, so a failed call never turns into "not hardship".
  SetLength(FLayaFlag, Length(FRows));
  for i := 0 to High(FRows) do
    FLayaFlag[i] := -1;
  FLayaAsked := 0;
  FLayaAgree := 0;
  FLayaTP := 0;
  FLayaFP := 0;
  FLayaFN := 0;

  try
    LogLine(Format('batch: ok=%s count=%d in %d ms', [BoolToStr(FBatch.Ok, True),
      FBatch.Count, FRunner.LastElapsedMS]));
    if FBatch.Ok then
      begin
        SetLength(uniqTxt, FBatch.Count);
        for i := 0 to High(uniqTxt) do
          uniqTxt[i] := -1;
        for i := 0 to FBatch.Count - 1 do
          begin
            res := FBatch.Item(i);
            if not res.Ok then
              Continue;
            a := res.Answer('hardship');
            if not a.HasNoul then
              Continue;
            noulYes := a.Noul >= 0.5;
            if noulYes then
              uniqTxt[i] := 1
            else
              uniqTxt[i] := 0;
          end;
        for i := 0 to High(FRows) do
          begin
            idx := FRemarkIndex[i];
            if (idx >= 0) and (idx <= High(uniqTxt)) and (uniqTxt[idx] >= 0) then
              begin
                FLayaFlag[i] := uniqTxt[idx];
                Inc(FLayaAsked);
                if FLayaFlag[i] = FRows[i].Hardship then
                  Inc(FLayaAgree);
                if (FLayaFlag[i] = 1) and (FRows[i].Hardship = 1) then
                  Inc(FLayaTP);
                if (FLayaFlag[i] = 1) and (FRows[i].Hardship = 0) then
                  Inc(FLayaFP);
                if (FLayaFlag[i] = 0) and (FRows[i].Hardship = 1) then
                  Inc(FLayaFN);
              end;
          end;
      end;

    if FLayaAsked > 0 then
      LogLine(Format('laya vs human hardship: %d/%d agree (hit %d, false-alarm %d, miss %d)',
        [FLayaAgree, FLayaAsked, FLayaTP, FLayaFP, FLayaFN]));

    FRecallOverlay := CaptureRecall(True);
    if FLayaAsked > 0 then
      LogLine(Format('overlay: recall %.3f -> %.3f', [FRecallBase, FRecallOverlay]));

    FillTable;
    SaveStatsCsv;
    if FLayaAsked > 0 then
      SetStatus(Format('完成：AUC %.3f，PSI %.3f；laya 困难判读 %d/%d 一致，拒贷捕获率 %.0f%%→%.0f%%',
        [FAUC, FPSI, FLayaAgree, FLayaAsked, FRecallBase * 100, FRecallOverlay * 100]))
    else
      SetStatus(Format('统计完成：AUC %.3f，KS %.3f，PSI %.3f', [FAUC, FKS, FPSI]));

    if FSelfTest then
      begin
        FRunDoneTick := GetTickCount64;
        FShotTick := 2;
      end;
  except
    on E: Exception do
      LogLine('eval error: ' + E.Message);
  end;
  UpdateBusy;
end;

{ ------------------------------------------------------------------ drawing - }

procedure TLayaCreditForm.RenderAll;
begin
  FRendered := True;
  DrawRoc;
  DrawCalibration;
end;

procedure TLayaCreditForm.DrawRoc;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i: Integer;
begin
  if (imgMain.Width < 32) or (imgMain.Height < 24) then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 2);
  LayaSeriesStart(S[0], 'score', lcLine, LayaChartPalette(0));
  for i := 0 to High(FRocX) do
    LayaSeriesAdd(S[0], FRocX[i], FRocY[i]);
  LayaSeriesStart(S[1], 'random', lcLine, RColor(120, 128, 140, 255));
  LayaSeriesAdd(S[1], 0, 0);
  LayaSeriesAdd(S[1], 1, 1);

  Opt := LayaChartDefaults;
  Opt.Title := 'ROC 曲线（评分 vs 违约）';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := 1;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := 1;
  Opt.XDecimals := 1;
  Opt.YDecimals := 1;
  Opt.TickCount := 5;
  Opt.PadLeft := 44;
  Opt.PadBottom := 24;

  R := LayaChartRender(S, imgMain.Width, imgMain.Height, Opt, Th);
  try
    // In LCL a TImage has no backing surface: hand it a bitmap, not the canvas.
    LayaShowRaster(imgMain, R);
  finally
    R.Free;
  end;

  lblMainNote.Caption := Format(
    'AUC %.3f（Gini %.3f），KS %.3f；PD 自身的 AUC 是 %.3f。AUC 只看排序，'
    + '所以卡好不好用还得看下面的校准与 PSI。',
    [FAUC, FGini, FKS, FAUCPD]);
end;

procedure TLayaCreditForm.DrawCalibration;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  k: Integer;
  MaxY: Double;
begin
  if (imgSecond.Width < 32) or (imgSecond.Height < 24) then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 3);
  LayaSeriesStart(S[0], 'predicted', lcBars, LayaChartPalette(2));
  LayaSeriesStart(S[1], 'observed', lcPoints, RColor(232, 176, 96, 255));
  LayaSeriesStart(S[2], 'perfect', lcLine, RColor(120, 128, 140, 255));
  MaxY := 0;
  for k := 0 to High(FDeciles) do
    begin
      LayaSeriesAdd(S[0], k + 1, FDeciles[k].PredMean);
      LayaSeriesAdd(S[1], k + 1, FDeciles[k].ObsRate);
      MaxY := Max(MaxY, Max(FDeciles[k].PredMean, FDeciles[k].ObsRate));
    end;
  if Length(FDeciles) >= 10 then
    begin
      LayaSeriesAdd(S[2], 1, FDeciles[0].PredMean);
      LayaSeriesAdd(S[2], 10, FDeciles[9].PredMean);
    end;
  MaxY := Max(MaxY, 0.05) * 1.25;

  Opt := LayaChartDefaults;
  Opt.Title := '按 PD 十分位的校准';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := 11;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := MaxY;
  Opt.XDecimals := 0;
  Opt.YDecimals := 2;
  Opt.TickCount := 5;
  Opt.PadLeft := 48;
  Opt.PadBottom := 24;

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaShowRaster(imgSecond, R);
  finally
    R.Free;
  end;

  lblSecondNote.Caption := Format(
    '柱=该十分位的平均 PD，点=实际违约率；Hosmer-Lemeshow χ²=%.2f，p=%.3f。'
    + 'PSI（前后半本账）%.3f。', [FHLChi2, FHLP, FPSI]);
end;

{ ------------------------------------------------------------------- tables - }

procedure TLayaCreditForm.FillTable;
var
  sl: TStringList;
  k: Integer;

  function PSIVerdict: string;
  begin
    if FPSI < 0.1 then
      Result := '稳定（<0.10）'
    else if FPSI < 0.25 then
      Result := '需关注（0.10-0.25）'
    else
      Result := '显著漂移（>0.25），应重训或重校';
  end;

begin
  sl := TStringList.Create;
  try
    sl.Add('评分卡监控 -- 零售信贷 12 个月违约模型');
    sl.Add('');
    sl.Add('一、区分度');
    sl.Add(Format('  AUC %.4f   Gini %.4f   KS %.4f   （PD 排序的 AUC %.4f）',
      [FAUC, FGini, FKS, FAUCPD]));
    sl.Add(Format('  样本 %d 户，违约 %d 户（%.1f%%）', [Length(FRows), FBadTotal,
      FBadTotal / Max(Length(FRows), 1) * 100]));
    sl.Add('');
    sl.Add('二、校准（Hosmer-Lemeshow，10 组）');
    if FHLP < 0.05 then
      sl.Add(Format('  χ² = %.2f，df = 8，p = %.4f —— 拒绝校准，PD 水平不能直接用于定价',
        [FHLChi2, FHLP]))
    else
      sl.Add(Format('  χ² = %.2f，df = 8，p = %.4f —— 不拒绝校准', [FHLChi2, FHLP]));
    sl.Add('');
    sl.Add('三、稳定性（PSI，前半本账 vs 后半本账，10 个评分箱）');
    sl.Add(Format('  PSI = %.4f —— %s', [FPSI, PSIVerdict]));
    sl.Add('');
    sl.Add('四、十分位校准表（按 PD 升序）');
    sl.Add('  十分位   户数   违约   平均 PD   实际违约率');
    for k := 0 to High(FDeciles) do
      sl.Add(Format('  %2d       %3d    %3d    %6.3f     %6.3f',
        [k + 1, FDeciles[k].N, FDeciles[k].Bad, FDeciles[k].PredMean,
        FDeciles[k].ObsRate]));
    sl.Add('');
    sl.Add('五、阈值与利润（好客户记 +1，坏客户记 -5，扫过 0.02-0.95 的 PD 截断）');
    sl.Add(Format('  最优截断 PD %.2f：通过率 %.1f%%，通过人群违约率 %.1f%%，总收益 %.0f',
      [FBestCut, FBestApprove * 100, FBestBadRate * 100, FBestProfit]));
    sl.Add(Format('  若按 %.2f 截断：拒贷人群捕获全部违约的 %.1f%%', [FCutoff, FRecallBase * 100]));
    sl.Add('  截断越松通过率越高、坏账越多；利润峰值往往不在“最严”那一档。');
    sl.Add('');
    sl.Add('六、laya 读客户经理备注（实质困难 overlay）');
    if FLayaAsked > 0 then
      begin
        sl.Add(Format('  与人工标注一致 %d/%d（命中 %d、误报 %d、漏报 %d）。',
          [FLayaAgree, FLayaAsked, FLayaTP, FLayaFP, FLayaFN]));
        sl.Add(Format('  把被判为困难的账户 PD 抬到 %.2f 后，拒贷捕获违约 %.1f%% → %.1f%%。',
          [OVERLAY_PD, FRecallBase * 100, FRecallOverlay * 100]));
        sl.Add('  这只是敏感性实验：overlay 必须走人工审批，不允许模型直接改 PD。');
      end
    else
      sl.Add('  未运行（服务未连接），overlay 未计算。');
    sl.Add('');
    sl.Add('七、读这张表要注意什么');
    sl.Add('  1) AUC 高不等于能定价：排序对、水平错，照样亏在定价上；');
    sl.Add('  2) PSI 漂移时先查入账口径与客群，再怀疑模型；');
    sl.Add('  3) 十分位表里预测与实测整体偏离，就是重校准的信号。');
    mmoTable.Lines.Assign(sl);
  finally
    sl.Free;
  end;
end;

procedure TLayaCreditForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  k: Integer;
begin
  if not FBuilt then
    Exit;
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# metrics');
    sl.Add('auc,gini,ks,auc_pd,psi,hl_chi2,hl_p,recall_base,recall_overlay,best_cut,best_approve,best_profit');
    sl.Add(Format('%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.5f,%.4f,%.4f,%.2f,%.4f,%.0f',
      [FAUC, FGini, FKS, FAUCPD, FPSI, FHLChi2, FHLP, FRecallBase, FRecallOverlay,
      FBestCut, FBestApprove, FBestProfit]));
    sl.Add('');
    sl.Add('# deciles');
    sl.Add('decile,n,bad,pred_mean,obs_rate');
    for k := 0 to High(FDeciles) do
      sl.Add(Format('%d,%d,%d,%.5f,%.5f', [k + 1, FDeciles[k].N, FDeciles[k].Bad,
        FDeciles[k].PredMean, FDeciles[k].ObsRate]));
    WriteTextNoBom(fn, sl.Text);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaCreditForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaCreditForm.TimerTick(Sender: TObject);
var
  elapsed: QWord;
begin
  FRunner.Tick;
  elapsed := GetTickCount64 - FStartTick;

  if (not FAttachTried) and (elapsed >= 250) then
    AttachService;

  if not FSelfTest then
    Exit;

  if FServiceReady and (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) and
     (not FRunner.Busy) then
    begin
      FShotTick := 1;
      LogLine('selftest: running scorecard monitoring');
      RunStats;
      RunLaya;
      Exit;
    end;

  if (FShotTick = 0) and (not FServiceReady) and FAttachTried and
     (not FRunner.Busy) and (elapsed >= ATTACH_GIVE_UP_MS) then
    begin
      FShotTick := 3;
      LogLine('selftest: service not running, closing');
      LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
      Close;
      Exit;
    end;

  if (FShotTick = 2) and (GetTickCount64 - FRunDoneTick >= SELFTEST_SETTLE) and
     (not FRunner.Busy) then
    begin
      FShotTick := 3;
      LogLine('selftest: audit, capture, close');
      LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
      Close;
    end;
end;

procedure TLayaCreditForm.FormResize(Sender: TObject);
begin
  // Charts are rasters sized to their TImage; a new width needs a repaint.
  if FRendered and (not FRunner.Busy) then
    RenderAll;
end;

procedure TLayaCreditForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  FLog.Section('shutdown');
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine('close: waiting for the running job');
      FRunner.WaitIdle(15000);
    end;
  TLayaBusy.Hide(Self);
  SaveStatsCsv;
  SaveScreenshot;
  if (FClient <> nil) and (FClient.Connected or FAttachTried) then
    begin
      LogLine('leaving without bye (service keeps its idle grace)');
      FClient.Disconnect;
    end;
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    begin
      Application.Terminate;
      Halt(0);
    end;
end;

procedure TLayaCreditForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then
    begin
      FTimer.Free;
      FTimer := nil;
    end;
  if FRunner <> nil then
    begin
      FRunner.Free;
      FRunner := nil;
    end;
  if FClient <> nil then
    begin
      FClient.Free;
      FClient := nil;
    end;
  if FManager <> nil then
    begin
      FManager.Free;
      FManager := nil;
    end;
  if FLog <> nil then
    begin
      FLog.Free;
      FLog := nil;
    end;
end;

end.

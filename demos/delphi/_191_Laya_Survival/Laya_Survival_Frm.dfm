object LayaSurvForm: TLayaSurvForm
  Left = 0
  Top = 0
  Caption = '生存分析 · Kaplan-Meier 与分层 log-rank（VCL）'
  ClientHeight = 900
  ClientWidth = 1200
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -16
  Font.Name = 'Microsoft YaHei UI'
  Font.Style = []
  OldCreateOrder = False
  Position = poScreenCenter
  OnClose = FormClose
  OnCreate = FormCreate
  OnDestroy = FormDestroy
  OnResize = FormResize
  PixelsPerInch = 96
  TextHeight = 21
  object pnlHeader: TPanel
    Left = 0
    Top = 0
    Width = 1200
    Height = 104
    Align = alTop
    BevelOuter = bvNone
    Color = clWhite
    ParentBackground = False
    TabOrder = 0
    object lblTitle: TLabel
      Left = 16
      Top = 10
      Width = 330
      Height = 33
      Caption = '生存分析  (KM · log-rank · HR)'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -25
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
      Transparent = True
    end
    object lblPurpose: TLabel
      Left = 16
      Top = 48
      Width = 1150
      Height = 21
      Caption =
        '用途：两条 KM 曲线、Greenwood 标准误、中位生存与 95%CI、log-rank 与风险比；再按 ECOG 分层看 HR。laya 读护理记录判读 ECOG，与人工录入对照。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 74
      Width = 1150
      Height = 21
      Caption =
        '操作路径：① 启动 laya 服务 → ② 点【连接服务】 → ③ 点【运行生存分析】 → ④ 看 KM 曲线、分层 HR 森林图与统计表'
      Transparent = True
    end
  end
  object pnlBottom: TPanel
    Left = 0
    Top = 666
    Width = 1200
    Height = 210
    Align = alBottom
    BevelOuter = bvNone
    TabOrder = 1
    object lblTableCaption: TLabel
      Left = 8
      Top = 4
      Width = 320
      Height = 21
      Caption = '中位生存、log-rank、风险比与事件数（可直接复制）'
    end
    object lblLogCaption: TLabel
      Left = 792
      Top = 4
      Width = 90
      Height = 21
      Anchors = [akLeft, akTop]
      Caption = '运行日志'
    end
    object mmoTable: TMemo
      Left = 8
      Top = 30
      Width = 770
      Height = 172
      Anchors = [akLeft, akTop, akBottom]
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -15
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 0
    end
    object mmoLog: TMemo
      Left = 792
      Top = 30
      Width = 400
      Height = 172
      Anchors = [akLeft, akTop, akRight, akBottom]
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 1
    end
  end
  object pnlLeft: TPanel
    Left = 0
    Top = 104
    Width = 380
    Height = 562
    Align = alLeft
    BevelOuter = bvNone
    TabOrder = 2
    object lblDataCaption: TLabel
      Left = 12
      Top = 10
      Width = 350
      Height = 21
      Caption = '随访记录 _data.csv（编号|组别|月数|事件1/0|ECOG|病程记录）'
    end
    object lblService: TLabel
      Left = 12
      Top = 344
      Width = 356
      Height = 64
      AutoSize = False
      Caption = '服务：尚未检查'
      WordWrap = True
    end
    object mmoData: TMemo
      Left = 12
      Top = 36
      Width = 356
      Height = 300
      Anchors = [akLeft, akTop, akRight]
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 0
    end
    object btnConnect: TButton
      Left = 12
      Top = 416
      Width = 356
      Height = 40
      Caption = '连接服务'
      TabOrder = 1
      OnClick = btnConnectClick
    end
    object btnRun: TButton
      Left = 12
      Top = 464
      Width = 356
      Height = 48
      Caption = '运行生存分析（KM + log-rank）'
      TabOrder = 2
      OnClick = btnRunClick
    end
  end
  object pnlRight: TPanel
    Left = 380
    Top = 104
    Width = 820
    Height = 562
    Align = alClient
    BevelOuter = bvNone
    TabOrder = 3
    object lblMainCaption: TLabel
      Left = 12
      Top = 8
      Width = 700
      Height = 21
      Caption = 'Kaplan-Meier：阶梯线是生存曲线，横线是 50% 中位生存参考'
    end
    object lblMainNote: TLabel
      Left = 12
      Top = 318
      Width = 790
      Height = 44
      AutoSize = False
      Caption = '尚未运行：连接服务后点【运行生存分析】。'
      WordWrap = True
    end
    object lblSecondCaption: TLabel
      Left = 12
      Top = 366
      Width = 700
      Height = 21
      Caption = '风险比森林图：1=全体，2/3=ECOG0-1 与 ECOG2（人工），4/5=按 laya 判读重算；横线跨过 1 即不显著'
    end
    object lblSecondNote: TLabel
      Left = 12
      Top = 521
      Width = 790
      Height = 26
      AutoSize = False
      Caption = ''
      WordWrap = True
    end
    object imgMain: TImage
      Left = 12
      Top = 32
      Width = 790
      Height = 280
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object imgSecond: TImage
      Left = 12
      Top = 387
      Width = 790
      Height = 130
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
  end
  object sbMain: TStatusBar
    Left = 0
    Top = 876
    Width = 1200
    Height = 24
    Panels = <>
    SimplePanel = True
  end
end

object LayaOrdForm: TLayaOrdForm
  Left = 0
  Top = 0
  Caption = '序数分级 · laya 的 score 答案怎么读（VCL）'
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
    Height = 112
    Align = alTop
    BevelOuter = bvNone
    Color = clWhite
    ParentBackground = False
    TabOrder = 0
    object lblTitle: TLabel
      Left = 16
      Top = 8
      Width = 420
      Height = 33
      Caption = '序数分级  (laya 的 score 答案怎么读)'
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
      Top = 50
      Width = 1150
      Height = 21
      Caption = 
        '用途：score 题型返回的不是一个数，而是三级分布加一个期望值。这里同时给出分布式、硬决策、期望误差和排序相关。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 80
      Width = 1150
      Height = 21
      Caption = 
        '操作路径：① 先启动 laya 服务  →  ② 点【连接服务】  →  ③ 点【运行评估】  →  ④ 勾选左下复选框切换决策规则'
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
      Width = 520
      Height = 21
      Caption = '逐条明细（p_low / p_mid / p_high 来自 score 题型的三级分布）'
    end
    object lblLogCaption: TLabel
      Left = 792
      Top = 4
      Width = 90
      Height = 21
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
    Top = 112
    Width = 360
    Height = 554
    Align = alLeft
    BevelOuter = bvNone
    TabOrder = 2
    object lblDataCaption: TLabel
      Left = 12
      Top = 8
      Width = 336
      Height = 21
      Caption = '评测集 _data.csv（等级|原文）'
    end
    object lblService: TLabel
      Left = 12
      Top = 236
      Width = 336
      Height = 56
      AutoSize = False
      Caption = '服务：尚未检查'
      WordWrap = True
    end
    object lblKpi: TLabel
      Left = 12
      Top = 404
      Width = 336
      Height = 142
      AutoSize = False
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -17
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
      WordWrap = True
    end
    object mmoData: TMemo
      Left = 12
      Top = 32
      Width = 336
      Height = 200
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 0
    end
    object btnConnect: TButton
      Left = 12
      Top = 296
      Width = 336
      Height = 34
      Caption = '连接服务'
      TabOrder = 1
      OnClick = btnConnectClick
    end
    object btnRun: TButton
      Left = 12
      Top = 334
      Width = 336
      Height = 36
      Caption = '运行评估（整批评测集）'
      TabOrder = 2
      OnClick = btnRunClick
    end
    object chkRule: TCheckBox
      Left = 12
      Top = 378
      Width = 336
      Height = 24
      Caption = '决策规则：用期望取整代替最大概率'
      TabOrder = 3
      OnClick = chkRuleClick
    end
  end
  object pnlRight: TPanel
    Left = 360
    Top = 112
    Width = 840
    Height = 554
    Align = alClient
    BevelOuter = bvNone
    TabOrder = 3
    object lblStripCaption: TLabel
      Left = 12
      Top = 4
      Width = 400
      Height = 21
      Caption = '每条样本的三级概率'
    end
    object lblConfCaption: TLabel
      Left = 424
      Top = 4
      Width = 400
      Height = 21
      Caption = '硬决策混淆'
    end
    object lblNote: TLabel
      Left = 12
      Top = 336
      Width = 812
      Height = 90
      AutoSize = False
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -17
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
      WordWrap = True
    end
    object lblRead: TLabel
      Left = 12
      Top = 436
      Width = 812
      Height = 60
      AutoSize = False
      WordWrap = True
    end
    object imgStrip: TImage
      Left = 12
      Top = 26
      Width = 400
      Height = 300
      Stretch = True
    end
    object imgConf: TImage
      Left = 424
      Top = 26
      Width = 400
      Height = 300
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

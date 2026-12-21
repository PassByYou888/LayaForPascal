object LayaEmailForm: TLayaEmailForm
  Left = 0
  Top = 0
  Caption = '邮件智能分诊 · laya 决策引擎（VCL）'
  ClientHeight = 660
  ClientWidth = 1020
  Color = clWhite
  Font.Charset = GB2312_CHARSET
  Font.Color = clWindowText
  Font.Height = -16
  Font.Name = 'Microsoft YaHei UI'
  Font.Style = []
  Position = poScreenCenter
  OnClose = FormClose
  OnCreate = FormCreate
  OnDestroy = FormDestroy
  TextHeight = 21
  object pnlHeader: TPanel
    Left = 0
    Top = 0
    Width = 1020
    Height = 68
    Align = alTop
    BevelOuter = bvNone
    Color = 3211264
    ParentBackground = False
    ParentColor = False
    TabOrder = 0
    object lblTitle: TLabel
      Left = 16
      Top = 8
      Width = 520
      Height = 27
      Caption = '邮件分诊  ·  laya 决策引擎'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWhite
      Font.Height = -21
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
      Transparent = True
    end
    object lblService: TLabel
      Left = 16
      Top = 40
      Width = 960
      Height = 21
      Caption = '服务：未连接 —— 请先启动 laya（在 laya 目录运行 laya.cmd 或 python laya.py），本程序不会自动启动服务'
      Font.Charset = GB2312_CHARSET
      Font.Color = 15921906
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      Transparent = True
    end
  end
  object sbMain: TStatusBar
    Left = 0
    Top = 634
    Width = 1020
    Height = 26
    Align = alBottom
    Panels = <>
    SimplePanel = True
    SimpleText = '就绪'
  end
  object pnlFooter: TPanel
    Left = 0
    Top = 484
    Width = 1020
    Height = 150
    Align = alBottom
    BevelOuter = bvNone
    TabOrder = 1
    object mmoLog: TMemo
      Left = 0
      Top = 0
      Width = 1020
      Height = 150
      Align = alClient
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -15
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
      ReadOnly = True
      ScrollBars = ssVertical
      TabOrder = 0
      WordWrap = False
    end
  end
  object pnlTicket: TPanel
    Left = 0
    Top = 68
    Width = 440
    Height = 416
    Align = alLeft
    BevelOuter = bvNone
    TabOrder = 2
    object lblTicketHint: TLabel
      Left = 12
      Top = 8
      Width = 96
      Height = 21
      Caption = '邮件正文'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object lblRunHint: TLabel
      Left = 12
      Top = 374
      Width = 412
      Height = 40
      Caption = '请先自行启动 laya 服务，再点【连接服务】；调用明细见下方日志。'
      Font.Charset = GB2312_CHARSET
      Font.Color = 6447714
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      WordWrap = True
    end
    object mmoTicket: TMemo
      Left = 12
      Top = 32
      Width = 412
      Height = 296
      Anchors = [akLeft, akTop, akRight, akBottom]
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      ScrollBars = ssVertical
      TabOrder = 0
      WordWrap = True
    end
    object btnRun: TButton
      Left = 12
      Top = 338
      Width = 150
      Height = 38
      Anchors = [akLeft, akTop]
      Caption = '开始分诊'
      Default = True
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      TabOrder = 1
      OnClick = btnRunClick
    end
    object btnConnect: TButton
      Left = 172
      Top = 338
      Width = 140
      Height = 38
      Anchors = [akLeft, akTop]
      Caption = '连接服务'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      TabOrder = 2
      OnClick = btnConnectClick
    end
  end
  object pnlResult: TPanel
    Left = 440
    Top = 68
    Width = 580
    Height = 416
    Align = alClient
    BevelOuter = bvNone
    TabOrder = 3
    object lblBarsCaption: TLabel
      Left = 12
      Top = 8
      Width = 556
      Height = 21
      Anchors = [akLeft, akTop, akRight]
      Caption = '归属部门（运行后显示）'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object imgBars: TImage
      Left = 12
      Top = 32
      Width = 556
      Height = 116
      Anchors = [akLeft, akTop, akRight]
      ExplicitWidth = 556
    end
    object lblMetersCaption: TLabel
      Left = 12
      Top = 156
      Width = 300
      Height = 21
      Caption = '标量信号'
      Font.Charset = GB2312_CHARSET
      Font.Color = 6447714
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
    object lblSpam: TLabel
      Left = 12
      Top = 178
      Width = 556
      Height = 21
      Anchors = [akLeft, akTop, akRight]
      Caption = '垃圾 / 营销邮件'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
    object imgSpam: TImage
      Left = 12
      Top = 200
      Width = 556
      Height = 22
      Anchors = [akLeft, akTop, akRight]
      ExplicitWidth = 556
    end
    object lblPhishing: TLabel
      Left = 12
      Top = 224
      Width = 556
      Height = 21
      Anchors = [akLeft, akTop, akRight]
      Caption = '钓鱼 / 诈骗'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
    object imgPhishing: TImage
      Left = 12
      Top = 246
      Width = 556
      Height = 22
      Anchors = [akLeft, akTop, akRight]
      ExplicitWidth = 556
    end
    object lblUrgency: TLabel
      Left = 12
      Top = 270
      Width = 556
      Height = 21
      Anchors = [akLeft, akTop, akRight]
      Caption = '紧急度（0 无压力 … 2 硬截止）'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
    object imgUrgency: TImage
      Left = 12
      Top = 292
      Width = 556
      Height = 22
      Anchors = [akLeft, akTop, akRight]
      ExplicitWidth = 556
    end
    object lblReply: TLabel
      Left = 12
      Top = 316
      Width = 556
      Height = 21
      Anchors = [akLeft, akTop, akRight]
      Caption = '需要回复'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
    object imgReply: TImage
      Left = 12
      Top = 338
      Width = 556
      Height = 22
      Anchors = [akLeft, akTop, akRight]
      ExplicitWidth = 556
    end
    object lblSummary: TLabel
      Left = 12
      Top = 362
      Width = 556
      Height = 52
      Anchors = [akLeft, akTop, akRight, akBottom]
      AutoSize = False
      Caption = '尚未调用 laya。'
      Font.Charset = GB2312_CHARSET
      Font.Color = 6447714
      Font.Height = -15
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
      WordWrap = True
    end
  end
end

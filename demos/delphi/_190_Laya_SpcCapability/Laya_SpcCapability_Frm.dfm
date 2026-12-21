object LayaSpcForm: TLayaSpcForm
  Left = 0
  Top = 0
  Caption = '过程能力与控制图 · Xbar-R 与 Western Electric 判异（VCL）'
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
      Caption = '过程能力  (Xbar-R · Cp/Cpk)'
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
        '用途：前 20 组建 Xbar-R 控制限，后 10 组做 Western Electric 判异；同时给 Cp/Cpk、Pp/Ppk 与正态性检验。laya 读操作日志提示特殊原因。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 74
      Width = 1150
      Height = 21
      Caption =
        '操作路径：① 启动 laya 服务 → ② 点【连接服务】 → ③ 点【运行过程分析】 → ④ 看 Xbar 红点、R 图与左下能力表'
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
      Caption = '控制限、判异清单与能力指数（可直接复制）'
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
      Caption = '测量记录 _data.csv（组号|测量1..5|操作日志）'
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
      Caption = '运行过程分析（控制图 + 能力）'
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
      Caption = 'Xbar 控制图：中线与 ±3σ 控制限；红色点是判异规则命中的子组'
    end
    object lblMainNote: TLabel
      Left = 12
      Top = 318
      Width = 790
      Height = 44
      AutoSize = False
      Caption = '尚未运行：连接服务后点【运行过程分析】。'
      WordWrap = True
    end
    object lblSecondCaption: TLabel
      Left = 12
      Top = 366
      Width = 700
      Height = 21
      Caption = '极差 R 图：D3/D4 控制限；R 图失控说明组内变异不稳，此时 Cp 不可信'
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

object LayaCalibForm: TLayaCalibForm
  Left = 0
  Top = 0
  Caption = '置信度校准 · laya 概率的可靠性检验（VCL）'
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
      Caption = '置信度校准  (Laya 概率的可靠性检验)'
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
        '用途：把 laya 给出的愤怒概率与真实命中率逐档对比 —— 它说 80% 的时候，是否真的 80% 准；给出 ECE / Brier / LogLoss。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 74
      Width = 1150
      Height = 21
      Caption = 
        '操作路径：① 先启动 laya 服务  →  ② 点【连接服务】  →  ③ 点【运行校准】  →  ④ 看右侧两张图与左下分箱表'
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
    object lblBinsCaption: TLabel
      Left = 8
      Top = 4
      Width = 300
      Height = 21
      Caption = '分箱表：置信度 → 实际命中（可直接复制）'
    end
    object lblLogCaption: TLabel
      Left = 792
      Top = 4
      Width = 90
      Height = 21
      Anchors = [akLeft, akTop]
      Caption = '运行日志'
    end
    object mmoBins: TMemo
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
      Width = 330
      Height = 21
      Caption = '评测集 _data.csv（标签|原文）  1=愤怒 0=平静'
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
      Caption = '运行校准（整批评测集）'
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
    object lblRelCaption: TLabel
      Left = 12
      Top = 8
      Width = 600
      Height = 21
      Caption = '可靠性图：横轴 = 模型置信度，纵轴 = 实际命中率（对角线 = 完美校准）'
    end
    object lblRelNote: TLabel
      Left = 12
      Top = 318
      Width = 790
      Height = 44
      AutoSize = False
      Caption = '尚未运行：连接服务后点【运行校准】。'
      WordWrap = True
    end
    object lblHistCaption: TLabel
      Left = 12
      Top = 366
      Width = 600
      Height = 21
      Caption = '置信度分布：样本在各置信档中的占比（置信度 = max(p, 1-p)）'
    end
    object lblHistNote: TLabel
      Left = 12
      Top = 521
      Width = 790
      Height = 26
      AutoSize = False
      WordWrap = True
    end
    object imgReliability: TImage
      Left = 12
      Top = 32
      Width = 790
      Height = 280
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object imgHistogram: TImage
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

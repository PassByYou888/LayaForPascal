object LayaConfusionForm: TLayaConfusionForm
  Left = 0
  Top = 0
  Caption = '混淆矩阵 · laya 分类错误的分布（VCL）'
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
      Top = 10
      Width = 380
      Height = 33
      Caption = '混淆矩阵  (Laya 分类错误的分布)'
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
        '用途：不看总分，看错在哪 —— 每类精确率/召回率/F1、macro-F1，以及模型反复搞混的那一对类别。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 80
      Width = 1150
      Height = 21
      Caption = 
        '操作路径：① 先启动 laya 服务  →  ② 点【连接服务】  →  ③ 点【运行评估】  →  ④ 看右侧矩阵热图与 F1 柱状图'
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
      Caption = '逐类指标（support = 真实条数）'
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
    Width = 380
    Height = 562
    Align = alLeft
    BevelOuter = bvNone
    TabOrder = 2
    object lblDataCaption: TLabel
      Left = 12
      Top = 10
      Width = 356
      Height = 21
      Caption = '评测集 _data.csv（标签|原文）'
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
      Caption = '运行评估（整批评测集）'
      TabOrder = 2
      OnClick = btnRunClick
    end
  end
  object pnlRight: TPanel
    Left = 380
    Top = 112
    Width = 820
    Height = 562
    Align = alClient
    BevelOuter = bvNone
    TabOrder = 3
    object lblMatrixCaption: TLabel
      Left = 12
      Top = 6
      Width = 620
      Height = 21
      Caption = '混淆矩阵热图：行 = 真实，列 = 预测，对角线亮 = 判对'
    end
    object lblMatrixNote: TLabel
      Left = 12
      Top = 322
      Width = 790
      Height = 42
      AutoSize = False
      Caption = '尚未运行：连接服务后点【运行评估】。'
      WordWrap = True
    end
    object lblF1Caption: TLabel
      Left = 12
      Top = 366
      Width = 620
      Height = 21
      Caption = '每类 F1（0 = 该类完全失效，柱高已按最大值归一）'
    end
    object lblF1Note: TLabel
      Left = 12
      Top = 508
      Width = 790
      Height = 46
      AutoSize = False
      WordWrap = True
    end
    object imgMatrix: TImage
      Left = 12
      Top = 28
      Width = 790
      Height = 292
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object imgF1: TImage
      Left = 12
      Top = 388
      Width = 790
      Height = 116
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

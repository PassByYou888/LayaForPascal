object LayaThresholdForm: TLayaThresholdForm
  Left = 0
  Top = 0
  Caption = '阈值扫描 · 风险分数该切在哪里（VCL）'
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
      Caption = '阈值扫描  (风险分数该切在哪里)'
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
        '用途：0.50 只是一个默认切点。低切点多抓风险、误伤平静；高切点更干净、漏掉正例，这里把代价画出来。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 80
      Width = 1150
      Height = 21
      Caption = 
        '操作路径：① 先启动 laya 服务  →  ② 点【连接服务】  →  ③ 点【运行扫描】  →  ④ 拖动左侧阈值滑块看该切点的 TP/FP/FN'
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
      Caption = '扫描表（每 0.05 一行，最佳阈值无论落在哪都列出）'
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
      Caption = '评测集 _data.csv（标签|原文）'
    end
    object lblService: TLabel
      Left = 12
      Top = 256
      Width = 336
      Height = 44
      AutoSize = False
      Caption = '服务：尚未检查'
      WordWrap = True
    end
    object lblCutCaption: TLabel
      Left = 12
      Top = 388
      Width = 336
      Height = 21
      Caption = '决策阈值（拖动，不联网）'
    end
    object lblCut: TLabel
      Left = 12
      Top = 442
      Width = 336
      Height = 18
      Caption = '当前阈值 0.50'
    end
    object lblCutStats: TLabel
      Left = 12
      Top = 462
      Width = 336
      Height = 66
      AutoSize = False
      WordWrap = True
    end
    object mmoData: TMemo
      Left = 12
      Top = 32
      Width = 336
      Height = 220
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 0
    end
    object btnConnect: TButton
      Left = 12
      Top = 304
      Width = 336
      Height = 34
      Caption = '连接服务'
      TabOrder = 1
      OnClick = btnConnectClick
    end
    object btnRun: TButton
      Left = 12
      Top = 342
      Width = 336
      Height = 36
      Caption = '运行扫描（整批评测集）'
      TabOrder = 2
      OnClick = btnRunClick
    end
    object trkCut: TTrackBar
      Left = 12
      Top = 410
      Width = 336
      Height = 30
      Max = 95
      Min = 5
      Frequency = 5
      Position = 50
      TabOrder = 3
      TickStyle = tsNone
      OnChange = trkCutChange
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
    object lblPRCaption: TLabel
      Left = 12
      Top = 4
      Width = 380
      Height = 21
      Caption = 'PR 曲线：纵轴精确率，横轴召回率'
    end
    object lblPRNote: TLabel
      Left = 12
      Top = 330
      Width = 812
      Height = 24
      AutoSize = False
      WordWrap = True
    end
    object lblF1Caption: TLabel
      Left = 424
      Top = 4
      Width = 380
      Height = 21
      Caption = 'F1 随阈值变化：横轴阈值，纵轴 F1'
    end
    object lblF1Note: TLabel
      Left = 12
      Top = 358
      Width = 812
      Height = 24
      AutoSize = False
      WordWrap = True
    end
    object lblVerdict: TLabel
      Left = 12
      Top = 392
      Width = 812
      Height = 106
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
      Top = 508
      Width = 812
      Height = 40
      AutoSize = False
      WordWrap = True
    end
    object imgPR: TImage
      Left = 12
      Top = 26
      Width = 400
      Height = 300
      Stretch = True
    end
    object imgSweep: TImage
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

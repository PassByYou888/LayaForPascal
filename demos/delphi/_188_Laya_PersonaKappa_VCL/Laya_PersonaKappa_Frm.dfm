object LayaKappaForm: TLayaKappaForm
  Left = 0
  Top = 0
  Caption = '多视角一致性 · 换提示换不换答案（Fleiss κ）'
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
      Width = 620
      Height = 33
      Caption = '多视角一致性  (换提示换不换答案，Fleiss κ)'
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
        '用途：同一批工单、同一个三选一问题，只换提示视角（客服 / 工程 / 质量）。三次判定当作三个评审人，用 Fleiss κ 扣掉碰巧一致。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 80
      Width = 1150
      Height = 21
      Caption = 
        '操作路径：① 先启动 laya 服务  →  ② 点【连接服务】  →  ③ 点【运行评估】（三次批量询问）  →  ④ 看 κ 与左下柱图'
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
      Width = 600
      Height = 21
      Caption = '逐条明细（三种视角各自的判定与人手标注，一致度只对三方都有答案的工单计数）'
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
      Top = 4
      Width = 300
      Height = 21
      Caption = '评测集 _data.csv（kind|text，标签只算准确率）'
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
      Top = 376
      Width = 336
      Height = 176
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
      Caption = '运行评估（三个视角 × 整批工单）'
      TabOrder = 2
      OnClick = btnRunClick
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
    object lblGridCaption: TLabel
      Left = 12
      Top = 4
      Width = 700
      Height = 21
      Caption = '每张工单 × 三种提示视角'
    end
    object lblBarsCaption: TLabel
      Left = 12
      Top = 258
      Width = 700
      Height = 21
      Caption = '每个视角把工单判成三类的次数'
    end
    object lblNote: TLabel
      Left = 12
      Top = 366
      Width = 812
      Height = 100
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
      Top = 470
      Width = 812
      Height = 80
      AutoSize = False
      WordWrap = True
    end
    object imgGrid: TImage
      Left = 12
      Top = 26
      Width = 812
      Height = 224
      Stretch = True
    end
    object imgBars: TImage
      Left = 12
      Top = 280
      Width = 812
      Height = 80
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
